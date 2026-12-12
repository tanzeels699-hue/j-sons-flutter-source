import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../utils/stable_id.dart';
import 'local_image_server_configuration.dart';
import 'local_image_server_health_service.dart';

const int localImageServerMaxUploadBytes = 25 * 1024 * 1024;
const String _imageIdPattern = r'^[A-Za-z0-9_-]{1,100}$';

enum ImageUploadFailureKind { rejected, retryable, uncertain }

class LocalImageServerUploadException implements Exception {
  const LocalImageServerUploadException(
    this.message, {
    required this.kind,
  });

  final String message;
  final ImageUploadFailureKind kind;

  @override
  String toString() => message;
}

class LocalImageServerUploadResult {
  const LocalImageServerUploadResult({
    required this.imageId,
    required this.imageUri,
    required this.filename,
    required this.bytes,
  });

  final String imageId;
  final Uri imageUri;
  final String filename;
  final int bytes;
}

class LocalImageServerUploadRequest {
  const LocalImageServerUploadRequest({
    required this.method,
    required this.uri,
    required this.headers,
    required this.body,
    required this.contentLength,
    required this.timeout,
  });

  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final Stream<List<int>> body;
  final int contentLength;
  final Duration timeout;
}

class LocalImageServerUploadResponse {
  const LocalImageServerUploadResponse({
    required this.statusCode,
    required this.body,
  });

  final int statusCode;
  final String body;
}

typedef LocalImageServerUploadTransport =
    Future<LocalImageServerUploadResponse> Function(
      LocalImageServerUploadRequest request,
    );
typedef LocalImageServerRecoveryFactory =
    LocalImageServerConnectionRecovery Function({
      required LocalImageServerConfiguration configuration,
      required LocalImageServerHealthTransport? transport,
      required HttpClient? client,
      required Duration requestTimeout,
      required bool Function() isDisposed,
    });

class LocalImageServerUploadService {
  LocalImageServerUploadService({
    LocalImageServerConfiguration? configuration,
    this.timeout = const Duration(minutes: 2),
    LocalImageServerUploadTransport? transport,
    LocalImageServerHealthTransport? healthTransport,
    LocalImageServerRecoveryFactory? recoveryFactory,
  }) : _configuration =
           configuration ?? LocalImageServerConfiguration.instance,
       _transport = transport,
       _healthTransport = healthTransport,
       _recoveryFactory = recoveryFactory,
       _client = transport == null ? HttpClient() : null,
       _healthClient = healthTransport == null ? HttpClient() : null;

  final LocalImageServerConfiguration _configuration;
  final Duration timeout;
  final LocalImageServerUploadTransport? _transport;
  final LocalImageServerHealthTransport? _healthTransport;
  final LocalImageServerRecoveryFactory? _recoveryFactory;
  final HttpClient? _client;
  final HttpClient? _healthClient;
  bool _isDisposed = false;

