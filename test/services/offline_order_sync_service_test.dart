import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:flutter_application_1/database/database_helper.dart';
import 'package:flutter_application_1/services/managed_image_storage.dart';
import 'package:flutter_application_1/services/local_image_server_configuration.dart';
import 'package:flutter_application_1/services/local_image_server_health_service.dart';
import 'package:flutter_application_1/services/local_image_server_upload_service.dart';
import 'package:flutter_application_1/services/offline_order_sync_service.dart';
import 'package:flutter_application_1/services/order_cloud_store.dart';

import 'local_image_server_configuration_test_support.dart';

void main() {
  late Directory testDirectory;
  late Database database;
  late DatabaseHelper helper;
  late File imageFile;

  setUpAll(() {
    sqfliteFfiInit();
    sqflite.databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    _FakeCloudStore.createHistoryWrites = 0;
    testDirectory = await Directory.systemTemp.createTemp('offline-order-');
    database = await databaseFactoryFfi.openDatabase(
      path.join(testDirectory.path, 'orders.db'),
    );
    helper = await DatabaseHelper.createForTesting(database);
    imageFile = File(path.join(testDirectory.path, 'product.jpg'));
    await imageFile.writeAsBytes([1, 2, 3]);
    await helper.insertLocalOrder(
      {
        'firebaseId': 'order-1',
        'vendorName': 'Vendor',
        'orderNumber': 'V-1',
        'productName': 'Product',
        'quantity': 1.0,
        'price': 10.0,
        'paidAmount': 0.0,
        'totalAmount': 10.0,
        'pendingAmount': 10.0,
        'orderDate': DateTime.now().millisecondsSinceEpoch,
        'imagePath': imageFile.path,
        'deliveryDate': '',
        'trialDate': '',
      },
      queueItemId: 'image-1',
      localImagePath: imageFile.path,
    );
  });

  tearDown(() async {
    await database.close();
    await testDirectory.delete(recursive: true);
  });

  test('saves an order and its image queue item transactionally', () async {
    final order = await helper.getOrderByFirebaseId('order-1');
    final queueItem = await helper.getImageUploadForOrder('order-1');

    expect(order?['syncStatus'], 'pending');
    expect(order?['historySyncStatus'], 'pending');
    expect(queueItem?['queueItemId'], 'image-1');
    expect(queueItem?['localImagePath'], imageFile.path);
    expect(queueItem?['uploadStatus'], 'pending');
  });

  test(
    'managed image storage copies a picker file into app-managed storage',
    () async {
      final source = File(path.join(testDirectory.path, 'picker-image.jpg'));
      await source.writeAsBytes([8, 9, 10]);
      final storage = ManagedImageStorage(
        directoryProvider: () async => testDirectory,
      );

      final managedImage = await storage.copyToManagedStorage(source);

      expect(managedImage.path, contains('product_images'));
      expect(await managedImage.readAsBytes(), [8, 9, 10]);
      expect(await source.exists(), isTrue);
    },
  );

  test(
    'version 8 migration preserves orders and adds queue defaults',
    () async {
      final legacyDatabase = await databaseFactoryFfi.openDatabase(
        path.join(testDirectory.path, 'legacy.db'),
      );
      await legacyDatabase.execute(
        'CREATE TABLE orders(id INTEGER PRIMARY KEY, firebaseId TEXT)',
      );
      await legacyDatabase.insert('orders', {'firebaseId': 'legacy-1'});
      await DatabaseHelper.createForTesting(
        legacyDatabase,
        oldVersion: 8,
        newVersion: 10,
      );

      final legacyOrder = (await legacyDatabase.query('orders')).single;
      final queueTables = await legacyDatabase.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
        ['image_upload_queue'],
      );
      expect(legacyOrder['firebaseId'], 'legacy-1');
      expect(legacyOrder['syncStatus'], 'synced');
      expect(legacyOrder['historySyncStatus'], 'synced');
      expect(legacyOrder['localImageServerId'], isNull);
      expect(legacyOrder['localImageServerExtension'], isNull);
      expect(queueTables, hasLength(1));
      final queue = await legacyDatabase.query('image_upload_queue');
      expect(queue, isEmpty);
      await legacyDatabase.close();
    },
  );

  test('only one concurrent worker claims a queued image', () async {
    final claims = await Future.wait([
      helper.claimNextImageUpload(DateTime.now().millisecondsSinceEpoch),
      helper.claimNextImageUpload(DateTime.now().millisecondsSinceEpoch),
    ]);

    expect(claims.whereType<Map<String, dynamic>>(), hasLength(1));
  });

  test(
    'leaves queued images untouched until configuration is provisioned',
    () async {
      await _markQueueAsLocalServer(helper);
      final service = _service(
        helper,
        imageServerConfiguration: LocalImageServerConfiguration(
          store: InMemoryLocalImageServerConfigurationStore(),
        ),
      );

      await service.processPending();

      expect(
        (await helper.getImageUploadForOrder('order-1'))?['uploadStatus'],
        'pending',
      );
      await service.dispose();
    },
  );

  test(
    'builds the sync upload request from centralized configuration',
    () async {
      await _markQueueAsLocalServer(helper);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final requestReceived = Completer<HttpRequest>();
      final serverSubscription = server.listen((request) async {
        await request.drain();
        requestReceived.complete(request);
        final filename = request.uri.pathSegments.last;
        request.response
          ..statusCode = HttpStatus.created
          ..write(
            '{"status":"saved","image_id":"image-1",'
            '"filename":"$filename","bytes":3}',
          );
        await request.response.close();
      });
      final serverBaseUrl = 'http://${server.address.address}:${server.port}';
      final workerConfiguration = LocalImageServerConfiguration(
        store: InMemoryLocalImageServerConfigurationStore(
          value: '{"baseUrl":"$serverBaseUrl","apiKey":"test-api-key"}',
        ),
      );
      final service = _service(
        helper,
        imageServerConfiguration: workerConfiguration,
      );

      try {
        final processing = service.processPending();
        final request = await requestReceived.future.timeout(
          const Duration(seconds: 5),
        );
        expect(request.method, 'PUT');
        expect(request.uri.path, '/api/images/image-1.jpg');
        expect(request.headers.value('X-API-Key'), 'test-api-key');
        await processing;
        expect(
          (await helper.getImageUploadForOrder('order-1'))?['uploadStatus'],
          'uploaded',
        );
      } finally {
        await service.dispose();
        await serverSubscription.cancel();
        await server.close(force: true);
      }
    },
  );

  test(
    'local server queue upload persists stable reference without duplicate uploads',
    () async {
      await _markQueueAsLocalServer(helper);
      var uploadCalls = 0;
      final uploader = _localUploader((request) async {
        uploadCalls++;
        final filename = request.uri.pathSegments.last;
        return LocalImageServerUploadResponse(
          statusCode: 201,
          body:
              '{"status":"saved","image_id":"image-1",'
              '"filename":"$filename","bytes":3}',
        );
      });
      final service = _service(helper, localUploader: uploader);

      await service.processPending();
      await service.processPending();

      final order = await helper.getOrderByFirebaseId('order-1');
      final queueItem = await helper.getImageUploadForOrder('order-1');
      expect(uploadCalls, 1);
      expect(order?['localImageServerId'], 'image-1');
      expect(order?['localImageServerExtension'], '.jpg');
      expect(queueItem?['queueItemId'], 'image-1');
      expect(queueItem?['uploadProvider'], 'local_server');
      expect(queueItem?['uploadStatus'], 'uploaded');
      expect(queueItem?['metadataSyncStatus'], 'synced');
      expect(await imageFile.exists(), isTrue);
      await service.dispose();
    },
  );

  test('local server retries reuse queue ID after service restart', () async {
    await _markQueueAsLocalServer(helper);
    final attemptedIds = <String>[];
    final firstService = _service(
      helper,
      localUploader: _localUploader((request) async {
        attemptedIds.add(_imageIdFromUri(request.uri));
        throw const SocketException('server offline');
      }),
    );

    await firstService.processPending();
    final failedQueue = await helper.getImageUploadForOrder('order-1');
    expect(failedQueue?['uploadStatus'], 'retryable');
    await firstService.dispose();

    await database.update(
      'image_upload_queue',
      {'nextAttemptAt': DateTime.now().millisecondsSinceEpoch - 1},
      where: 'queueItemId = ?',
      whereArgs: ['image-1'],
    );
    final restartedService = _service(
      helper,
      localUploader: _localUploader((request) async {
        final imageId = _imageIdFromUri(request.uri);
        attemptedIds.add(imageId);
        final filename = request.uri.pathSegments.last;
        return LocalImageServerUploadResponse(
          statusCode: 201,
          body:
              '{"status":"saved","image_id":"$imageId",'
              '"filename":"$filename","bytes":3}',
        );
      }),
    );

    await restartedService.processPending();

    expect(attemptedIds, ['image-1', 'image-1']);
    expect(
      (await helper.getImageUploadForOrder('order-1'))?['uploadStatus'],
      'uploaded',
    );
    await restartedService.dispose();
  });

  test(
    'server offline leaves image retryable while normal Firestore order sync succeeds',
    () async {
      await _markQueueAsLocalServer(helper);
      final cloudStore = _FakeCloudStore();
      final service = _service(
        helper,
        cloudStore: cloudStore,
        localUploader: _localUploader((_) async {
          throw const SocketException('server offline');
        }),
      );

      await service.processPending();

      final order = await helper.getOrderByFirebaseId('order-1');
      final queueItem = await helper.getImageUploadForOrder('order-1');
      expect(cloudStore.orderWrites, greaterThan(0));
      expect(order?['syncStatus'], 'synced');
      expect(queueItem?['uploadStatus'], 'retryable');
      expect(await imageFile.exists(), isTrue);
      await service.dispose();
    },
  );

  test(
    'manually retries a retryable image with its existing image ID',
    () async {
      final attemptedIds = <String>[];
      var attempts = 0;
      final service = _service(
        helper,
        localUploader: _localUploader((request) async {
          attempts++;
          attemptedIds.add(_imageIdFromUri(request.uri));
          if (attempts == 1) {
            throw const SocketException('server offline');
          }
          return _savedResponse(request);
        }),
      );

      await service.processPending();
      expect(
        (await helper.getImageUploadForOrder('order-1'))?['uploadStatus'],
        'retryable',
      );

      expect(await service.retryImageUpload('order-1'), isTrue);

      final queueItem = await helper.getImageUploadForOrder('order-1');
      expect(attempts, 2);
      expect(attemptedIds, ['image-1', 'image-1']);
      expect(queueItem?['queueItemId'], 'image-1');
      expect(queueItem?['uploadStatus'], 'uploaded');
      await service.dispose();
    },
  );

  test(
    'manual retry reports server failure and keeps the image retryable',
    () async {
      final service = _service(
        helper,
        localUploader: _localUploader(
          (_) async {
            throw const SocketException('server offline');
          },
          healthTransport: (_, _) async =>
              const LocalImageServerHealthResponse(
                statusCode: HttpStatus.internalServerError,
                body: '{"error":"server_error"}',
              ),
        ),
      );

      await helper.markImageUploadFailed(
        'image-1',
        status: 'retryable',
        error:
            'Could not complete the image upload; its result may be uncertain.',
        nextAttemptAt: DateTime.now()
            .add(const Duration(minutes: 1))
            .millisecondsSinceEpoch,
      );

      expect(await service.retryImageUpload('order-1'), isTrue);

      final queueItem = await helper.getImageUploadForOrder('order-1');
      expect(queueItem?['uploadStatus'], 'retryable');
      expect(
        queueItem?['lastError'],
        contains('readiness could not be confirmed'),
      );
      expect(queueItem?['queueItemId'], 'image-1');
      expect(service.uploadProgress.value, isNull);
      expect(service.isUploadConnecting.value, isFalse);
      await service.dispose();
    },
  );

  test('retry is atomic while an upload is already in progress', () async {
    final requestStarted = Completer<void>();
    final response = Completer<LocalImageServerUploadResponse>();
    var uploadCalls = 0;
    final service = _service(
      helper,
      localUploader: _localUploader((request) async {
        uploadCalls++;
        requestStarted.complete();
        return response.future;
      }),
    );
    await database.update(
      'image_upload_queue',
      {'uploadStatus': 'retryable'},
      where: 'queueItemId = ?',
      whereArgs: ['image-1'],
    );

    final firstRetry = service.retryImageUpload('order-1');
    await requestStarted.future.timeout(const Duration(seconds: 5));
    expect(service.isUploadConnecting.value, isTrue);
    expect(await service.retryImageUpload('order-1'), isFalse);
    response.complete(
      _savedResponse(
        LocalImageServerUploadRequest(
          method: 'PUT',
          uri: Uri.parse('http://images.example.test/api/images/image-1.jpg'),
          headers: const {},
          body: const Stream.empty(),
          contentLength: 3,
          timeout: const Duration(seconds: 1),
        ),
      ),
    );

    expect(await firstRetry, isTrue);
    expect(uploadCalls, 1);
    expect(
      (await helper.getImageUploadForOrder('order-1'))?['uploadStatus'],
      'uploaded',
    );
    expect(service.isUploadConnecting.value, isFalse);
    expect(service.uploadProgress.value, isNull);
    await service.dispose();
  });

  test('progress and connection state reset after successful upload', () async {
    late OfflineOrderSyncService service;
    var connectedBeforeResponse = false;
    var progressBeforeResponse = -1.0;
    service = _service(
      helper,
      localUploader: _localUploader((request) async {
        await request.body.drain<void>();
        connectedBeforeResponse = service.isUploadConnecting.value;
        progressBeforeResponse = service.uploadProgress.value ?? -1;
        return _savedResponse(request);
      }),
    );

    await service.processPending();

    expect(connectedBeforeResponse, isFalse);
    expect(progressBeforeResponse, greaterThan(0));
    expect(service.isUploadConnecting.value, isFalse);
    expect(service.uploadProgress.value, isNull);
    await service.dispose();
  });

  test(
    'local image metadata is synchronized after upload without uploading twice',
    () async {
      await _markQueueAsLocalServer(helper);
      var uploadCalls = 0;
      final cloudStore = _FakeCloudStore();
      final service = _service(
        helper,
        cloudStore: cloudStore,
        localUploader: _localUploader((request) async {
          uploadCalls++;
          final filename = request.uri.pathSegments.last;
          return LocalImageServerUploadResponse(
            statusCode: 201,
            body:
                '{"status":"saved","image_id":"image-1",'
                '"filename":"$filename","bytes":3}',
          );
        }),
      );

      await service.processPending();

      final queueItem = await helper.getImageUploadForOrder('order-1');
      expect(uploadCalls, 1);
      expect(cloudStore.localImageMetadataWrites, 1);
      expect(
        cloudStore.lastLocalImageMetadata?['localImageServerId'],
        'image-1',
      );
      expect(
        cloudStore.lastLocalImageMetadata?['localImageServerExtension'],
        '.jpg',
      );
      final historyData = cloudStore.createHistoryData?['data'] as Map?;
      expect(historyData?['localImageServerId'], 'image-1');
      expect(historyData?['localImageServerExtension'], '.jpg');
      expect(_FakeCloudStore.createHistoryWrites, 1);
      expect(queueItem?['uploadStatus'], 'uploaded');
      expect(queueItem?['metadataSyncStatus'], 'synced');

      await service.processPending();

      expect(uploadCalls, 1);
      expect(cloudStore.localImageMetadataWrites, 1);
      await service.dispose();
    },
  );

  test(
    'metadata synchronization retry does not upload the image again',
    () async {
      await _markQueueAsLocalServer(helper);
      var uploadCalls = 0;
      final cloudStore = _FakeCloudStore()..failLocalImageMetadataWrites = true;
      final service = _service(
        helper,
        cloudStore: cloudStore,
        localUploader: _localUploader((request) async {
          uploadCalls++;
          final filename = request.uri.pathSegments.last;
          return LocalImageServerUploadResponse(
            statusCode: 201,
            body:
                '{"status":"saved","image_id":"image-1",'
                '"filename":"$filename","bytes":3}',
          );
        }),
      );

      await service.processPending();
      cloudStore.failLocalImageMetadataWrites = false;
      await database.update(
        'image_upload_queue',
        {'metadataNextAttemptAt': DateTime.now().millisecondsSinceEpoch - 1},
        where: 'queueItemId = ?',
        whereArgs: ['image-1'],
      );
      await service.processPending();

      final queueItem = await helper.getImageUploadForOrder('order-1');
      expect(uploadCalls, 1);
      expect(cloudStore.localImageMetadataWrites, 2);
      final historyData = cloudStore.createHistoryData?['data'] as Map?;
      expect(historyData?['localImageServerId'], 'image-1');
      expect(historyData?['localImageServerExtension'], '.jpg');
      expect(_FakeCloudStore.createHistoryWrites, 1);
      expect(queueItem?['uploadStatus'], 'uploaded');
      expect(queueItem?['metadataSyncStatus'], 'synced');
      expect(queueItem?['metadataAttemptCount'], 1);
      await service.dispose();
    },
  );

  test(
    'interrupted local upload is retryable with the same queue ID',
    () async {
      await database.update(
        'image_upload_queue',
        {
          'uploadProvider': 'local_server',
          'uploadStatus': 'uploading',
          'lastAttemptAt': DateTime.now()
              .subtract(const Duration(hours: 1))
              .millisecondsSinceEpoch,
        },
        where: 'queueItemId = ?',
        whereArgs: ['image-1'],
      );
      final service = _service(helper, hasNetwork: () async => false);

      await service.processPending();

      final queueItem = await helper.getImageUploadForOrder('order-1');
      expect(queueItem?['queueItemId'], 'image-1');
      expect(queueItem?['uploadStatus'], 'retryable');
      expect(queueItem?['uploadProvider'], 'local_server');
      expect(queueItem?['lastError'], contains('same ID'));
      await service.dispose();
    },
  );

  test(
    'local upload failures remain retryable with the persisted image ID',
    () async {
      var attempts = 0;
      final service = _service(
        helper,
        localUploader: _localUploader((_) async {
          attempts++;
          throw const SocketException('server offline');
        }),
      );

      await service.processPending();
      await service.processPending();

      final queueItem = await helper.getImageUploadForOrder('order-1');
      expect(attempts, 1);
      expect(queueItem?['uploadStatus'], 'retryable');
      expect(queueItem?['queueItemId'], 'image-1');
      expect(queueItem?['uploadProvider'], 'local_server');
      expect(
        queueItem?['nextAttemptAt'],
        greaterThan(DateTime.now().millisecondsSinceEpoch),
      );
      await service.dispose();
    },
  );

  test('permanent server rejection requires explicit retry', () async {
    var attempts = 0;
    final service = _service(
      helper,
      localUploader: _localUploader((request) async {
        attempts++;
        if (attempts == 1) {
          return const LocalImageServerUploadResponse(
            statusCode: 401,
            body: '{"error":"unauthorized"}',
          );
        }
        return _savedResponse(request);
      }),
    );

    await service.processPending();
    await service.processPending();
    expect(attempts, 1);
    expect(
      (await helper.getImageUploadForOrder('order-1'))?['uploadStatus'],
      'failed',
    );

    await service.retryImageUpload('order-1');
    expect(attempts, 2);
    final queueItem = await helper.getImageUploadForOrder('order-1');
    expect(queueItem?['uploadStatus'], 'uploaded');
    expect(queueItem?['queueItemId'], 'image-1');
    await service.dispose();
  });

  test(
    'metadata synchronization failure does not upload the image again',
    () async {
      var uploadCalls = 0;
      final cloudStore = _FakeCloudStore()..failLocalImageMetadataWrites = true;
      final service = _service(
        helper,
        cloudStore: cloudStore,
        localUploader: _localUploader((request) async {
          uploadCalls++;
          return _savedResponse(request);
        }),
      );

      await service.processPending();
      cloudStore.failLocalImageMetadataWrites = false;
      await database.update(
        'image_upload_queue',
        {'metadataNextAttemptAt': DateTime.now().millisecondsSinceEpoch - 1},
        where: 'queueItemId = ?',
        whereArgs: ['image-1'],
      );
      await service.processPending();

      expect(uploadCalls, 1);
      expect(cloudStore.localImageMetadataWrites, 2);
      expect(
        (await helper.getImageUploadForOrder('order-1'))?['uploadStatus'],
        'uploaded',
      );
      expect(
        (await helper.getImageUploadForOrder('order-1'))?['metadataSyncStatus'],
        'synced',
      );
      await service.dispose();
    },
  );

  test(
    'successful upload persists metadata and does not upload twice',
    () async {
      var uploadCalls = 0;
      final cloudStore = _FakeCloudStore();
      final service = _service(
        helper,
        cloudStore: cloudStore,
        localUploader: _localUploader((request) async {
          uploadCalls++;
          return _savedResponse(request);
        }),
      );

      await service.processPending();
      await service.processPending();

      final order = await helper.getOrderByFirebaseId('order-1');
      final queueItem = await helper.getImageUploadForOrder('order-1');
      expect(uploadCalls, 1);
      expect(order?['localImageServerId'], 'image-1');
      expect(order?['localImageServerExtension'], '.jpg');
      expect(order?['localImageServerId'], 'image-1');
      expect(order?['localImageServerExtension'], '.jpg');
      expect(queueItem?['uploadStatus'], 'uploaded');
      expect(queueItem?['metadataSyncStatus'], 'synced');
      expect(_FakeCloudStore.createHistoryWrites, 1);
      await service.dispose();
    },
  );

  test('definite failures require explicit manual retry', () async {
    for (final status in ['failed', 'retryable', 'reconciliation']) {
      await helper.markImageUploadFailed(
        'image-1',
        status: status,
        error: 'The image server rejected the upload.',
        nextAttemptAt: DateTime.now()
            .add(const Duration(days: 1))
            .millisecondsSinceEpoch,
      );

      expect(await helper.retryImageUpload('order-1'), isTrue);
      final queuedItem = await helper.getImageUploadForOrder('order-1');
      expect(queuedItem?['uploadStatus'], 'pending');

      final claimedItem = await helper.claimNextImageUpload(
        DateTime.now().add(const Duration(seconds: 1)).millisecondsSinceEpoch,
      );
      expect(claimedItem?['queueItemId'], 'image-1');
      expect(claimedItem?['uploadStatus'], 'uploading');
      await helper.markImageUploadFailed(
        'image-1',
        status: 'retryable',
        error: 'Reset between retry-state cases.',
        nextAttemptAt: DateTime.now().millisecondsSinceEpoch,
      );
    }
  });
}

