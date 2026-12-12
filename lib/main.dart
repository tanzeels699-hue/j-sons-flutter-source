import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_core/firebase_core.dart';
import 'services/firebase_options.dart';
import 'database/database_helper.dart';
import 'dart:async';
import 'dart:io';
import 'package:image_picker/image_picker.dart';
import 'package:flutter/material.dart';
import 'screens/vendor_report_screen.dart';
import 'screens/audit_history_screen.dart';
import 'screens/windows_pluto_order_prototype.dart';
import 'services/order_history_service.dart';
import 'services/managed_image_storage.dart';
import 'services/offline_order_sync_service.dart';
import 'services/local_image_server_configuration.dart';
import 'services/local_image_server_health_service.dart';
import 'services/tailscale_native_service.dart';
import 'services/windows_live_read_only_test_mode.dart';
import 'package:geolocator/geolocator.dart';
import 'utils/order_date_utils.dart';
import 'utils/stable_id.dart';
import 'theme/app_theme.dart';
import 'utils/constants.dart';
import 'widgets/desktop_table_scroll_view.dart';
import 'widgets/status_indicator.dart';
import 'widgets/windows_app_scroll_behavior.dart';

String _localDateText(dynamic value) {
  if (value is Timestamp) return value.toDate().toIso8601String();
  return value?.toString() ?? '';
}

Color _sectionAccent(String title) => switch (title) {
  'Vendor and order' || 'Order information' => AppColors.accentBlue,
  'Product details' || 'Product image' => AppColors.accentPurple,
  'Payment' || 'Financial summary' => AppColors.secondary,
  'Schedule' || 'Delivery and trial' => AppColors.accentOrange,
  'Image upload' => AppColors.accentCyan,
  _ => AppColors.primary,
};

Widget _localImageFallback(String imagePath) {
  if (imagePath.isEmpty) {
    return const Center(child: Text('No local image is available.'));
  }
  return FutureBuilder<bool>(
    future: File(imagePath).exists(),
    builder: (context, snapshot) {
      if (snapshot.data != true) {
        return const Center(child: Text('The saved image is unavailable.'));
      }
      return Image.file(
        File(imagePath),
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) =>
            const Center(child: Text('The saved image could not be opened.')),
      );
    },
  );
}

Widget _orderImageContent(Map<String, dynamic> order) {
  return _RecoverableOrderImage(order: order);
}

class _RecoverableOrderImage extends StatefulWidget {
  const _RecoverableOrderImage({required this.order});

  final Map<String, dynamic> order;

  @override
  State<_RecoverableOrderImage> createState() => _RecoverableOrderImageState();
}

class _RecoverableOrderImageState extends State<_RecoverableOrderImage> {
  bool _recoveryAttempted = false;
  bool _recoveryInProgress = false;
  bool _imageLoaded = false;
  int _retryKey = 0;

  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;

  @override
  void initState() {
    super.initState();
    if (!isWindowsLiveReadOnlyTestMode) {
      _connectivitySubscription = Connectivity().onConnectivityChanged.listen(
        _onConnectivityChanged,
        onError: (Object error) {
          debugPrint(
            'Image connectivity monitoring failed (${error.runtimeType}).',
          );
        },
      );
    }
  }

  @override
  void didUpdateWidget(covariant _RecoverableOrderImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.order['localImageServerId'] !=
            widget.order['localImageServerId'] ||
        oldWidget.order['imagePath'] != widget.order['imagePath']) {
      _recoveryAttempted = false;
      _imageLoaded = false;
      _retryKey++;
    }
  }

  void _onConnectivityChanged(List<ConnectivityResult> results) {
    if (!mounted ||
        _recoveryInProgress ||
        !_recoveryAttempted ||
        _imageLoaded ||
        !results.any((result) => result != ConnectivityResult.none)) {
      return;
    }

    _recoveryAttempted = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _recoverAndRetry();
    });
  }

  @override
  void dispose() {
    unawaited(_connectivitySubscription?.cancel());
    super.dispose();
  }

  Future<void> _recoverAndRetry() async {
    if (isWindowsLiveReadOnlyTestMode ||
        _recoveryAttempted ||
        _recoveryInProgress ||
        !mounted) {
      return;
    }

    _recoveryAttempted = true;
    _recoveryInProgress = true;

    final healthService = LocalImageServerHealthService(
      configuration: LocalImageServerConfiguration.instance,
    );
    try {
      final result = await healthService.checkHealth();

      if (!mounted) return;

      if (result.isReachable) {
        setState(() {
          _imageLoaded = false;
          _retryKey++;
        });
      }
    } catch (error) {
      debugPrint('Image server recovery failed (${error.runtimeType}).');
    } finally {
      healthService.dispose();
      if (mounted) {
        setState(() {
          _recoveryInProgress = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final localServerImageId =
        widget.order['localImageServerId']?.toString() ?? '';
    final localServerExtension =
        widget.order['localImageServerExtension']?.toString().toLowerCase() ??
        '';
    final imagePath = widget.order['imagePath']?.toString() ?? '';

    if (isWindowsLiveReadOnlyTestMode) {
      return const Center(
        child: Text('Image loading is disabled in this test.'),
      );
    }

    return AnimatedBuilder(
      animation: LocalImageServerConfiguration.instance,
      builder: (context, _) {
        final settings = LocalImageServerConfiguration.instance.current;

        if (localServerImageId.isNotEmpty &&
            RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(localServerImageId) &&
            const {
              '.jpg',
              '.jpeg',
              '.png',
              '.webp',
              '.gif',
              '.heic',
            }.contains(localServerExtension) &&
            settings.isConfigured) {
          final imageUri = settings.imageUri(
            imageId: localServerImageId,
            extension: localServerExtension,
          );

          return Image.network(
            imageUri.toString(),
            key: ValueKey(_retryKey),
            headers: settings.authenticatedHeaders,
            fit: BoxFit.contain,
            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
              if (frame != null || wasSynchronouslyLoaded) {
                _imageLoaded = true;
                return child;
              }
              return const Center(child: CircularProgressIndicator());
            },
            errorBuilder: (_, _, _) {
              if (_recoveryInProgress) {
                return const Center(child: CircularProgressIndicator());
              }

              if (!_recoveryAttempted) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  _recoverAndRetry();
                });
                return const Center(child: CircularProgressIndicator());
              }

              return _localImageFallback(imagePath);
            },
          );
        }

        return _localImageFallback(imagePath);
      },
    );
  }
}

String _imageUploadStatusText(Map<String, dynamic>? queueItem) {
  if (queueItem == null) return 'Image upload: no queue entry';

  final status = queueItem['uploadStatus']?.toString() ?? 'unknown';
  final metadataStatus =
      queueItem['metadataSyncStatus']?.toString() ?? 'not applicable';
  final attempts = queueItem['attemptCount']?.toString() ?? '0';
  final error = queueItem['lastError']?.toString() ?? '';

  final lines = <String>[
    'Image upload: $status (attempts: $attempts)',
    'Image metadata sync: $metadataStatus',
    if (error.isNotEmpty) 'Last image error: $error',
  ];
  return lines.join('\n');
}

String _imageRetryFeedback(
  bool retryAccepted,
  Map<String, dynamic>? queueItem,
) {
  if (queueItem == null) {
    return 'No image upload is queued for this order.';
  }

  final status = queueItem['uploadStatus']?.toString() ?? 'unknown';
  final error = queueItem['lastError']?.toString();

  if (!retryAccepted) {
    return switch (status) {
      'uploading' => 'An image upload is already in progress.',
      'pending' => 'The image upload is already queued for processing.',
      'uploaded' => 'The server has already confirmed this image upload.',
      _ => 'This image upload cannot be retried while its status is "$status".',
    };
  }

  return switch (status) {
    'uploaded' => 'The server confirmed the image upload.',
    'retryable' =>
      'The image server could not be reached or its response could not be '
          'confirmed. ${error ?? ''} The item remains retryable; another '
          'attempt will reuse the same image ID.',
    'failed' =>
      'The image upload was rejected. ${error ?? 'Review the upload error '
              'before retrying.'}',
    'pending' =>
      'The retry is queued and will run when the image server is available.',
    'uploading' => 'The image upload is still in progress.',
    'reconciliation' =>
      'The upload result still needs reconciliation. The same image ID is '
          'preserved for the next attempt.',
    _ =>
      'The image upload status is "$status"; check its status before '
          'retrying again.',
  };
}

Widget _buildImageUploadProgress(
  OfflineOrderSyncService service, {
  bool retrying = false,
}) {
  return ValueListenableBuilder<bool>(
    valueListenable: service.isUploadConnecting,
    builder: (context, isConnecting, child) {
      if (isConnecting) {
        return const Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 8),
            Text('Connecting to image serverâ€¦'),
          ],
        );
      }

      return ValueListenableBuilder<double?>(
        valueListenable: service.uploadProgress,
        builder: (context, progress, child) {
          if (progress == null) {
            if (!retrying) return const SizedBox.shrink();
            return const Row(
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 8),
                Text('Retrying image uploadâ€¦'),
              ],
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LinearProgressIndicator(value: progress),
              const SizedBox(height: 4),
              Text('Uploading image: ${(progress * 100).round()}%'),
            ],
          );
        },
      );
    },
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  validateWindowsLiveReadOnlyTestModePlatform();

  runApp(const CustomApp());
}

Future<void> _initializeOfflineOrderSync() async {
  if (isWindowsLiveReadOnlyTestMode) return;
  try {
    await OfflineOrderSyncService.instance.initialize();
  } catch (error) {
    debugPrint('Offline order synchronization initialization failed: $error');
  }
}

class CustomApp extends StatelessWidget {
  const CustomApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'J & Sons Enterprises',
      theme: AppTheme.lightTheme,
      scrollBehavior: const WindowsAppScrollBehavior(),
      home: const AppStartupScreen(),
    );
  }
}

class AppStartupScreen extends StatefulWidget {
  const AppStartupScreen({super.key});

  @override
  State<AppStartupScreen> createState() => _AppStartupScreenState();
}

class _AppStartupScreenState extends State<AppStartupScreen> {
  String? _startupError;
  bool _isInitializing = true;

  @override
  void initState() {
    super.initState();
    unawaited(_initializeApp());
  }

