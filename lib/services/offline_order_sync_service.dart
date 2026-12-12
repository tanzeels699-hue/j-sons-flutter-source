import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import '../database/database_helper.dart';
import '../utils/stable_id.dart';
import 'firebase_options.dart';
import 'local_image_server_configuration.dart';
import 'local_image_server_upload_service.dart';
import 'order_cloud_store.dart';
import 'windows_live_read_only_test_mode.dart';

class OfflineOrderSyncService {
  factory OfflineOrderSyncService({
    DatabaseHelper? database,
    LocalImageServerUploadService? localUploader,
    LocalImageServerConfiguration? imageServerConfiguration,
    OrderCloudStore? cloudStore,
    Connectivity? connectivity,
    Future<bool> Function()? hasNetwork,
  }) {
    return OfflineOrderSyncService._(
      database: database,
      localUploader: localUploader,
      imageServerConfiguration: imageServerConfiguration,
      cloudStore: cloudStore,
      connectivity: connectivity,
      hasNetwork: hasNetwork,
    );
  }

  OfflineOrderSyncService._({
    DatabaseHelper? database,
    required this._localUploader,
    LocalImageServerConfiguration? imageServerConfiguration,
    OrderCloudStore? cloudStore,
    Connectivity? connectivity,
    Future<bool> Function()? hasNetwork,
  }) : _database = database ?? DatabaseHelper.instance,
       _imageServerConfiguration =
           imageServerConfiguration ?? LocalImageServerConfiguration.instance,
       _cloudStore = cloudStore ?? FirebaseOrderCloudStore(),
       _connectivity = connectivity ?? Connectivity(),
       _hasNetworkOverride = hasNetwork;

  static final OfflineOrderSyncService instance = OfflineOrderSyncService();

  static const String _workName = 'product-image-upload-queue';
  static const Duration _periodicFrequency = Duration(minutes: 15);
  static const Duration _maximumBackoff = Duration(hours: 24);
  static const Duration _staleUploadAge = Duration(minutes: 15);

  final DatabaseHelper _database;
  final LocalImageServerConfiguration _imageServerConfiguration;
  LocalImageServerUploadService? _localUploader;
  final OrderCloudStore _cloudStore;
  final Connectivity _connectivity;
  final Future<bool> Function()? _hasNetworkOverride;
  final ValueNotifier<double?> uploadProgress = ValueNotifier<double?>(null);
  final ValueNotifier<bool> isUploadConnecting = ValueNotifier<bool>(false);
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  bool _isProcessing = false;
  bool _initialized = false;