OfflineOrderSyncService _service(
  DatabaseHelper database, {
  OrderCloudStore? cloudStore,
  LocalImageServerUploadService? localUploader,
  LocalImageServerConfiguration? imageServerConfiguration,
  Future<bool> Function()? hasNetwork,
}) {
  return OfflineOrderSyncService(
    database: database,
    localUploader: localUploader,
    imageServerConfiguration: imageServerConfiguration,
    cloudStore: cloudStore ?? _FakeCloudStore(),
    connectivity: Connectivity(),
    hasNetwork: hasNetwork ?? () async => true,
  );
}

Future<void> _markQueueAsLocalServer(DatabaseHelper database) async {
  final db = await database.database;
  await db.update(
    'image_upload_queue',
    {'uploadProvider': 'local_server'},
    where: 'queueItemId = ?',
    whereArgs: ['image-1'],
  );
}

LocalImageServerUploadService _localUploader(
  LocalImageServerUploadTransport transport, {
  LocalImageServerHealthTransport? healthTransport,
}) {
  return LocalImageServerUploadService(
    configuration: createTestImageServerConfiguration(apiKey: 'test-key'),
    transport: transport,
    healthTransport: healthTransport,
  );
}

String _imageIdFromUri(Uri uri) {
  final filename = uri.pathSegments.last;
  return filename.substring(0, filename.lastIndexOf('.'));
}