  Future<void> _initializeApp() async {
    setState(() {
      _isInitializing = true;
      _startupError = null;
    });
    final minimumSplashDuration = Future<void>.delayed(
      const Duration(seconds: 1),
    );

    try {
      if (isWindowsLiveReadOnlyTestMode &&
          DefaultFirebaseOptions.windows.projectId !=
              DefaultFirebaseOptions.android.projectId) {
        throw StateError(
          'Windows Firebase configuration does not match Android.',
        );
      }
      if (isWindowsLiveReadOnlyTestMode) {
        debugPrint(
          'Windows read-only Firebase test mode: '
          '${DefaultFirebaseOptions.windows.projectId}; '
          'sync and image-server requests are disabled.',
        );
      }
      if (!isWindowsLiveReadOnlyTestMode) {
        await LocalImageServerConfiguration.instance.load();
      }
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
      if (isWindowsLiveReadOnlyTestMode) {
        final snapshot = await FirebaseFirestore.instance
            .collection('orders')
            .limit(1)
            .get(const GetOptions(source: Source.server))
            .timeout(const Duration(seconds: 15));
        debugPrint(
          'Read-only live Firestore query succeeded '
          '(${snapshot.docs.length} document(s) returned).',
        );
      }
      await minimumSplashDuration;
      if (!mounted) return;

      if (!isWindowsLiveReadOnlyTestMode) {
        unawaited(_initializeOfflineOrderSync());
      }
      unawaited(
        Navigator.of(context).pushReplacement<void, void>(
          MaterialPageRoute<void>(builder: (_) => const DashboardScreen()),
        ),
      );
    } catch (error) {
      await minimumSplashDuration;
      if (!mounted) return;
      setState(() {
        _isInitializing = false;
        _startupError = isWindowsLiveReadOnlyTestMode
            ? 'Live Firestore verification failed '
                  '(${error.runtimeType}): $error'
            : 'Unable to initialize the application (${error.runtimeType}).';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primary,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppColors.secondary, AppColors.primary],
              ),
            ),
          ),
          Image.asset(
            'assets/images/J_&_SONS _ENTERPRISES (1).png',
            fit: BoxFit.contain,
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: SafeArea(
              minimum: const EdgeInsets.all(AppSpacing.large),
              child: _startupError == null
                  ? DecoratedBox(
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.large,
                          vertical: AppSpacing.medium,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppColors.onPrimary,
                              ),
                            ),
                            const SizedBox(width: AppSpacing.medium),
                            Text(
                              isWindowsLiveReadOnlyTestMode
                                  ? 'Verifying live Firestore (read-only)...'
                                  : 'Preparing your workspace...',
                              style: Theme.of(context).textTheme.labelLarge
                                  ?.copyWith(color: AppColors.onPrimary),
                            ),
                          ],
                        ),
                      ),
                    )
                  : Card(
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.large),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _startupError!,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                            const SizedBox(height: AppSpacing.medium),
                            FilledButton.icon(
                              onPressed: _isInitializing
                                  ? null
                                  : _initializeApp,
                              icon: const Icon(Icons.refresh),
                              label: const Text('Try again'),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  int selectedIndex = 0;
  final LocalImageServerHealthService _imageServerHealthService =
      LocalImageServerHealthService(
        configuration: LocalImageServerConfiguration.instance,
      );
  final TailscaleNativeService _tailscaleService = TailscaleNativeService();
  bool _isCheckingImageServer = false;
  bool _isConnectingTailscale = false;
  LocalImageServerHealthResult? _imageServerHealthResult;

  Future<void> _testImageServer() async {
    if (isWindowsLiveReadOnlyTestMode ||
        _isCheckingImageServer ||
        _isConnectingTailscale) {
      return;
    }

    setState(() {
      _isCheckingImageServer = true;
      _imageServerHealthResult = null;
    });

    final result = await _imageServerHealthService.checkHealth();
    if (!mounted) return;

    setState(() {
      _isCheckingImageServer = false;
      _imageServerHealthResult = result;
    });
  }

  Future<void> _connectTailscale() async {
    if (isWindowsLiveReadOnlyTestMode ||
        !Platform.isWindows ||
        _isCheckingImageServer ||
        _isConnectingTailscale) {
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Connect Tailscale?'),
        content: const Text(
          'This runs "tailscale up" once using the installed CLI. It will not '
          'restart the Tailscale service. If sign-in is required, complete '
          'the sign-in flow and then test the image server again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Connect'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _isConnectingTailscale = true;
    });

    try {
      final commandOutput = await _tailscaleService.requestWindowsConnect();
      final result = await _imageServerHealthService.checkHealth();
      if (!mounted) return;

      setState(() {
        _imageServerHealthResult = result;
      });

      final message = [
        result.isReachable
            ? 'The image server is reachable.'
            : 'The image server remains unavailable: '
                  '${result.failureReason ?? 'No further details are available.'}',
        ?commandOutput,
      ].join('\n\n');
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(
            result.isReachable
                ? 'Tailscale connection verified'
                : 'Tailscale connection requested',
          ),
          content: SingleChildScrollView(child: SelectableText(message)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } on TailscaleCliException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Tailscale could not connect: ${error.message}'),
        ),
      );
    } on ProcessException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not start the Tailscale CLI: ${error.message}'),
        ),
      );
    } on TimeoutException {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'The Tailscale CLI did not finish within 20 seconds. '
            'Check the Tailscale app and try again.',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isConnectingTailscale = false;
        });
      }
    }
  }

  Future<void> _configureImageServer() async {
    if (isWindowsLiveReadOnlyTestMode) return;
    final configuration = LocalImageServerConfiguration.instance;
    final currentSettings = await configuration.load();
    if (!mounted) return;
    final baseUrlController = TextEditingController(
      text: currentSettings.baseUrl,
    );
    final apiKeyController = TextEditingController();
    var isSaving = false;
    String? errorMessage;

    try {
      final saved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            icon: const Icon(Icons.settings_ethernet),
            title: const Text('Configure image server'),
            content: SingleChildScrollView(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Set the connection details used for image services.',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: AppSpacing.large),
                    TextField(
                      controller: baseUrlController,
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.next,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'Server URL',
                        hintText: 'http://host:port',
                        prefixIcon: Icon(Icons.link_outlined),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.medium),
                    TextField(
                      controller: apiKeyController,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.done,
                      decoration: const InputDecoration(
                        labelText: 'API key',
                        helperText: 'Stored securely on this device.',
                        prefixIcon: Icon(Icons.key_outlined),
                      ),
                    ),
                    if (errorMessage != null) ...[
                      const SizedBox(height: AppSpacing.medium),
                      StatusIndicator(
                        label: errorMessage!,
                        type: StatusIndicatorType.error,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving
                    ? null
                    : () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: isSaving
                    ? null
                    : () async {
                        var isDialogClosing = false;
                        setDialogState(() {
                          isSaving = true;
                          errorMessage = null;
                        });
                        try {
                          await configuration.save(
                            baseUrl: baseUrlController.text,
                            apiKey: apiKeyController.text,
                          );
                          if (dialogContext.mounted) {
                            setDialogState(() {
                              isSaving = false;
                            });
                            isDialogClosing = true;
                            Navigator.of(dialogContext).pop(true);
                          }
                        } on FormatException catch (error) {
                          setDialogState(() {
                            errorMessage = error.message.toString();
                          });
                        } on Exception catch (error) {
                          setDialogState(() {
                            errorMessage =
                                'Could not save configuration '
                                '(${error.runtimeType}).';
                          });
                        } finally {
                          if (!isDialogClosing && dialogContext.mounted) {
                            setDialogState(() {
                              isSaving = false;
                            });
                          }
                        }
                      },
                child: Text(isSaving ? 'Saving...' : 'Save'),
              ),
            ],
          ),
        ),
      );

      if (saved != true || !mounted) return;
      setState(() {
        _imageServerHealthResult = null;
      });
      try {
        await OfflineOrderSyncService.instance.processPending();
      } on Exception catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Configuration saved, but synchronization failed '
                '(${error.runtimeType}).',
              ),
            ),
          );
        }
      }
    } finally {
      baseUrlController.dispose();
      apiKeyController.dispose();
    }
  }

  @override
  void dispose() {
    _imageServerHealthService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth < 360
                ? 1
                : constraints.maxWidth < 760
                ? 2
                : 4;

            return SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.screenPadding),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1120),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'J & SONS ENTERPRISES',
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(color: AppColors.primary),
                      ),
                      const SizedBox(height: AppSpacing.small),
                      Text(
                        'Business operations',
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xxLarge),
                      Text(
                        'Order management',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: AppSpacing.medium),
                      GridView.count(
                        crossAxisCount: columns,
                        crossAxisSpacing: AppSpacing.medium,
                        mainAxisSpacing: AppSpacing.medium,
                        childAspectRatio: columns == 1 ? 2.4 : 1.2,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        children: [
                          GlassMenuCard(
                            icon: Icons.add_box_rounded,
                            title: 'Save Order',
                            accentColor: AppColors.accentOrange,
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const SaveOrdersScreen(),
                                ),
                              );
                            },
                          ),
                          GlassMenuCard(
                            icon: Icons.receipt_long_rounded,
                            title: 'Order Database',
                            accentColor: AppColors.accentBlue,
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      const OrderDatabaseHomeScreen(),
                                ),
                              );
                            },
                          ),
                          GlassMenuCard(
                            icon: Icons.history_rounded,
                            title: 'Audit History',
                            accentColor: AppColors.accentPurple,
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const AuditHistoryScreen(),
                                ),
                              );
                            },
                          ),
                          GlassMenuCard(
                            icon: Icons.picture_as_pdf_rounded,
                            title: 'PDF Reports',
                            accentColor: AppColors.accentPink,
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const VendorReportScreen(),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.xxLarge),
                      Text(
                        'Settings & operations',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: AppSpacing.small),
                      Text(
                        'Manage image server connectivity.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: AppSpacing.medium),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(AppSpacing.large),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 40,
                                    height: 40,
                                    decoration: BoxDecoration(
                                      color: AppColors.secondary.withValues(
                                        alpha: 0.1,
                                      ),
                                      borderRadius: BorderRadius.circular(
                                        AppRadii.small,
                                      ),
                                    ),
                                    child: const Icon(
                                      Icons.dns_outlined,
                                      color: AppColors.secondary,
                                    ),
                                  ),
                                  const SizedBox(width: AppSpacing.medium),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Image server',
                                          style: Theme.of(
                                            context,
                                          ).textTheme.titleMedium,
                                        ),
                                        const SizedBox(
                                          height: AppSpacing.xSmall,
                                        ),
                                        Text(
                                          'Connection and secure configuration',
                                          style: Theme.of(
                                            context,
                                          ).textTheme.bodySmall,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: AppSpacing.medium),
                              StatusIndicator(
                                label:
                                    LocalImageServerConfiguration
                                        .instance
                                        .current
                                        .isConfigured
                                    ? 'Configuration saved'
                                    : 'Configuration required',
                                type:
                                    LocalImageServerConfiguration
                                        .instance
                                        .current
                                        .isConfigured
                                    ? StatusIndicatorType.info
                                    : StatusIndicatorType.warning,
                              ),
                              const SizedBox(height: AppSpacing.small),
                              if (_imageServerHealthResult
                                  case final result?) ...[
                                StatusIndicator(
                                  label: result.isReachable
                                      ? 'Image server reachable (${result.version})'
                                      : 'Image server unavailable: ${result.failureReason}',
                                  type: result.isReachable
                                      ? StatusIndicatorType.success
                                      : StatusIndicatorType.error,
                                ),
                                const SizedBox(height: AppSpacing.medium),
                              ],
                              Wrap(
                                spacing: AppSpacing.small,
                                runSpacing: AppSpacing.small,
                                children: [
                                  OutlinedButton.icon(
                                    onPressed:
                                        isWindowsLiveReadOnlyTestMode ||
                                            _isCheckingImageServer ||
                                            _isConnectingTailscale
                                        ? null
                                        : _testImageServer,
                                    icon:
                                        _isCheckingImageServer ||
                                            _isConnectingTailscale
                                        ? const SizedBox(
                                            width: 18,
                                            height: 18,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(Icons.wifi_tethering),
                                    label: Text(
                                      _isCheckingImageServer
                                          ? 'Checking...'
                                          : _isConnectingTailscale
                                          ? 'Connecting...'
                                          : 'Test Image Server',
                                    ),
                                  ),
                                  if (Platform.isWindows &&
                                      !isWindowsLiveReadOnlyTestMode &&
                                      _imageServerHealthResult?.isReachable ==
                                          false)
                                    OutlinedButton.icon(
                                      onPressed:
                                          _isCheckingImageServer ||
                                              _isConnectingTailscale
                                          ? null
                                          : _connectTailscale,
                                      icon: _isConnectingTailscale
                                          ? const SizedBox(
                                              width: 18,
                                              height: 18,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            )
                                          : const Icon(Icons.vpn_key),
                                      label: Text(
                                        _isConnectingTailscale
                                            ? 'Connecting...'
                                            : 'Connect Tailscale',
                                      ),
                                    ),
                                  OutlinedButton.icon(
                                    onPressed: isWindowsLiveReadOnlyTestMode
                                        ? null
                                        : _configureImageServer,
                                    icon: const Icon(Icons.settings_ethernet),
                                    label: const Text('Configure Image Server'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class GlassMenuCard extends StatefulWidget {
  final IconData icon;
  final String title;
  final Color accentColor;
  final VoidCallback onTap;

  const GlassMenuCard({
    super.key,
    required this.icon,
    required this.title,
    required this.accentColor,
    required this.onTap,
  });

  @override
  State<GlassMenuCard> createState() => _GlassMenuCardState();
}

class _GlassMenuCardState extends State<GlassMenuCard> {
  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.large),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: widget.accentColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppRadii.small),
                ),
                child: Icon(widget.icon, color: widget.accentColor, size: 24),
              ),
              const SizedBox(width: AppSpacing.medium),
              Expanded(
                child: Text(
                  widget.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              const SizedBox(width: AppSpacing.small),
              const Icon(
                Icons.arrow_forward_ios_rounded,
                color: AppColors.textSecondary,
                size: 16,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SaveOrdersScreen extends StatefulWidget {
  const SaveOrdersScreen({super.key});

  @override
  State<SaveOrdersScreen> createState() => _SaveOrdersScreenState();
}

class _SaveOrdersScreenState extends State<SaveOrdersScreen> {
  File? selectedImage;
  final ImagePicker picker = ImagePicker();
  final ManagedImageStorage _managedImageStorage = ManagedImageStorage();
  bool _isSavingOrder = false;

  List<String> vendorslist = [];
  String? selectedVendor;

  /// ðŸ”µ INIT STATE (ONLY ONE SOURCE OF TRUTH)
  @override
  void initState() {
    super.initState();
    initVendors();
  }

  Future<void> loadVendors() async {
    final vendorList = await DatabaseHelper.instance.getVendors();

    setState(() {
      vendorslist = vendorList;
    });
  }

  /// ðŸ”µ SINGLE CLEAN INITIAL LOADER
  Future<void> initVendors() async {
    try {
      // Get vendors from Firestore
      final snapshot = await FirebaseFirestore.instance
          .collection('vendors')
          .get();

      // Firestore vendor names
      List<String> firestoreVendors = snapshot.docs
          .map((doc) => doc['vendorName'].toString())
          .toList();

      // SQLite vendor names
      List<String> sqliteVendors = await DatabaseHelper.instance.getVendors();

      // Delete vendors from SQLite that were removed from Firestore
      for (String vendor in sqliteVendors) {
        if (!firestoreVendors.contains(vendor)) {
          await DatabaseHelper.instance.deleteVendor(vendor);
        }
      }

      // Insert new vendors into SQLite
      for (String vendor in firestoreVendors) {
        await DatabaseHelper.instance.insertVendor(vendor);
      }

      // Refresh dropdown
      await loadVendors();
    } catch (e) {
      debugPrint("Vendor Sync Error: $e");
      await loadVendors();
    }
  }

  /// ðŸ”µ ADD VENDOR DIALOG
  Future<void> _showAddVendorDialog() async {
    if (isWindowsLiveReadOnlyTestMode) return;
    final controller = TextEditingController();

    await showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text("Add Vendor"),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(hintText: "Vendor"),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text("Cancel"),
          ),

          ElevatedButton(
            onPressed: isWindowsLiveReadOnlyTestMode
                ? null
                : () async {
                    final vendor = controller.text.trim();

                    if (vendor.isEmpty) return;

                    try {
                      // 1. Save in SQLite
                      await DatabaseHelper.instance.insertVendor(vendor);

                      // 2. Save in Firestore
                      await FirebaseFirestore.instance
                          .collection('vendors')
                          .add({
                            'vendorName': vendor,
                            'createdAt': Timestamp.now(),
                          });

                      if (!dialogContext.mounted) return;

                      // 3. Close dialog first
                      Navigator.pop(dialogContext);

                      // 4. Reload vendors (IMPORTANT)
                      final updated = await DatabaseHelper.instance
                          .getVendors();

                      if (!mounted) return;

                      setState(() {
                        vendorslist = updated;
                        selectedVendor = vendor;
                      });
                    } catch (e) {
                      debugPrint("Add vendor error: $e");
                    }
                  },
            child: const Text("Add"),
          ),
        ],
      ),
    );
  }

  final productController = TextEditingController();
  final orderNumberController = TextEditingController();
  final quantityController = TextEditingController();
  final priceController = TextEditingController();
  final paidAmountController = TextEditingController();
  final deliveryDateController = TextEditingController();
  final trialDateController = TextEditingController();

  double totalAmount = 0;
  double pendingAmount = 0;

  void calculateAmounts() {
    double quantity = double.tryParse(quantityController.text) ?? 0;

    double price = double.tryParse(priceController.text) ?? 0;

    double paid = double.tryParse(paidAmountController.text) ?? 0;

    setState(() {
      totalAmount = quantity * price;
      pendingAmount = totalAmount - paid;
    });
  }

  Future<void> _generateInternalOrderNumber() async {
    if (orderNumberController.text.trim().isNotEmpty) return;

    final vendor = selectedVendor?.trim();
    if (vendor == null || vendor.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a vendor first.')),
      );
      return;
    }

    try {
      final generated = await DatabaseHelper.instance
          .generateInternalOrderNumber(vendor);
      if (!mounted || orderNumberController.text.trim().isNotEmpty) return;
      orderNumberController.text = generated;
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not generate an order ID: $error')),
      );
    }
  }

  Future<void> pickImage(ImageSource source) async {
    final XFile? image = await picker.pickImage(source: source);

    if (image != null) {
      if (!mounted) return;

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text("Confirm Product Image"),
          content: Image.file(File(image.path), height: 250),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text("Cancel"),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text("OK"),
            ),
          ],
        ),
      );

      if (confirmed != true || !mounted) return;

      try {
        final managedFile = await _managedImageStorage.copyToManagedStorage(
          File(image.path),
        );
        if (!mounted) return;
        setState(() {
          selectedImage = managedFile;
        });
      } on FileSystemException catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: Colors.red, content: Text(error.message)),
        );
      }
    }
  }

  Widget _formSection({
    required String title,
    required IconData icon,
    required Widget child,
  }) {
    final accentColor = _sectionAccent(title);
    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.medium),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.large),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: accentColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(AppRadii.small),
                  ),
                  child: Icon(icon, color: accentColor, size: 20),
                ),
                const SizedBox(width: AppSpacing.small),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(
                      context,
                    ).textTheme.titleMedium?.copyWith(color: accentColor),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.large),
            child,
          ],
        ),
      ),
    );
  }

  Widget _amountSummary({
    required double width,
    required String label,
    required String value,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      width: width,
      padding: const EdgeInsets.all(AppSpacing.medium),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadii.small),
      ),
      child: Row(
        children: [
          Icon(icon, color: color),
          const SizedBox(width: AppSpacing.small),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Theme.of(context).textTheme.bodySmall),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Save Orders")),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.all(AppSpacing.screenPadding),
              children: [
                _formSection(
                  title: 'Vendor and order',
                  icon: Icons.store_outlined,
                  child: Column(
                    children: [
                      DropdownButtonFormField<String>(
                        initialValue: selectedVendor,
                        decoration: const InputDecoration(labelText: 'Vendor'),
                        items:
                            vendorslist.map((vendor) {
                              return DropdownMenuItem(
                                value: vendor,
                                child: Text(vendor),
                              );
                            }).toList()..add(
                              const DropdownMenuItem(
                                value: '__ADD_VENDOR__',
                                child: Row(
                                  children: [
                                    Icon(Icons.add),
                                    SizedBox(width: AppSpacing.small),
                                    Text('Add Vendor'),
                                  ],
                                ),
                              ),
                            ),
                        onChanged: (value) async {
                          if (value == '__ADD_VENDOR__') {
                            await _showAddVendorDialog();
                            final updated = await DatabaseHelper.instance
                                .getVendors();
                            setState(() {
                              vendorslist = updated;
                            });
                          } else {
                            setState(() {
                              selectedVendor = value;
                            });
                          }
                        },
                      ),
                      const SizedBox(height: AppSpacing.medium),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: orderNumberController,
                              keyboardType: TextInputType.text,
                              decoration: const InputDecoration(
                                labelText: 'Order Number',
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.small),
                          Tooltip(
                            message: 'Generate internal order ID',
                            child: IconButton.filledTonal(
                              onPressed: _generateInternalOrderNumber,
                              tooltip: 'Generate order ID',
                              icon: const Icon(Icons.auto_awesome_outlined),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                _formSection(
                  title: 'Product details',
                  icon: Icons.inventory_2_outlined,
                  child: Column(
                    children: [
                      TextField(
                        controller: productController,
                        decoration: const InputDecoration(
                          labelText: 'Product Name',
                        ),
                      ),
                      const SizedBox(height: AppSpacing.medium),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final fieldWidth = constraints.maxWidth >= 520
                              ? (constraints.maxWidth - AppSpacing.medium) / 2
                              : constraints.maxWidth;
                          return Wrap(
                            spacing: AppSpacing.medium,
                            runSpacing: AppSpacing.medium,
                            children: [
                              SizedBox(
                                width: fieldWidth,
                                child: TextField(
                                  controller: quantityController,
                                  keyboardType: TextInputType.number,
                                  onChanged: (_) => calculateAmounts(),
                                  decoration: const InputDecoration(
                                    labelText: 'Quantity',
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: fieldWidth,
                                child: TextField(
                                  controller: priceController,
                                  keyboardType: TextInputType.number,
                                  onChanged: (_) => calculateAmounts(),
                                  decoration: const InputDecoration(
                                    labelText: 'Price',
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
                _formSection(
                  title: 'Payment',
                  icon: Icons.payments_outlined,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: paidAmountController,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => calculateAmounts(),
                        decoration: const InputDecoration(
                          labelText: 'Paid Amount',
                        ),
                      ),
                      const SizedBox(height: AppSpacing.large),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final amountWidth = constraints.maxWidth >= 420
                              ? (constraints.maxWidth - AppSpacing.medium) / 2
                              : constraints.maxWidth;
                          return Wrap(
                            spacing: AppSpacing.medium,
                            runSpacing: AppSpacing.medium,
                            children: [
                              _amountSummary(
                                width: amountWidth,
                                label: 'Total amount',
                                value: 'â‚¹${totalAmount.toStringAsFixed(2)}',
                                icon: Icons.receipt_long_outlined,
                                color: AppColors.primary,
                              ),
                              _amountSummary(
                                width: amountWidth,
                                label: 'Pending amount',
                                value: 'â‚¹${pendingAmount.toStringAsFixed(2)}',
                                icon: Icons.hourglass_bottom_rounded,
                                color: pendingAmount > 0
                                    ? AppColors.warning
                                    : AppColors.success,
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
                _formSection(
                  title: 'Schedule',
                  icon: Icons.event_outlined,
                  child: Column(
                    children: [
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final fieldWidth = constraints.maxWidth >= 520
                              ? (constraints.maxWidth - AppSpacing.medium) / 2
                              : constraints.maxWidth;
                          return Wrap(
                            spacing: AppSpacing.medium,
                            runSpacing: AppSpacing.medium,
                            children: [
                              SizedBox(
                                width: fieldWidth,
                                child: TextField(
                                  controller: deliveryDateController,
                                  decoration: const InputDecoration(
                                    labelText: 'Delivery Date',
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: fieldWidth,
                                child: TextField(
                                  controller: trialDateController,
                                  decoration: const InputDecoration(
                                    labelText: 'Trial Date',
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: AppSpacing.medium),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Order date is set automatically when the order is saved.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
                _formSection(
                  title: 'Product image',
                  icon: Icons.image_outlined,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () {
                          showDialog(
                            context: context,
                            builder: (context) => AlertDialog(
                              title: const Text("Select Image Source"),
                              content: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (!Platform.isWindows)
                                    ListTile(
                                      leading: const Icon(Icons.camera_alt),
                                      title: const Text("Camera"),
                                      onTap: () {
                                        Navigator.pop(context);
                                        pickImage(ImageSource.camera);
                                      },
                                    ),
                                  ListTile(
                                    leading: Icon(
                                      Platform.isWindows
                                          ? Icons.folder_open
                                          : Icons.photo,
                                    ),
                                    title: Text(
                                      Platform.isWindows
                                          ? "Choose image file"
                                          : "Gallery",
                                    ),
                                    onTap: () {
                                      Navigator.pop(context);
                                      pickImage(ImageSource.gallery);
                                    },
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                        icon: const Icon(Icons.add_a_photo_outlined),
                        label: const Text('Choose product photo'),
                      ),
                      if (selectedImage != null) ...[
                        const SizedBox(height: AppSpacing.medium),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(AppRadii.small),
                          child: Image.file(
                            selectedImage!,
                            height: 140,
                            width: 180,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) =>
                                Container(
                                  height: 140,
                                  width: 180,
                                  color: AppColors.background,
                                  alignment: Alignment.center,
                                  child: const Icon(
                                    Icons.broken_image_outlined,
                                  ),
                                ),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.small),
                        const StatusIndicator(
                          label:
                              'Image saved on this device; upload retries after save',
                          type: StatusIndicatorType.success,
                        ),
                      ],
                    ],
                  ),
                ),

                SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.save_rounded),
                    label: const Text('Save Order'),
                    onPressed: _isSavingOrder || isWindowsLiveReadOnlyTestMode
                        ? null
                        : () async {
                            if (selectedImage != null &&
                                !await selectedImage!.exists()) {
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  backgroundColor: Colors.red,
                                  content: Text(
                                    'The locally saved product image is missing. '
                                    'Select it again before saving.',
                                  ),
                                ),
                              );
                              return;
                            }

                            setState(() {
                              _isSavingOrder = true;
                            });
                            try {
                              final firebaseId = createOrderSyncId();
                              final queueItemId = selectedImage == null
                                  ? null
                                  : createStableId();
                              final now = DateTime.now();
                              final orderData = {
                                'firebaseId': firebaseId,
                                'vendorName': selectedVendor ?? '',
                                'orderNumber': orderNumberController.text,
                                'productName': productController.text,
                                'quantity':
                                    double.tryParse(quantityController.text) ??
                                    0,
                                'price':
                                    double.tryParse(priceController.text) ?? 0,
                                'paidAmount':
                                    double.tryParse(
                                      paidAmountController.text,
                                    ) ??
                                    0,
                                'totalAmount': totalAmount,
                                'pendingAmount': pendingAmount,
                                'orderDate': now.millisecondsSinceEpoch,
                                'imagePath': selectedImage?.path ?? '',
                                'deliveryDate': deliveryDateController.text,
                                'trialDate': trialDateController.text,
                              };

                              await DatabaseHelper.instance.insertLocalOrder(
                                orderData,
                                queueItemId: queueItemId,
                                localImagePath: selectedImage?.path,
                              );

                              if (!context.mounted) return;
                              unawaited(() async {
                                try {
                                  await OfflineOrderSyncService.instance
                                      .processPending();
                                } catch (error) {
                                  debugPrint(
                                    'Background order synchronization failed: $error',
                                  );
                                  if (!mounted) return;
                                  ScaffoldMessenger.of(
                                    this.context,
                                  ).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'The order is saved locally. Cloud sync '
                                        'will retry when the app is available.',
                                      ),
                                    ),
                                  );
                                }
                              }());

                              await showDialog(
                                context: context,
                                builder: (context) => AlertDialog(
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  title: const Row(
                                    children: [
                                      Icon(
                                        Icons.check_circle,
                                        color: Colors.green,
                                        size: 30,
                                      ),
                                      SizedBox(width: 10),
                                      Text("Order Saved"),
                                    ],
                                  ),
                                  content: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        "The order is saved on this device. Cloud "
                                        "synchronization and image upload will retry "
                                        "when a network is available.",
                                        style: TextStyle(fontSize: 16),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.only(top: 12),
                                        child: _buildImageUploadProgress(
                                          OfflineOrderSyncService.instance,
                                        ),
                                      ),
                                    ],
                                  ),
                                  actions: [
                                    OutlinedButton.icon(
                                      icon: const Icon(Icons.add),
                                      label: const Text("Add New"),
                                      onPressed: () {
                                        Navigator.pop(context);

                                        setState(() {
                                          selectedVendor = null;

                                          orderNumberController.clear();
                                          productController.clear();
                                          quantityController.clear();
                                          priceController.clear();
                                          paidAmountController.clear();
                                          deliveryDateController.clear();
                                          trialDateController.clear();

                                          totalAmount = 0;
                                          pendingAmount = 0;

                                          selectedImage = null;
                                        });
                                      },
                                    ),
                                    ElevatedButton.icon(
                                      icon: const Icon(Icons.home),
                                      label: const Text("Home"),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.green,
                                        foregroundColor: Colors.white,
                                      ),
                                      onPressed: () {
                                        Navigator.pop(context);

                                        Navigator.of(
                                          context,
                                        ).pushAndRemoveUntil(
                                          MaterialPageRoute(
                                            builder: (_) =>
                                                const DashboardScreen(),
                                          ),
                                          (route) => false,
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              );
                            } catch (e) {
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  backgroundColor: Colors.red,
                                  content: Text(
                                    'Could not save the order locally: $e',
                                  ),
                                ),
                              );
                            } finally {
                              if (mounted) {
                                setState(() {
                                  _isSavingOrder = false;
                                });
                              }
                            }
                          },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class OrderDatabaseHomeScreen extends StatefulWidget {
  const OrderDatabaseHomeScreen({super.key});

  @override
  State<OrderDatabaseHomeScreen> createState() =>
      _OrderDatabaseHomeScreenState();
}

class VendorCardData {
  final String vendorName;
  final int orders;
  final double paid;
  final double pending;

  VendorCardData({
    required this.vendorName,
    required this.orders,
    required this.paid,
    required this.pending,
  });
}

class _OrderDatabaseHomeScreenState extends State<OrderDatabaseHomeScreen> {
  List<VendorCardData> vendors = [];
  bool isLoading = true;

  @override
  void initState() {
    super.initState();
    loadVendors();
  }

  Future<void> loadVendors() async {
    final vendorNames = await DatabaseHelper.instance.getVendors();

    List<VendorCardData> temp = [];

    for (final vendor in vendorNames) {
      final stats = await DatabaseHelper.instance.getVendorStatistics(vendor);

      temp.add(
        VendorCardData(
          vendorName: vendor,
          orders: stats["orders"],
          paid: stats["paid"],
          pending: stats["pending"],
        ),
      );
    }

    setState(() {
      vendors = temp;
      isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Order Database')),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : LayoutBuilder(
              builder: (context, constraints) {
                return CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.all(AppSpacing.screenPadding),
                      sliver: SliverToBoxAdapter(
                        child: FilledButton.icon(
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const OrderDatabaseScreen(),
                              ),
                            );
                          },
                          icon: const Icon(Icons.list_alt),
                          label: const Text('All Orders'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(52),
                          ),
                        ),
                      ),
                    ),
                    if (vendors.isEmpty)
                      const SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(child: Text('No vendors found')),
                      )
                    else
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.screenPadding,
                          0,
                          AppSpacing.screenPadding,
                          AppSpacing.screenPadding,
                        ),
                        sliver: SliverGrid.builder(
                          itemCount: vendors.length,
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 360,
                                mainAxisExtent: 200,
                                crossAxisSpacing: AppSpacing.medium,
                                mainAxisSpacing: AppSpacing.medium,
                              ),
                          itemBuilder: (context, index) {
                            final vendor = vendors[index];
                            final accentColor =
                                AppColors.accentPalette[index %
                                    AppColors.accentPalette.length];

                            return Card(
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => OrderDatabaseScreen(
                                        vendorName: vendor.vendorName,
                                      ),
                                    ),
                                  );
                                },
                                child: Padding(
                                  padding: const EdgeInsets.all(
                                    AppSpacing.large,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Container(
                                            width: 40,
                                            height: 40,
                                            decoration: BoxDecoration(
                                              color: accentColor.withValues(
                                                alpha: 0.1,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(
                                                    AppRadii.small,
                                                  ),
                                            ),
                                            child: Icon(
                                              Icons.store_outlined,
                                              color: accentColor,
                                            ),
                                          ),
                                          const SizedBox(
                                            width: AppSpacing.medium,
                                          ),
                                          Expanded(
                                            child: Text(
                                              vendor.vendorName,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .titleMedium
                                                  ?.copyWith(
                                                    color: accentColor,
                                                  ),
                                            ),
                                          ),
                                          const Icon(
                                            Icons.chevron_right,
                                            color: AppColors.textSecondary,
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: AppSpacing.medium),
                                      Row(
                                        children: [
                                          const Icon(
                                            Icons.inventory_2_outlined,
                                            size: 18,
                                            color: AppColors.textSecondary,
                                          ),
                                          const SizedBox(
                                            width: AppSpacing.small,
                                          ),
                                          Text(
                                            '${vendor.orders} orders',
                                            style: Theme.of(
                                              context,
                                            ).textTheme.bodyMedium,
                                          ),
                                        ],
                                      ),
                                      const Spacer(),
                                      Wrap(
                                        spacing: AppSpacing.small,
                                        runSpacing: AppSpacing.small,
                                        children: [
                                          StatusIndicator(
                                            label:
                                                'Paid â‚¹${vendor.paid.toStringAsFixed(0)}',
                                            type: StatusIndicatorType.success,
                                          ),
                                          StatusIndicator(
                                            label:
                                                'Pending â‚¹${vendor.pending.toStringAsFixed(0)}',
                                            type: StatusIndicatorType.warning,
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }
}

class OrderDatabaseScreen extends StatefulWidget {
  final String? vendorName;

  const OrderDatabaseScreen({super.key, this.vendorName});

  @override
  State<OrderDatabaseScreen> createState() => _OrderDatabaseScreenState();
}

class _OrderDatabaseScreenState extends State<OrderDatabaseScreen> {
  List<Map<String, dynamic>> orders = [];

  List<Map<String, dynamic>> filteredOrders = [];
  String selectedFilter = 'All';
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? ordersSubscription;

  @override
  void initState() {
    super.initState();
    listenToOrders();
  }

  @override
  void dispose() {
    ordersSubscription?.cancel();
    super.dispose();
  }

  void listenToOrders() {
    final query = FirebaseFirestore.instance.collection('orders');

    ordersSubscription = query.snapshots().listen(
      (snapshot) async {
        await syncOrdersFromSnapshot(snapshot);
      },
      onError: (error) async {
        debugPrint("orders sync error: $error");
        await loadLocalOrders();
      },
    );
  }

  Future<Position?> _getCurrentLocation() async {
    bool serviceEnabled = await Geolocator.isLocationServiceEnabled();

    if (!serviceEnabled) {
      if (!mounted) return null;

      await showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text("Location Required"),
          content: const Text(
            "Please turn on your phone's location service "
            "to mark this order as delivered.",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancel"),
            ),
          ],
        ),
      );

      return null;
    }

    LocationPermission permission = await Geolocator.checkPermission();

    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      if (!mounted) return null;

      await showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text("Location Permission"),
          content: const Text(
            "Location permission is required to record "
            "where the order was delivered.",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancel"),
            ),
          ],
        ),
      );

      return null;
    }

    return await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
    );
  }

  Future<void> _changeDeliveryStatus(Map<String, dynamic> order) async {
    if (isWindowsLiveReadOnlyTestMode) return;
    final bool currentlyDelivered =
        (order['delivered'] ?? 0) == 1 || order['delivered'] == true;

    final firebaseId = order['firebaseId']?.toString() ?? '';

    if (firebaseId.isEmpty) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("This order is not linked to Firebase.")),
      );

      return;
    }

    // ============================================================
    // ALREADY DELIVERED â†’ ASK WHETHER TO MARK NOT DELIVERED
    // ============================================================

    if (currentlyDelivered) {
      final bool? confirm = await showDialog<bool>(
        context: context,
        builder: (dialogContext) {
          return AlertDialog(
            title: const Text("Order Delivered"),
            content: const Text(
              "Do you want to mark this order as NOT DELIVERED?",
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.pop(dialogContext, false);
                },
                child: const Text("Cancel"),
              ),
              ElevatedButton(
                onPressed: () {
                  Navigator.pop(dialogContext, true);
                },
                child: const Text("Yes, Not Delivered"),
              ),
            ],
          );
        },
      );

      if (confirm != true) {
        return;
      }

      try {
        // Update Firestore
        await FirebaseFirestore.instance
            .collection('orders')
            .doc(firebaseId)
            .update({
              'delivered': false,
              'deliveredAt': null,
              'deliveryLatitude': null,
              'deliveryLongitude': null,
            });

        // Update SQLite
        await DatabaseHelper.instance.updateOrderByFirebaseId(firebaseId, {
          'delivered': 0,
          'deliveredAt': null,
          'deliveryLatitude': null,
          'deliveryLongitude': null,
        });

        await initOrders();

        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Order marked as not delivered.")),
        );
      } catch (e) {
        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.red,
            content: Text("Failed to update delivery status: $e"),
          ),
        );
      }

      return;
    }

    // ============================================================
    // NOT DELIVERED â†’ ASK WHETHER IT WAS DELIVERED
    // ============================================================

    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text("Confirm Delivery"),
          content: const Text("Did you deliver this order?"),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext, false);
              },
              child: const Text("Cancel"),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(dialogContext, true);
              },
              child: const Text("Yes, Delivered"),
            ),
          ],
        );
      },
    );

    if (confirm != true) {
      return;
    }

    // ============================================================
    // GET GPS ONLY AFTER USER CONFIRMS
    // ============================================================

    final Position? position = await _getCurrentLocation();

    if (position == null) {
      return;
    }

    final int deliveredAt = DateTime.now().millisecondsSinceEpoch;

    try {
      // ==========================================================
      // FIRESTORE = SOURCE OF TRUTH
      // ==========================================================

      await FirebaseFirestore.instance
          .collection('orders')
          .doc(firebaseId)
          .update({
            'delivered': true,
            'deliveredAt': deliveredAt,
            'deliveryLatitude': position.latitude,
            'deliveryLongitude': position.longitude,
          });

      // ==========================================================
      // SQLITE = LOCAL DISPLAY/CACHE
      // ==========================================================

      await DatabaseHelper.instance.updateOrderByFirebaseId(firebaseId, {
        'delivered': 1,
        'deliveredAt': deliveredAt,
        'deliveryLatitude': position.latitude,
        'deliveryLongitude': position.longitude,
      });

      // ==========================================================
      // REFRESH SCREEN
      // ==========================================================

      await initOrders();

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            "Order delivered.\n"
            "Location: ${position.latitude}, "
            "${position.longitude}",
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red,
          content: Text("Failed to save delivery status: $e"),
        ),
      );
    }
  }

  Future<void> initOrders() async {
    try {
      // ðŸ”µ 1. FETCH FROM FIRESTORE
      Query<Map<String, dynamic>> query = FirebaseFirestore.instance.collection(
        'orders',
      );

      if (widget.vendorName != null) {
        query = query.where('vendorName', isEqualTo: widget.vendorName);
      }

      final snapshot = await query.orderBy('orderDate', descending: true).get();

      await syncOrdersFromSnapshot(snapshot);

      // ðŸ”µ 2. CLEAR OLD SQLITE DATA

      // ðŸ”µ 3. SAVE FIRESTORE â†’ SQLITE

      // ðŸ”µ 4. LOAD FROM SQLITE (FOR UI)
    } catch (e) {
      debugPrint("initOrders error: $e");
      await loadLocalOrders();
    }
  }

  Future<void> syncOrdersFromSnapshot(
    QuerySnapshot<Map<String, dynamic>> snapshot,
  ) async {
    // Keep track of every Firestore document ID
    final firestoreIds = <String>{};
    final pendingLocalIds =
        (await DatabaseHelper.instance.getPendingFirebaseIds()).toSet();

    for (final doc in snapshot.docs) {
      firestoreIds.add(doc.id);

      final data = doc.data();

      final existing = await DatabaseHelper.instance.getOrderByFirebaseId(
        doc.id,
      );

      if (existing != null && pendingLocalIds.contains(doc.id)) {
        continue;
      }

      final order = {
        'firebaseId': doc.id,
        'vendorName': data['vendorName'],
        'orderNumber': data['orderNumber'],
        'productName': data['productName'],
        'quantity': data['quantity'],
        'price': data['price'],
        'paidAmount': data['paidAmount'],
        'totalAmount': data['totalAmount'],
        'pendingAmount': data['pendingAmount'],
        'deliveryDate': _localDateText(data['deliveryDate']),
        'trialDate': _localDateText(data['trialDate']),
        'orderDate': localOrderDate(data['orderDate']),
        'imagePath': existing?['imagePath']?.toString().isNotEmpty == true
            ? existing!['imagePath']
            : data['imagePath'],
        if (data['localImageServerId'] != null ||
            existing?['localImageServerId'] != null)
          'localImageServerId':
              data['localImageServerId'] ?? existing?['localImageServerId'],
        if (data['localImageServerExtension'] != null ||
            existing?['localImageServerExtension'] != null)
          'localImageServerExtension':
              data['localImageServerExtension'] ??
              existing?['localImageServerExtension'],
        'delivered': data['delivered'] == true || data['delivered'] == 1
            ? 1
            : 0,
        'deliveredAt': data['deliveredAt'],
        'deliveryLatitude': data['deliveryLatitude'],
        'deliveryLongitude': data['deliveryLongitude'],
      };

      if (existing == null) {
        // New order â†’ insert into SQLite
        await DatabaseHelper.instance.insertOrder(order);
      } else {
        // Existing order â†’ update SQLite
        await DatabaseHelper.instance.updateOrderByFirebaseId(doc.id, order);
      }
    }

    // Remove orders that no longer exist in Firestore
    final sqliteIds = widget.vendorName == null
        ? await DatabaseHelper.instance.getAllFirebaseIds()
        : (await DatabaseHelper.instance.getOrdersByVendorName(
                widget.vendorName!,
              ))
              .map((order) => order['firebaseId']?.toString() ?? '')
              .where((id) => id.isNotEmpty)
              .toList();

    for (final id in sqliteIds) {
      if (!snapshot.metadata.isFromCache &&
          !firestoreIds.contains(id) &&
          !pendingLocalIds.contains(id)) {
        await DatabaseHelper.instance.deleteOrderByFirebaseId(id);
      }
    }

    await loadLocalOrders();
  }

  Future<void> loadLocalOrders() async {
    List<Map<String, dynamic>> data;

    if (widget.vendorName == null) {
      data = await DatabaseHelper.instance.getOrders();
    } else {
      data = await DatabaseHelper.instance.getOrdersByVendorName(
        widget.vendorName!,
      );
    }

    if (!mounted) return;

    setState(() {
      orders = data;
      filteredOrders = data;
    });
  }

  void searchOrders(String query) {
    setState(() {
      filteredOrders = orders.where((order) {
        final vendor = order['vendorName'].toString().toLowerCase();

        final orderNumber = order['orderNumber'].toString().toLowerCase();

        final product = order['productName'].toString().toLowerCase();

        return vendor.contains(query.toLowerCase()) ||
            product.contains(query.toLowerCase()) ||
            orderNumber.contains(query.toLowerCase());
      }).toList();
    });
  }

  void filterOrders(String value) {
    setState(() {
      selectedFilter = value;

      if (value == 'All') {
        filteredOrders = orders;
      } else if (value == 'Pending') {
        filteredOrders = orders.where((order) {
          return (order['pendingAmount'] ?? 0) > 0;
        }).toList();
      } else if (value == 'Paid') {
        filteredOrders = orders.where((order) {
          return (order['pendingAmount'] ?? 0) <= 0;
        }).toList();
      }
    });
  }

  Future<void> _showCompactOrderDetails(Map<String, dynamic> order) async {
    final syncService = OfflineOrderSyncService.instance;
    final orderId = order['firebaseId'].toString();
    var imageStatusFuture = syncService.imageStatusForOrder(orderId);
    var isRetryingImage = false;
    String? retryFeedback;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Dialog(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 520,
              maxHeight: MediaQuery.sizeOf(context).height * 0.85,
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.large,
                    AppSpacing.large,
                    AppSpacing.large,
                    AppSpacing.small,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Order ${order['orderNumber']}',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.large,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _orderDetailsSection(
                          context,
                          title: 'Order information',
                          icon: Icons.receipt_long_outlined,
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final tileWidth = constraints.maxWidth >= 440
                                  ? (constraints.maxWidth - AppSpacing.medium) /
                                        2
                                  : constraints.maxWidth;
                              final parsedDate = parseOrderDate(
                                order['orderDate'],
                              );
                              return Wrap(
                                spacing: AppSpacing.medium,
                                runSpacing: AppSpacing.medium,
                                children: [
                                  _orderDetailTile(
                                    context,
                                    tileWidth,
                                    'Vendor',
                                    order['vendorName'],
                                    Icons.store_outlined,
                                  ),
                                  _orderDetailTile(
                                    context,
                                    tileWidth,
                                    'Product',
                                    order['productName'],
                                    Icons.inventory_2_outlined,
                                  ),
                                  _orderDetailTile(
                                    context,
                                    tileWidth,
                                    'Order date',
                                    parsedDate?.toString().split(' ').first,
                                    Icons.calendar_today_outlined,
                                  ),
                                  _orderDetailTile(
                                    context,
                                    tileWidth,
                                    'Quantity',
                                    order['quantity'],
                                    Icons.numbers_outlined,
                                  ),
                                  _orderDetailTile(
                                    context,
                                    tileWidth,
                                    'Price',
                                    'â‚¹${order['price']}',
                                    Icons.sell_outlined,
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                        _orderDetailsSection(
                          context,
                          title: 'Financial summary',
                          icon: Icons.payments_outlined,
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final itemWidth =
                                  (constraints.maxWidth -
                                      AppSpacing.medium * 2) /
                                  3;
                              final isPaymentPending =
                                  (order['pendingAmount'] ?? 0) > 0;
                              return Wrap(
                                spacing: AppSpacing.medium,
                                runSpacing: AppSpacing.medium,
                                children: [
                                  _orderFinancialTile(
                                    context,
                                    itemWidth,
                                    'Total',
                                    order['totalAmount'],
                                    AppColors.primary,
                                  ),
                                  _orderFinancialTile(
                                    context,
                                    itemWidth,
                                    'Paid',
                                    order['paidAmount'],
                                    AppColors.success,
                                  ),
                                  _orderFinancialTile(
                                    context,
                                    itemWidth,
                                    'Pending',
                                    order['pendingAmount'],
                                    isPaymentPending
                                        ? AppColors.warning
                                        : AppColors.textSecondary,
                                  ),
                                  StatusIndicator(
                                    label: isPaymentPending
                                        ? 'Payment pending'
                                        : 'Paid',
                                    type: isPaymentPending
                                        ? StatusIndicatorType.warning
                                        : StatusIndicatorType.success,
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                        _orderDetailsSection(
                          context,
                          title: 'Delivery and trial',
                          icon: Icons.event_note_outlined,
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final tileWidth = constraints.maxWidth >= 440
                                  ? (constraints.maxWidth - AppSpacing.medium) /
                                        2
                                  : constraints.maxWidth;
                              return Wrap(
                                spacing: AppSpacing.medium,
                                runSpacing: AppSpacing.medium,
                                children: [
                                  _orderDetailTile(
                                    context,
                                    tileWidth,
                                    'Delivery date',
                                    order['deliveryDate'],
                                    Icons.local_shipping_outlined,
                                  ),
                                  _orderDetailTile(
                                    context,
                                    tileWidth,
                                    'Trial date',
                                    order['trialDate'],
                                    Icons.event_available_outlined,
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                        _orderDetailsSection(
                          context,
                          title: 'Product image',
                          icon: Icons.image_outlined,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(AppRadii.small),
                            child: SizedBox(
                              height: 180,
                              width: double.infinity,
                              child: _orderImageContent(order),
                            ),
                          ),
                        ),
                        _orderDetailsSection(
                          context,
                          title: 'Image upload',
                          icon: Icons.cloud_upload_outlined,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              FutureBuilder<Map<String, dynamic>?>(
                                future: imageStatusFuture,
                                builder: (context, snapshot) {
                                  if (snapshot.connectionState ==
                                      ConnectionState.waiting) {
                                    return const LinearProgressIndicator();
                                  }

                                  final status = snapshot.data?['uploadStatus']
                                      ?.toString();
                                  final canRetry =
                                      status == 'failed' ||
                                      status == 'retryable' ||
                                      status == 'reconciliation';
                                  final statusType = switch (status) {
                                    'uploaded' => StatusIndicatorType.success,
                                    'failed' => StatusIndicatorType.error,
                                    'retryable' ||
                                    'reconciliation' ||
                                    'pending' => StatusIndicatorType.warning,
                                    _ => StatusIndicatorType.info,
                                  };
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      StatusIndicator(
                                        label: status ?? 'No upload status',
                                        type: statusType,
                                      ),
                                      const SizedBox(height: AppSpacing.small),
                                      SelectableText(
                                        _imageUploadStatusText(snapshot.data),
                                      ),
                                      if (!canRetry)
                                        Text(
                                          _imageRetryFeedback(
                                            false,
                                            snapshot.data,
                                          ),
                                          style: Theme.of(
                                            context,
                                          ).textTheme.bodySmall,
                                        ),
                                      if (canRetry)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: AppSpacing.small,
                                          ),
                                          child: SizedBox(
                                            width: double.infinity,
                                            child: FilledButton.icon(
                                              onPressed:
                                                  isRetryingImage ||
                                                      isWindowsLiveReadOnlyTestMode
                                                  ? null
                                                  : () async {
                                                      final id =
                                                          order['firebaseId']
                                                              ?.toString();
                                                      if (id == null ||
                                                          id.isEmpty) {
                                                        setDialogState(() {
                                                          retryFeedback =
                                                              'This order has no image upload ID to retry.';
                                                        });
                                                        return;
                                                      }
                                                      setDialogState(() {
                                                        isRetryingImage = true;
                                                        retryFeedback = null;
                                                      });
                                                      try {
                                                        final retried =
                                                            await syncService
                                                                .retryImageUpload(
                                                                  id,
                                                                );
                                                        final latestStatus =
                                                            await syncService
                                                                .imageStatusForOrder(
                                                                  id,
                                                                );
                                                        if (!context.mounted) {
                                                          return;
                                                        }
                                                        setDialogState(() {
                                                          imageStatusFuture =
                                                              Future.value(
                                                                latestStatus,
                                                              );
                                                          retryFeedback =
                                                              _imageRetryFeedback(
                                                                retried,
                                                                latestStatus,
                                                              );
                                                          isRetryingImage =
                                                              false;
                                                        });
                                                      } catch (error) {
                                                        if (!context.mounted) {
                                                          return;
                                                        }
                                                        setDialogState(() {
                                                          retryFeedback =
                                                              'Could not retry the image upload: $error';
                                                          isRetryingImage =
                                                              false;
                                                        });
                                                      }
                                                    },
                                              icon: isRetryingImage
                                                  ? const SizedBox(
                                                      width: 18,
                                                      height: 18,
                                                      child:
                                                          CircularProgressIndicator(
                                                            strokeWidth: 2,
                                                          ),
                                                    )
                                                  : const Icon(Icons.refresh),
                                              label: const Text(
                                                'Retry image upload',
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  );
                                },
                              ),
                              if (isRetryingImage || retryFeedback != null) ...[
                                const SizedBox(height: AppSpacing.small),
                                _buildImageUploadProgress(
                                  syncService,
                                  retrying: isRetryingImage,
                                ),
                              ],
                              if (retryFeedback != null) ...[
                                const SizedBox(height: AppSpacing.small),
                                Text(retryFeedback!),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.medium),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: AppSpacing.small,
                    runSpacing: AppSpacing.small,
                    children: [
                      TextButton.icon(
                        onPressed: () async {
                          Navigator.pop(context);
                          if (!mounted) return;
                          await showDialog<void>(
                            context: this.context,
                            builder: (context) => AlertDialog(
                              title: const Text('Product Image'),
                              content: SizedBox(
                                width: 400,
                                height: 350,
                                child: _orderImageContent(order),
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(context),
                                  child: const Text('Close'),
                                ),
                              ],
                            ),
                          );
                        },
                        icon: const Icon(Icons.image_outlined),
                        label: const Text('View image'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Close'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _orderDetailsSection(
    BuildContext context, {
    required String title,
    required IconData icon,
    required Widget child,
  }) {
    final accentColor = _sectionAccent(title);
    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.medium),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.medium),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: accentColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(AppRadii.small),
                  ),
                  child: Icon(icon, size: 18, color: accentColor),
                ),
                const SizedBox(width: AppSpacing.small),
                Text(
                  title,
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(color: accentColor),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.medium),
            child,
          ],
        ),
      ),
    );
  }

  Widget _orderDetailTile(
    BuildContext context,
    double width,
    String label,
    dynamic value,
    IconData icon,
  ) {
    final text = value?.toString().trim() ?? '';
    return SizedBox(
      width: width,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: AppColors.textSecondary),
          const SizedBox(width: AppSpacing.small),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Theme.of(context).textTheme.bodySmall),
                Text(
                  text.isEmpty ? 'Not provided' : text,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: AppColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _orderFinancialTile(
    BuildContext context,
    double width,
    String label,
    dynamic value,
    Color color,
  ) {
    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          Text(
            'â‚¹${value ?? ''}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteOrderFromCompactCard(Map<String, dynamic> order) async {
    if (isWindowsLiveReadOnlyTestMode) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete Order'),
        content: Text(
          'Are you sure you want to delete the order of ${order['vendorName']}?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final deletedOrder = Map<String, dynamic>.from(order);
    final firebaseId = order['firebaseId']?.toString() ?? '';

    try {
      if (firebaseId.isNotEmpty) {
        await FirebaseFirestore.instance
            .collection('orders')
            .doc(firebaseId)
            .delete();
      }

      await DatabaseHelper.instance.deleteOrder(order['id']);

      if (firebaseId.isNotEmpty) {
        await OrderHistoryService.instance.logAction(
          action: 'DELETE',
          firebaseId: firebaseId,
          order: deletedOrder,
        );
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Order Deleted Successfully')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Delete Failed\n$error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (Platform.isWindows) {
      return _buildWindowsOrderList();
    }
    if (MediaQuery.sizeOf(context).width < 960) {
      return _buildCompactOrderList();
    }
    return _buildWideOrderList();
  }

  Widget _buildCompactOrderList() {
    return Scaffold(
      appBar: AppBar(title: Text(widget.vendorName ?? 'Order List')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.screenPadding,
              AppSpacing.medium,
              AppSpacing.screenPadding,
              0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${orders.length} total orders',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: AppSpacing.medium),
                TextField(
                  onChanged: searchOrders,
                  decoration: const InputDecoration(
                    hintText: 'Search vendor, order or product',
                    prefixIcon: Icon(Icons.search),
                  ),
                ),
                const SizedBox(height: AppSpacing.small),
                DropdownButtonFormField<String>(
                  initialValue: selectedFilter,
                  decoration: const InputDecoration(
                    labelText: 'Payment status',
                  ),
                  items: const [
                    DropdownMenuItem(value: 'All', child: Text('All Orders')),
                    DropdownMenuItem(
                      value: 'Pending',
                      child: Text('Pending Payments'),
                    ),
                    DropdownMenuItem(value: 'Paid', child: Text('Paid Orders')),
                  ],
                  onChanged: (value) {
                    if (value != null) filterOrders(value);
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: filteredOrders.isEmpty
                ? const Center(child: Text('No Orders Found'))
                : ListView.builder(
                    padding: const EdgeInsets.all(AppSpacing.screenPadding),
                    itemCount: filteredOrders.length,
                    itemBuilder: (context, index) {
                      final order = filteredOrders[index];
                      final orderDate =
                          parseOrderDate(
                            order['orderDate'],
                          )?.toString().split(' ').first ??
                          'Unknown';
                      final isPaid = (order['pendingAmount'] ?? 0) <= 0;
                      final delivered = (order['delivered'] ?? 0) == 1;

                      return Card(
                        margin: const EdgeInsets.only(
                          bottom: AppSpacing.medium,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(AppSpacing.large),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Order ${order['orderNumber']}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium
                                              ?.copyWith(
                                                color: AppColors.primary,
                                              ),
                                        ),
                                        const SizedBox(
                                          height: AppSpacing.xSmall,
                                        ),
                                        Text(
                                          '${order['vendorName']} Â· ${order['productName']}',
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(
                                            context,
                                          ).textTheme.bodyMedium,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: AppSpacing.small),
                                  StatusIndicator(
                                    label: isPaid ? 'Paid' : 'Payment pending',
                                    type: isPaid
                                        ? StatusIndicatorType.success
                                        : StatusIndicatorType.warning,
                                  ),
                                ],
                              ),
                              const SizedBox(height: AppSpacing.medium),
                              Wrap(
                                spacing: AppSpacing.large,
                                runSpacing: AppSpacing.small,
                                children: [
                                  _orderInfo('Order date', orderDate),
                                  _orderInfo('Quantity', order['quantity']),
                                  _orderInfo('Delivery', order['deliveryDate']),
                                  _orderInfo('Trial', order['trialDate']),
                                ],
                              ),
                              const SizedBox(height: AppSpacing.medium),
                              Wrap(
                                spacing: AppSpacing.large,
                                runSpacing: AppSpacing.small,
                                children: [
                                  _orderAmount(
                                    'Total',
                                    'â‚¹${order['totalAmount']}',
                                    AppColors.primary,
                                  ),
                                  _orderAmount(
                                    'Paid',
                                    'â‚¹${order['paidAmount']}',
                                    AppColors.success,
                                  ),
                                  _orderAmount(
                                    'Pending',
                                    'â‚¹${order['pendingAmount']}',
                                    isPaid
                                        ? AppColors.textSecondary
                                        : AppColors.warning,
                                  ),
                                ],
                              ),
                              const Divider(height: AppSpacing.xLarge),
                              Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: AppSpacing.small,
                                runSpacing: AppSpacing.small,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Checkbox(
                                        value: delivered,
                                        onChanged: isWindowsLiveReadOnlyTestMode
                                            ? null
                                            : (_) =>
                                                  _changeDeliveryStatus(order),
                                      ),
                                      const Text('Delivered'),
                                    ],
                                  ),
                                  Wrap(
                                    spacing: AppSpacing.xSmall,
                                    children: [
                                      TextButton.icon(
                                        onPressed: () =>
                                            _showCompactOrderDetails(order),
                                        icon: const Icon(Icons.info_outline),
                                        label: const Text('Details'),
                                      ),
                                      IconButton(
                                        tooltip: 'Edit order',
                                        onPressed: isWindowsLiveReadOnlyTestMode
                                            ? null
                                            : () async {
                                                final result =
                                                    await Navigator.push(
                                                      context,
                                                      MaterialPageRoute(
                                                        builder: (context) =>
                                                            EditOrderScreen(
                                                              order: order,
                                                            ),
                                                      ),
                                                    );
                                                if (result == true) {
                                                  initOrders();
                                                }
                                              },
                                        icon: const Icon(Icons.edit_outlined),
                                      ),
                                      IconButton(
                                        tooltip: 'Delete order',
                                        onPressed: isWindowsLiveReadOnlyTestMode
                                            ? null
                                            : () => _deleteOrderFromCompactCard(
                                                order,
                                              ),
                                        color: AppColors.error,
                                        icon: const Icon(Icons.delete_outline),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _orderInfo(String label, dynamic value) {
    final text = value?.toString() ?? '';
    if (text.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        Text(text, style: Theme.of(context).textTheme.bodyMedium),
      ],
    );
  }

  Widget _orderAmount(String label, String value, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        Text(
          value,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            color: color,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _buildWindowsOrderList() {
    return WindowsPlutoOrderPrototype(
      orders: List<Map<String, dynamic>>.unmodifiable(orders),
      title: widget.vendorName ?? 'Order List',
      showCloseButton: false,
      readOnly: isWindowsLiveReadOnlyTestMode,
      onDetails: _showCompactOrderDetails,
      onDeliveryChanged: _changeDeliveryStatus,
      onDelete: _deleteOrderFromCompactCard,
      onEdit: (order) async {
        if (isWindowsLiveReadOnlyTestMode) return;
        final result = await Navigator.push<bool>(
          context,
          MaterialPageRoute<bool>(
            builder: (_) => EditOrderScreen(order: order),
          ),
        );
        if (result == true) await initOrders();
      },
    );
  }

  Widget _buildWideOrderList() {
    return Scaffold(
      appBar: AppBar(title: Text(widget.vendorName ?? 'Order List')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              "Total Orders: ${orders.length}",
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: TextField(
              onChanged: searchOrders,
              decoration: const InputDecoration(
                hintText: "Search Customer or Product",
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: DropdownButton<String>(
              value: selectedFilter,
              isExpanded: true,
              items: const [
                DropdownMenuItem(value: 'All', child: Text('All Orders')),
                DropdownMenuItem(
                  value: 'Pending',
                  child: Text('Pending Payments'),
                ),
                DropdownMenuItem(value: 'Paid', child: Text('Paid Orders')),
              ],
              onChanged: (value) {
                if (value != null) {
                  filterOrders(value);
                }
              },
            ),
          ),
          Expanded(
            child: filteredOrders.isEmpty
                ? const Center(child: Text("No Orders Found"))
                : DesktopTableScrollView(
                    child: DataTable(
                      showCheckboxColumn: false,
                      columns: const [
                        DataColumn(label: Text("Delivered")),
                        DataColumn(label: Text("Date")),
                        DataColumn(label: Text("Vendor")),
                        DataColumn(label: Text("Order No")),
                        DataColumn(label: Text("Product")),
                        DataColumn(label: Text("Qty")),
                        DataColumn(label: Text("Total")),
                        DataColumn(label: Text("Paid")),
                        DataColumn(label: Text("Pending")),
                        DataColumn(label: Text("Payment")),
                        DataColumn(label: Text("Edit")),
                        DataColumn(label: Text("Delete")),
                      ],
                      rows: filteredOrders.map((order) {
                        final orderDate =
                            parseOrderDate(
                              order['orderDate'],
                            )?.toString().split(' ').first ??
                            'Unknown';

                        return DataRow(
                          onSelectChanged: (_) {
                            _showCompactOrderDetails(order);
                          },
                          cells: [
                            DataCell(
                              Checkbox(
                                value: (order['delivered'] ?? 0) == 1,
                                onChanged: isWindowsLiveReadOnlyTestMode
                                    ? null
                                    : (_) {
                                        _changeDeliveryStatus(order);
                                      },
                              ),
                            ),
                            DataCell(Text(orderDate)),

                            DataCell(Text(order['vendorName'].toString())),
                            DataCell(Text(order['orderNumber'].toString())),
                            DataCell(Text(order['productName'].toString())),
                            DataCell(Text(order['quantity'].toString())),
                            DataCell(Text("â‚¹${order['totalAmount']}")),
                            DataCell(Text("â‚¹${order['paidAmount']}")),
                            DataCell(Text("â‚¹${order['pendingAmount']}")),
                            DataCell(
                              StatusIndicator(
                                label: (order['pendingAmount'] ?? 0) > 0
                                    ? 'Pending'
                                    : 'Paid',
                                type: (order['pendingAmount'] ?? 0) > 0
                                    ? StatusIndicatorType.warning
                                    : StatusIndicatorType.success,
                              ),
                            ),
                            DataCell(
                              IconButton(
                                icon: const Icon(
                                  Icons.edit,
                                  color: Colors.blue,
                                ),
                                onPressed: isWindowsLiveReadOnlyTestMode
                                    ? null
                                    : () async {
                                        final result = await Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (context) =>
                                                EditOrderScreen(order: order),
                                          ),
                                        );

                                        if (result == true) {
                                          initOrders();
                                        }
                                      },
                              ),
                            ),
                            DataCell(
                              IconButton(
                                icon: const Icon(
                                  Icons.delete,
                                  color: Colors.red,
                                ),
                                onPressed: isWindowsLiveReadOnlyTestMode
                                    ? null
                                    : () {
                                        if (isWindowsLiveReadOnlyTestMode) {
                                          return;
                                        }
                                        showDialog(
                                          context: context,
                                          builder: (dialogContext) => AlertDialog(
                                            title: const Text("Delete Order"),
                                            content: Text(
                                              "Are you sure you want to delete the order of ${order['vendorName']}?",
                                            ),
                                            actions: [
                                              TextButton(
                                                onPressed: () {
                                                  Navigator.pop(dialogContext);
                                                },
                                                child: const Text("Cancel"),
                                              ),

                                              ElevatedButton(
                                                style: ElevatedButton.styleFrom(
                                                  backgroundColor: Colors.red,
                                                  foregroundColor: Colors.white,
                                                ),
                                                child: const Text("Delete"),

                                                onPressed: () async {
                                                  if (isWindowsLiveReadOnlyTestMode) {
                                                    return;
                                                  }
                                                  // Close dialog immediately
                                                  Navigator.pop(dialogContext);

                                                  final deletedOrder =
                                                      Map<String, dynamic>.from(
                                                        order,
                                                      );

                                                  final firebaseId =
                                                      order['firebaseId']
                                                          ?.toString() ??
                                                      '';

                                                  try {
                                                    // Delete from Firestore
                                                    if (firebaseId.isNotEmpty) {
                                                      await FirebaseFirestore
                                                          .instance
                                                          .collection('orders')
                                                          .doc(firebaseId)
                                                          .delete();
                                                    }

                                                    // Delete from SQLite
                                                    await DatabaseHelper
                                                        .instance
                                                        .deleteOrder(
                                                          order['id'],
                                                        );

                                                    if (firebaseId.isNotEmpty) {
                                                      await OrderHistoryService
                                                          .instance
                                                          .logAction(
                                                            action: "DELETE",
                                                            firebaseId:
                                                                firebaseId,
                                                            order: deletedOrder,
                                                          );
                                                    }

                                                    if (!mounted) return;

                                                    ScaffoldMessenger.of(
                                                      context,
                                                    ).showSnackBar(
                                                      const SnackBar(
                                                        backgroundColor:
                                                            Colors.green,
                                                        content: Text(
                                                          "Order Deleted Successfully",
                                                        ),
                                                      ),
                                                    );
                                                  } catch (e) {
                                                    if (!mounted) return;

                                                    ScaffoldMessenger.of(
                                                      context,
                                                    ).showSnackBar(
                                                      SnackBar(
                                                        backgroundColor:
                                                            Colors.red,
                                                        content: Text(
                                                          "Delete Failed\n$e",
                                                        ),
                                                      ),
                                                    );
                                                  }
                                                },
                                              ),
                                            ],
                                          ),
                                        );
                                      },
                              ),
                            ),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class EditOrderScreen extends StatefulWidget {
  final Map<String, dynamic> order;

  const EditOrderScreen({super.key, required this.order});

  @override
  State<EditOrderScreen> createState() => _EditOrderScreenState();
}

class _EditOrderScreenState extends State<EditOrderScreen> {
  late TextEditingController vendorController;
  late TextEditingController orderNumberController;
  late TextEditingController productController;
  late TextEditingController quantityController;
  late TextEditingController priceController;
  late TextEditingController paidController;

  @override
  void initState() {
    super.initState();

    vendorController = TextEditingController(
      text: widget.order['vendorName'].toString(),
    );

    orderNumberController = TextEditingController(
      text: widget.order['orderNumber'].toString(),
    );

    productController = TextEditingController(
      text: widget.order['productName'].toString(),
    );

    quantityController = TextEditingController(
      text: widget.order['quantity'].toString(),
    );

    priceController = TextEditingController(
      text: widget.order['price'].toString(),
    );

    paidController = TextEditingController(
      text: widget.order['paidAmount'].toString(),
    );
  }

  Widget _editSection({
    required String title,
    required IconData icon,
    required Widget child,
  }) {
    final accentColor = _sectionAccent(title);
    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.medium),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.large),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: accentColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(AppRadii.small),
                  ),
                  child: Icon(icon, color: accentColor, size: 20),
                ),
                const SizedBox(width: AppSpacing.small),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(
                      context,
                    ).textTheme.titleMedium?.copyWith(color: accentColor),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.large),
            child,
          ],
        ),
      ),
    );
  }

  Widget _savedAmountSummary({
    required double width,
    required String label,
    required dynamic value,
  }) {
    return Container(
      width: width,
      padding: const EdgeInsets.all(AppSpacing.medium),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(AppRadii.small),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          Text(
            'â‚¹$value',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: AppColors.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Edit Order")),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.all(AppSpacing.screenPadding),
              children: [
                _editSection(
                  title: 'Vendor and order',
                  icon: Icons.store_outlined,
                  child: Column(
                    children: [
                      TextField(
                        controller: vendorController,
                        decoration: const InputDecoration(labelText: 'Vendor'),
                      ),
                      const SizedBox(height: AppSpacing.medium),
                      TextField(
                        controller: orderNumberController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Order Number',
                        ),
                      ),
                    ],
                  ),
                ),
                _editSection(
                  title: 'Product details',
                  icon: Icons.inventory_2_outlined,
                  child: Column(
                    children: [
                      TextField(
                        controller: productController,
                        decoration: const InputDecoration(
                          labelText: 'Product Name',
                        ),
                      ),
                      const SizedBox(height: AppSpacing.medium),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final fieldWidth = constraints.maxWidth >= 520
                              ? (constraints.maxWidth - AppSpacing.medium) / 2
                              : constraints.maxWidth;
                          return Wrap(
                            spacing: AppSpacing.medium,
                            runSpacing: AppSpacing.medium,
                            children: [
                              SizedBox(
                                width: fieldWidth,
                                child: TextField(
                                  controller: quantityController,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Quantity',
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: fieldWidth,
                                child: TextField(
                                  controller: priceController,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Price',
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
                _editSection(
                  title: 'Payment',
                  icon: Icons.payments_outlined,
                  child: Column(
                    children: [
                      TextField(
                        controller: paidController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Paid Amount',
                        ),
                      ),
                      const SizedBox(height: AppSpacing.large),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final summaryWidth = constraints.maxWidth >= 420
                              ? (constraints.maxWidth - AppSpacing.medium) / 2
                              : constraints.maxWidth;
                          return Wrap(
                            spacing: AppSpacing.medium,
                            runSpacing: AppSpacing.medium,
                            children: [
                              _savedAmountSummary(
                                width: summaryWidth,
                                label: 'Saved total (before update)',
                                value: widget.order['totalAmount'],
                              ),
                              _savedAmountSummary(
                                width: summaryWidth,
                                label: 'Saved pending (before update)',
                                value: widget.order['pendingAmount'],
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.large),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.info_outline,
                          color: AppColors.secondary,
                        ),
                        const SizedBox(width: AppSpacing.medium),
                        Expanded(
                          child: Text(
                            'Delivery and trial dates, order date, and product '
                            'image are preserved from the saved order.',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.medium),
                SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.save_outlined),
                    label: const Text('Update Order'),
                    onPressed: isWindowsLiveReadOnlyTestMode
                        ? null
                        : () async {
                            double quantity =
                                double.tryParse(quantityController.text) ?? 0;

                            double price =
                                double.tryParse(priceController.text) ?? 0;

                            double paid =
                                double.tryParse(paidController.text) ?? 0;

                            double total = quantity * price;
                            double pending = total - paid;

                            final updatedOrder = {
                              'vendorName': vendorController.text,
                              'orderNumber': orderNumberController.text,
                              'productName': productController.text,
                              'quantity': quantity,
                              'price': price,
                              'paidAmount': paid,
                              'totalAmount': total,
                              'pendingAmount': pending,
                              'orderDate': widget.order['orderDate'],
                              'imagePath': widget.order['imagePath'],
                              'localImageServerId':
                                  widget.order['localImageServerId'],
                              'localImageServerExtension':
                                  widget.order['localImageServerExtension'],
                              'deliveryDate': widget.order['deliveryDate'],
                              'trialDate': widget.order['trialDate'],
                            };

                            final firestoreUpdatedOrder = {
                              ...updatedOrder,
                              'orderDate': firestoreOrderDate(
                                updatedOrder['orderDate'],
                              ),
                              'deliveryDate': firestoreOrderDate(
                                updatedOrder['deliveryDate'],
                              ),
                              'trialDate': firestoreOrderDate(
                                updatedOrder['trialDate'],
                              ),
                            };

                            final firebaseId =
                                widget.order['firebaseId']?.toString() ?? '';

                            // 1. Update Firestore (Source of Truth)
                            if (firebaseId.isNotEmpty) {
                              await FirebaseFirestore.instance
                                  .collection('orders')
                                  .doc(firebaseId)
                                  .update(firestoreUpdatedOrder);
                            }

                            // 2. Update SQLite Cache
                            await DatabaseHelper.instance.updateOrder({
                              'id': widget.order['id'],
                              'firebaseId': firebaseId,
                              ...updatedOrder,
                            });

                            if (firebaseId.isNotEmpty) {
                              await OrderHistoryService.instance.logAction(
                                action: "UPDATE",
                                firebaseId: firebaseId,
                                order: {
                                  'firebaseId': firebaseId,
                                  ...updatedOrder,
                                },
                              );
                            }

                            // 5. Return to previous screen
                            if (!context.mounted) return;

                            Navigator.pop(context, true);
                          },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