  Future<LocalImageServerUploadResult> uploadImage(
    File image, {
    String? imageId,
    void Function(double progress)? onProgress,
  }) async {
    if (_isDisposed) {
      throw const LocalImageServerUploadException(
        'The image upload service has been disposed.',
        kind: ImageUploadFailureKind.rejected,
      );
    }

    final settings = await _configuration.load();
    if (!settings.isConfigured) {
      throw const LocalImageServerUploadException(
        'The image server API key is not configured.',
        kind: ImageUploadFailureKind.rejected,
      );
    }
    if (timeout <= Duration.zero) {
      throw const LocalImageServerUploadException(
        'The image upload timeout must be greater than zero.',
        kind: ImageUploadFailureKind.rejected,
      );
    }

    final baseUri = Uri.tryParse(settings.baseUrl);
    if (baseUri == null ||
        !baseUri.hasAuthority ||
        baseUri.host.isEmpty ||
        (baseUri.scheme != 'http' && baseUri.scheme != 'https')) {
      throw const LocalImageServerUploadException(
        'The image server base URL is invalid.',
        kind: ImageUploadFailureKind.rejected,
      );
    }

    if (!await image.exists()) {
      throw const LocalImageServerUploadException(
        'The selected image file does not exist.',
        kind: ImageUploadFailureKind.rejected,
      );
    }

    final extension = _extensionFor(image.path);
    final contentType = _contentTypeFor(extension);
    if (contentType == null) {
      throw const LocalImageServerUploadException(
        'The selected image file extension is not supported.',
        kind: ImageUploadFailureKind.rejected,
      );
    }

    final String resolvedImageId;
    if (imageId == null) {
      resolvedImageId = createStableId();
    } else if (RegExp(_imageIdPattern).hasMatch(imageId)) {
      resolvedImageId = imageId;
    } else {
      throw const LocalImageServerUploadException(
        'The image ID must contain 1 to 100 letters, digits, underscores, '
        'or hyphens.',
        kind: ImageUploadFailureKind.rejected,
      );
    }

    final int fileLength;
    try {
      fileLength = await image.length();
    } on FileSystemException {
      throw const LocalImageServerUploadException(
        'The selected image file could not be read.',
        kind: ImageUploadFailureKind.rejected,
      );
    }
    if (fileLength == 0) {
      throw const LocalImageServerUploadException(
        'The selected image file is empty.',
        kind: ImageUploadFailureKind.rejected,
      );
    }
    if (fileLength > localImageServerMaxUploadBytes) {
      throw const LocalImageServerUploadException(
        'The selected image exceeds the 25 MiB upload limit.',
        kind: ImageUploadFailureKind.rejected,
      );
    }

    final filename = '$resolvedImageId$extension';
    final uri = settings.imageUri(
      imageId: resolvedImageId,
      extension: extension,
    );
    LocalImageServerUploadRequest buildRequest() {
      var uploadedBytes = 0;

      final body = image.openRead().map((chunk) {
        uploadedBytes += chunk.length;
        onProgress?.call(uploadedBytes / fileLength);
        return chunk;
      });

      return LocalImageServerUploadRequest(
        method: 'PUT',
        uri: uri,
        headers: {
          HttpHeaders.contentTypeHeader: contentType,
          HttpHeaders.contentLengthHeader: fileLength.toString(),
          ...settings.authenticatedHeaders,
        },
        body: body,
        contentLength: fileLength,
        timeout: timeout,
      );
    }

    Future<LocalImageServerUploadResponse> sendUploadAttempt() async {
      final request = buildRequest();
      return await (_transport?.call(request) ?? _sendRequest(request))
          .timeout(timeout);
    }

    LocalImageServerUploadResponse response;

    try {
      response = await sendUploadAttempt();
    } on TimeoutException {
      await _recoverUploadConnection();
      response = await _retryAfterRecovery(sendUploadAttempt);
    } on FileSystemException {
      throw const LocalImageServerUploadException(
        'The selected image file could not be read during upload.',
        kind: ImageUploadFailureKind.rejected,
      );
    } on SocketException {
      await _recoverUploadConnection();
      response = await _retryAfterRecovery(sendUploadAttempt);
    } on IOException {
      await _recoverUploadConnection();
      response = await _retryAfterRecovery(sendUploadAttempt);
    } on LocalImageServerUploadException {
      rethrow;
    } on Exception catch (error) {
      throw LocalImageServerUploadException(
        'The image upload failed (${error.runtimeType}); its result may be '
        'uncertain. Retry using the same image ID.',
        kind: ImageUploadFailureKind.uncertain,
      );
    }

    if (response.statusCode != HttpStatus.created) {
      final kind = switch (response.statusCode) {
        HttpStatus.requestTimeout ||
        HttpStatus.tooManyRequests => ImageUploadFailureKind.retryable,
        >= HttpStatus.internalServerError => ImageUploadFailureKind.retryable,
        _ => ImageUploadFailureKind.rejected,
      };
      throw LocalImageServerUploadException(
        'The image server rejected the upload (HTTP ${response.statusCode}).',
        kind: kind,
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw const LocalImageServerUploadException(
        'The server may have saved the image but returned malformed JSON. '
        'Retry using the same image ID.',
        kind: ImageUploadFailureKind.uncertain,
      );
    }

    if (decoded is! Map<String, dynamic> ||
        decoded['status'] != 'saved' ||
        decoded['image_id'] != resolvedImageId ||
        decoded['filename'] != filename ||
        decoded['bytes'] != fileLength) {
      throw const LocalImageServerUploadException(
        'The server may have saved the image but returned an invalid success '
        'response. Retry using the same image ID.',
        kind: ImageUploadFailureKind.uncertain,
      );
    }

    onProgress?.call(1);
    return LocalImageServerUploadResult(
      imageId: resolvedImageId,
      imageUri: uri,
      filename: filename,
      bytes: fileLength,
    );
  }

  Future<void> _recoverUploadConnection() async {
    final recovery = (_recoveryFactory ?? LocalImageServerConnectionRecovery.new)(
      configuration: _configuration,
      transport: _healthTransport,
      client: _healthClient,
      requestTimeout: const Duration(seconds: 3),
      isDisposed: () => _isDisposed,
    );
    final initialHealth = await recovery.checkReadiness();

    // An HTTP response (including an application/server error) establishes
    // that the configured endpoint answered; do not trigger Tailscale for it.
    final reason = initialHealth.failureReason ?? '';
    if (reason != 'Could not connect to the image server.' &&
        reason != 'The image server health check timed out.') {
      throw LocalImageServerUploadException(
        'The upload connection failed and server readiness could not be '
        'confirmed: ${initialHealth.failureReason ?? 'unknown failure'}.',
        kind: ImageUploadFailureKind.uncertain,
      );
    }

    final result = await recovery.recover(initialResult: initialHealth);
    if (!result.isReachable) {
      throw LocalImageServerUploadException(
        '${result.failureReason ?? 'The image server remains unavailable.'} '
        'The upload result may be uncertain; retry using the same image ID.',
        kind: ImageUploadFailureKind.uncertain,
      );
    }
  }

  Future<LocalImageServerUploadResponse> _retryAfterRecovery(
    Future<LocalImageServerUploadResponse> Function() sendUploadAttempt,
  ) async {
    try {
      return await sendUploadAttempt();
    } on Exception catch (error) {
      throw LocalImageServerUploadException(
        'The image server became reachable, but the upload retry failed '
        '(${error.runtimeType}); its result may be uncertain. Retry using the '
        'same image ID.',
        kind: ImageUploadFailureKind.uncertain,
      );
    }
  }
  String _extensionFor(String path) {
    final filename = path.split(RegExp(r'[/\\]')).last;
    final extensionIndex = filename.lastIndexOf('.');
    if (extensionIndex < 0) return '';
    return filename.substring(extensionIndex).toLowerCase();
  }

  String? _contentTypeFor(String extension) {
    return switch (extension) {
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.png' => 'image/png',
      '.webp' => 'image/webp',
      '.gif' => 'image/gif',
      '.heic' => 'image/heic',
      _ => null,
    };
  }

  Future<LocalImageServerUploadResponse> _sendRequest(
    LocalImageServerUploadRequest uploadRequest,
  ) async {
    final request = await _client!
        .openUrl(uploadRequest.method, uploadRequest.uri)
        .timeout(uploadRequest.timeout);
    request.headers.set(
      HttpHeaders.contentTypeHeader,
      uploadRequest.headers[HttpHeaders.contentTypeHeader]!,
    );
    request.headers.set(
      'X-API-Key',
      uploadRequest.headers['X-API-Key']!,
    );
    request.contentLength = uploadRequest.contentLength;
    await request.addStream(uploadRequest.body).timeout(uploadRequest.timeout);
    final response = await request.close().timeout(uploadRequest.timeout);
    final responseBody = await utf8.decoder
        .bind(response)
        .join()
        .timeout(uploadRequest.timeout);
    return LocalImageServerUploadResponse(
      statusCode: response.statusCode,
      body: responseBody,
    );
  }

  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _client?.close(force: true);
    _healthClient?.close(force: true);
  }
}