LocalImageServerUploadResponse _savedResponse(
  LocalImageServerUploadRequest request,
) {
  final filename = request.uri.pathSegments.last;
  final imageId = _imageIdFromUri(request.uri);
  return LocalImageServerUploadResponse(
    statusCode: 201,
    body:
        '{"status":"saved","image_id":"$imageId",'
        '"filename":"$filename","bytes":3}',
  );
}

class _FakeCloudStore implements OrderCloudStore {
  static int createHistoryWrites = 0;
  bool failOrderWrites = false;
  bool failLocalImageMetadataWrites = false;
  int orderWrites = 0;
  int localImageMetadataWrites = 0;
  Map<String, dynamic>? lastLocalImageMetadata;
  Map<String, dynamic>? lastOrderWrite;
  Map<String, dynamic>? createHistoryData;

  @override
  Future<void> writeCreateHistory(Map<String, dynamic> order) async {
    createHistoryWrites++;
    createHistoryData = {'data': Map<String, dynamic>.from(order)};
  }

  @override
  Future<void> writeOrder(Map<String, dynamic> order) async {
    orderWrites++;
    lastOrderWrite = Map<String, dynamic>.from(order);
    if (failOrderWrites) throw StateError('Mock Firestore write failure.');
  }

  @override
  Future<void> writeLocalImageMetadata(Map<String, dynamic> order) async {
    localImageMetadataWrites++;
    lastLocalImageMetadata = Map<String, dynamic>.from(order);
    if (failLocalImageMetadataWrites) {
      throw StateError('Mock image metadata write failure.');
    }
    final historyOrder = createHistoryData?['data'];
    if (historyOrder is Map<String, dynamic>) {
      historyOrder['localImageServerId'] = order['localImageServerId'];
      historyOrder['localImageServerExtension'] =
          order['localImageServerExtension'];
    }
  }
}
