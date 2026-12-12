import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'local_image_server_configuration.dart';
import 'tailscale_native_service.dart';

const Duration localImageServerRecoveryTimeout = Duration(seconds: 12);
const Duration localImageServerReadinessInterval = Duration(milliseconds: 750);
const int localImageServerReadinessMaxAttempts = 8;

typedef LocalImageServerHealthTransport =
    Future<LocalImageServerHealthResponse> Function(Uri uri, Duration timeout);
typedef TailscaleServiceFactory = TailscaleNativeService Function();

class LocalImageServerHealthResponse {
  const LocalImageServerHealthResponse({
    required this.statusCode,
    required this.body,
  });

  final int statusCode;
  final String body;
}

enum LocalImageServerRecoveryState {
  notAttempted,
  unsupported,
  tailscaleMissing,
  requestRejected,
  serverUnavailable,
  serverReachable,
  recoveryError,
}

class LocalImageServerHealthResult {
  const LocalImageServerHealthResult._({
    required this.isReachable,
    this.version,
    this.failureReason,
    this.recoveryState = LocalImageServerRecoveryState.notAttempted,
  });

  const LocalImageServerHealthResult.reachable({required String version})
    : this._(isReachable: true, version: version);

  const LocalImageServerHealthResult.unreachable({
    required String failureReason,
    String? version,
    LocalImageServerRecoveryState recoveryState =
        LocalImageServerRecoveryState.notAttempted,
  }) : this._(
         isReachable: false,
         version: version,
         failureReason: failureReason,
         recoveryState: recoveryState,
       );

  final bool isReachable;
  final String? version;
  final String? failureReason;
  final LocalImageServerRecoveryState recoveryState;
}

/// Performs server readiness checks and, after network failures, requests
/// Tailscale recovery on supported Android installations.
class LocalImageServerConnectionRecovery {
  static final Map<String, Future<LocalImageServerHealthResult>>
      _activeRecoveries = {};

  LocalImageServerConnectionRecovery({
    required LocalImageServerConfiguration configuration,
    required LocalImageServerHealthTransport? transport,
    required HttpClient? client,
    required Duration requestTimeout,
    required bool Function() isDisposed,
    TailscaleServiceFactory? tailscaleFactory,
    this.recoveryTimeout = localImageServerRecoveryTimeout,
    this.readinessInterval = localImageServerReadinessInterval,
    this.maxAttempts = localImageServerReadinessMaxAttempts,
  }) : _configuration = configuration,
       _transport = transport,
       _client = client,
       _requestTimeout = requestTimeout,
       _isDisposed = isDisposed,
       _tailscaleFactory = tailscaleFactory ?? TailscaleNativeService.new;

  final LocalImageServerConfiguration _configuration;
  final LocalImageServerHealthTransport? _transport;
  final HttpClient? _client;
  final Duration _requestTimeout;
  final bool Function() _isDisposed;
  final TailscaleServiceFactory _tailscaleFactory;
  final Duration recoveryTimeout;
  final Duration readinessInterval;
  final int maxAttempts;

  Future<LocalImageServerHealthResult> checkReadiness() async {
    if (_isDisposed()) {
      return const LocalImageServerHealthResult.unreachable(
        failureReason: 'The image server health service has been disposed.',
      );
    }

    final settings = await _configuration.load();
    if (_isDisposed()) {
      return const LocalImageServerHealthResult.unreachable(
        failureReason: 'The image server health service has been disposed.',
      );
    }
    final baseUri = Uri.tryParse(settings.baseUrl);
    if (baseUri == null ||
        !baseUri.hasAuthority ||
        baseUri.host.isEmpty ||
        (baseUri.scheme != 'http' && baseUri.scheme != 'https')) {
      return const LocalImageServerHealthResult.unreachable(
        failureReason: 'The image server base URL is invalid.',
      );
    }

    final uri = baseUri.resolve('/health');
    try {
      final response = await (_transport?.call(uri, _requestTimeout) ??
              _sendRequest(uri))
          .timeout(_requestTimeout);
      return _validateResponse(response);
    } on TimeoutException {
      return const LocalImageServerHealthResult.unreachable(
        failureReason: 'The image server health check timed out.',
      );
    } on IOException {
      return const LocalImageServerHealthResult.unreachable(
        failureReason: 'Could not connect to the image server.',
      );
    } on Exception catch (error) {
      return LocalImageServerHealthResult.unreachable(
        failureReason:
            'The image server health request failed (${error.runtimeType}).',
      );
    }
  }