  Future<void> initialize() async {
    if (isWindowsLiveReadOnlyTestMode) return;
    if (_initialized) return;

    final now = DateTime.now().millisecondsSinceEpoch;

    await _database.markInterruptedImageUploadsRetryable(
      staleBefore: now - _staleUploadAge.inMilliseconds,
    );

    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS)) {
      try {
        await Workmanager().initialize(imageUploadCallbackDispatcher);

        await Workmanager().registerPeriodicTask(
          _workName,
          _workName,
          frequency: _periodicFrequency,
          constraints: Constraints(networkType: NetworkType.connected),
          existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
        );
      } catch (error) {
        debugPrint('Background image upload scheduling failed: $error');
      }
    }

    _connectivitySubscription = _connectivity.onConnectivityChanged.listen((
      results,
    ) {
      if (results.any((result) => result != ConnectivityResult.none)) {
        unawaited(_processPendingSafely());
      }
    });

    _initialized = true;
    await processPending();
  }

  Future<void> _processPendingSafely() async {
    try {
      await processPending();
    } catch (error) {
      debugPrint('Background order synchronization failed: $error');
    }
  }

  Future<bool> _hasNetwork() async {
    if (_hasNetworkOverride != null) {
      return _hasNetworkOverride();
    }

    try {
      final results = await _connectivity.checkConnectivity();

      final hasNetwork = results.any(
        (result) => result != ConnectivityResult.none,
      );

      debugPrint('[NETWORK] Connectivity results: $results');
      debugPrint('[NETWORK] Network available: $hasNetwork');

      return hasNetwork;
    } catch (e) {
      debugPrint('[NETWORK] Connectivity check failed: $e');
      return false;
    }
  }

  Future<void> processPending() async {
    if (isWindowsLiveReadOnlyTestMode) return;
    if (_isProcessing) return;
    _isProcessing = true;
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      await _database.markInterruptedImageUploadsRetryable(
        staleBefore: now - _staleUploadAge.inMilliseconds,
      );
      if (!await _hasNetwork()) return;
      await _syncPendingOrders();
      await _syncUploadedImageMetadata();
      await _uploadPendingImages();
      await _syncUploadedImageMetadata();
    } finally {
      _isProcessing = false;
    }
  }

  Future<void> _syncPendingOrders() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final orders = await _database.getOrdersNeedingCloudSync(now: now);
    for (final order in orders) {
      final firebaseId = order['firebaseId']?.toString() ?? '';
      if (firebaseId.isEmpty) continue;

      try {
        await _cloudStore.writeOrder(order);
        await _database.markOrderCloudSynced(firebaseId);
      } catch (_) {
        await _database.markOrderCloudSyncFailed(
          firebaseId,
          nextAttemptAt: _nextRetryAt(
            attempt: (order['syncAttemptCount'] as int? ?? 0) + 1,
          ),
          error: 'Could not synchronize the order with Firestore.',
        );
        continue;
      }

      if (order['historySyncStatus'] != 'synced') {
        try {
          await _cloudStore.writeCreateHistory(order);
          await _database.markOrderHistorySynced(firebaseId);
        } catch (_) {
          await _database.markOrderCloudSyncFailed(
            firebaseId,
            nextAttemptAt: _nextRetryAt(
              attempt: (order['syncAttemptCount'] as int? ?? 0) + 1,
            ),
            error: 'Order saved; order history synchronization is pending.',
          );
        }
      }
    }
  }

  Future<void> _syncUploadedImageMetadata() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final queueItems = await _database.getUploadedImagesNeedingMetadataSync(
      now: now,
    );
    for (final item in queueItems) {
      final orderId = item['orderId'] as String;
      final queueItemId = item['queueItemId'] as String;
      final order = await _database.getOrderByFirebaseId(orderId);
      if (order == null) {
        await _database.markImageMetadataSyncFailed(
          queueItemId,
          nextAttemptAt: _nextRetryAt(
            attempt: item['metadataAttemptCount'] as int,
          ),
          error: 'Uploaded image has no matching local order.',
        );
        continue;
      }

      try {
        if (order['localImageServerId'] is String &&
            order['localImageServerExtension'] is String) {
          await _cloudStore.writeLocalImageMetadata(order);
        } else {
          await _cloudStore.writeOrder(order);
        }
        await _database.markOrderCloudSynced(orderId);
        await _database.markImageMetadataSynced(queueItemId);
      } catch (_) {
        await _database.markImageMetadataSyncFailed(
          queueItemId,
          nextAttemptAt: _nextRetryAt(
            attempt: (item['metadataAttemptCount'] as int) + 1,
          ),
          error: 'Image upload succeeded; Firestore metadata sync is pending.',
        );
      }
    }
  }

  Future<void> _uploadPendingImages() async {
    if (_localUploader == null) {
      final settings = await _imageServerConfiguration.load();
      if (!settings.isConfigured) return;
    }

    while (await _hasNetwork()) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final item = await _database.claimNextImageUpload(now);
      if (item == null) return;

      final imagePath = item['localImagePath'] as String;
      final file = File(imagePath);
      await _uploadLocalServerImage(item, file);
    }
  }

  Future<void> _uploadLocalServerImage(
    Map<String, dynamic> item,
    File file,
  ) async {
    final queueItemId = item['queueItemId'] as String;
    final attempt = item['attemptCount'] as int;
    uploadProgress.value = null;
    isUploadConnecting.value = true;
    try {
      final result =
          await (_localUploader ??= LocalImageServerUploadService(
            configuration: _imageServerConfiguration,
          )).uploadImage(
            file,
            imageId: queueItemId,
            onProgress: (progress) {
              isUploadConnecting.value = false;
              uploadProgress.value = progress.clamp(0, 1).toDouble();
            },
          );
      final extension = result.filename.substring(queueItemId.length);
      await _database.saveLocalImageServerUploadResult(
        queueItemId: queueItemId,
        orderId: item['orderId'] as String,
        imageId: result.imageId,
        extension: extension,
      );
      debugPrint(
        'Local image server upload saved: queue=$queueItemId '
        'bytes=${result.bytes}.',
      );
    } on LocalImageServerUploadException catch (error) {
      final retryable =
          error.kind == ImageUploadFailureKind.retryable ||
          error.kind == ImageUploadFailureKind.uncertain;
      await _database.markImageUploadFailed(
        queueItemId,
        status: retryable ? 'retryable' : 'failed',
        error: error.message,
        nextAttemptAt: _nextRetryAt(attempt: attempt),
      );
      debugPrint(
        'Local image server upload failed: queue=$queueItemId '
        'kind=${error.kind}.',
      );
    } catch (error) {
      await _database.markImageUploadFailed(
        queueItemId,
        status: 'retryable',
        error: 'Local server upload result could not be saved: $error',
        nextAttemptAt: _nextRetryAt(attempt: attempt),
      );
      debugPrint(
        'Local image server upload outcome is uncertain: '
        'queue=$queueItemId error=$error',
      );
    } finally {
      isUploadConnecting.value = false;
      uploadProgress.value = null;
    }
  }

  Duration _backoff(int attempt) {
    final exponent = attempt.clamp(0, 16);
    final seconds = 30 * (1 << exponent);
    return Duration(
      seconds: seconds > _maximumBackoff.inSeconds
          ? _maximumBackoff.inSeconds
          : seconds,
    );
  }

  int _nextRetryAt({required int attempt}) {
    return DateTime.now().add(_backoff(attempt)).millisecondsSinceEpoch;
  }

  Future<bool> retryImageUpload(String orderId) async {
    if (isWindowsLiveReadOnlyTestMode) return false;
    final retried = await _database.retryImageUpload(orderId);
    if (!retried) return false;
    await processPending();
    return true;
  }

  Future<Map<String, dynamic>?> imageStatusForOrder(String orderId) {
    return _database.getImageUploadForOrder(orderId);
  }

  Future<void> dispose() async {
    await _connectivitySubscription?.cancel();
    _connectivitySubscription = null;
    _localUploader?.dispose();
    _localUploader = null;
    _initialized = false;
  }
}

@pragma('vm:entry-point')
void imageUploadCallbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    try {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
      await LocalImageServerConfiguration.instance.load();
      await OfflineOrderSyncService.instance.processPending();
      return true;
    } catch (_) {
      return false;
    }
  });
}

String createOrderSyncId() => createStableId();