  Future<LocalImageServerHealthResult> recover({
    required LocalImageServerHealthResult initialResult,
  }) async {
    if (_isDisposed()) {
      return _unreachable(
        initialResult,
        'The image server health service has been disposed.',
        LocalImageServerRecoveryState.recoveryError,
      );
    }

    final baseUrl = (await _configuration.load()).baseUrl;
    final activeRecovery = _activeRecoveries[baseUrl];
    if (activeRecovery != null) return activeRecovery;

    final pendingRecovery = _performRecovery(initialResult: initialResult);
    _activeRecoveries[baseUrl] = pendingRecovery;
    try {
      return await pendingRecovery;
    } finally {
      if (identical(_activeRecoveries[baseUrl], pendingRecovery)) {
        _activeRecoveries.remove(baseUrl);
      }
    }
  }

  Future<LocalImageServerHealthResult> _performRecovery({
    required LocalImageServerHealthResult initialResult,
  }) async {
    final tailscale = _tailscaleFactory();
    if (!tailscale.isRecoverySupported) {
      return _unreachable(
        initialResult,
        'Tailscale recovery is unsupported on this platform.',
        LocalImageServerRecoveryState.unsupported,
      );
    }

    try {
      final status = await tailscale.getStatus();
      if (!status.installed) {
        return _unreachable(
          initialResult,
          'Tailscale is not installed; image server recovery was not requested.',
          LocalImageServerRecoveryState.tailscaleMissing,
        );
      }

      // The current native integration cannot confirm VPN connectivity. Only
      // request a connection if the server is still not reachable.
      final accepted = await tailscale.requestConnect();
      if (!accepted) {
        return _unreachable(
          initialResult,
          'Tailscale did not accept the connection request.',
          LocalImageServerRecoveryState.requestRejected,
        );
      }

      final deadline = DateTime.now().add(recoveryTimeout);
      for (var attempt = 0;
          attempt < maxAttempts &&
              DateTime.now().isBefore(deadline) &&
              !_isDisposed();
          attempt++) {
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) break;
        final result = await checkReadiness().timeout(
          remaining,
          onTimeout: () => const LocalImageServerHealthResult.unreachable(
            failureReason: 'The image server recovery check timed out.',
          ),
        );
        if (result.isReachable) {
          return result;
        }
        final remainingDelay = deadline.difference(DateTime.now());
        if (attempt + 1 < maxAttempts &&
            remainingDelay > Duration.zero) {
          await Future<void>.delayed(
            readinessInterval < remainingDelay
                ? readinessInterval
                : remainingDelay,
          );
        }
      }

      return _unreachable(
        initialResult,
        'Tailscale recovery was requested, but the image server did not become '
            'ready within ${recoveryTimeout.inSeconds} seconds.',
        LocalImageServerRecoveryState.serverUnavailable,
      );
    } on Exception catch (error) {
      return _unreachable(
        initialResult,
        'Image server recovery failed (${error.runtimeType}).',
        LocalImageServerRecoveryState.recoveryError,
      );
    }
  }

  LocalImageServerHealthResult _unreachable(
    LocalImageServerHealthResult initial,
    String recoveryMessage,
    LocalImageServerRecoveryState state,
  ) {
    final initialMessage = initial.failureReason;
    return LocalImageServerHealthResult.unreachable(
      failureReason: initialMessage == null
          ? recoveryMessage
          : '$initialMessage $recoveryMessage',
      version: initial.version,
      recoveryState: state,
    );
  }

  Future<LocalImageServerHealthResponse> _sendRequest(Uri uri) async {
    final request = await _client!.getUrl(uri).timeout(_requestTimeout);
    final response = await request.close().timeout(_requestTimeout);
    final body = await utf8.decoder
        .bind(response)
        .join()
        .timeout(_requestTimeout);
    return LocalImageServerHealthResponse(
      statusCode: response.statusCode,
      body: body,
    );
  }

  LocalImageServerHealthResult _validateResponse(
    LocalImageServerHealthResponse response,
  ) {
    if (response.statusCode != HttpStatus.ok) {
      return LocalImageServerHealthResult.unreachable(
        failureReason:
            'The image server health endpoint returned HTTP ${response.statusCode}.',
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      return const LocalImageServerHealthResult.unreachable(
        failureReason: 'The image server returned malformed JSON.',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      return const LocalImageServerHealthResult.unreachable(
        failureReason: 'The image server returned an invalid health response.',
      );
    }

    final versionValue = decoded['version'];
    final version = versionValue is String && versionValue.trim().isNotEmpty
        ? versionValue.trim()
        : null;
    if (decoded['status'] != 'ok') {
      return LocalImageServerHealthResult.unreachable(
        failureReason: 'The image server health status is not "ok".',
        version: version,
      );
    }
    if (decoded['service'] != 'J&Sons local image server') {
      return LocalImageServerHealthResult.unreachable(
        failureReason: 'The response is from an unexpected image server.',
        version: version,
      );
    }
    if (version == null) {
      return const LocalImageServerHealthResult.unreachable(
        failureReason: 'The image server health response has no valid version.',
      );
    }
    return LocalImageServerHealthResult.reachable(version: version);
  }
}

class LocalImageServerHealthService {
  LocalImageServerHealthService({
    LocalImageServerConfiguration? configuration,
    this.timeout = const Duration(seconds: 5),
    LocalImageServerHealthTransport? transport,
    TailscaleServiceFactory? tailscaleFactory,
    this.recoveryTimeout = localImageServerRecoveryTimeout,
    this.readinessInterval = localImageServerReadinessInterval,
    this.maxReadinessAttempts = localImageServerReadinessMaxAttempts,
  }) : _configuration = configuration ?? LocalImageServerConfiguration.instance,
       _transport = transport,
       _tailscaleFactory = tailscaleFactory,
       _client = transport == null ? HttpClient() : null;

  final LocalImageServerConfiguration _configuration;
  final Duration timeout;
  final Duration recoveryTimeout;
  final Duration readinessInterval;
  final int maxReadinessAttempts;
  final LocalImageServerHealthTransport? _transport;
  final TailscaleServiceFactory? _tailscaleFactory;
  final HttpClient? _client;
  bool _isDisposed = false;

  LocalImageServerConnectionRecovery get _recovery =>
      LocalImageServerConnectionRecovery(
        configuration: _configuration,
        transport: _transport,
        client: _client,
        requestTimeout: timeout,
        isDisposed: () => _isDisposed,
        tailscaleFactory: _tailscaleFactory,
        recoveryTimeout: recoveryTimeout,
        readinessInterval: readinessInterval,
        maxAttempts: maxReadinessAttempts,
      );

  Future<LocalImageServerHealthResult> checkHealth() async {
    final recovery = _recovery;
    final initialResult = await recovery.checkReadiness();
    if (initialResult.isReachable || _isDisposed) return initialResult;

    // Only network errors justify a Tailscale recovery attempt. HTTP and
    // health-payload failures indicate a responding server, not a VPN issue.
    final reason = initialResult.failureReason ?? '';
    if (reason != 'Could not connect to the image server.' &&
        reason != 'The image server health check timed out.') {
      return initialResult;
    }
    return recovery.recover(initialResult: initialResult);
  }

  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _client?.close(force: true);
  }
}
