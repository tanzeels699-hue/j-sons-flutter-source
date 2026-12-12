import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/services/local_image_server_health_service.dart';
import 'package:flutter_application_1/services/local_image_server_upload_service.dart';
import 'package:flutter_application_1/services/tailscale_native_service.dart';

import 'local_image_server_configuration_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const tailscaleChannel = MethodChannel('com.jandsons.enterprises/tailscale');

  group('LocalImageServerUploadService', () {
    late Directory temporaryDirectory;
    late File imageFile;

    setUp(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(tailscaleChannel, (call) async {
            if (call.method == 'getStatus') {
              return <String, dynamic>{
                'installed': true,
                'connectionStatus': 'unknown',
              };
            }
            if (call.method == 'requestConnect') return true;
            return null;
          });
      temporaryDirectory = await Directory.systemTemp.createTemp(
        'local_image_upload_test_',
      );
      imageFile = File('${temporaryDirectory.path}\\test-image.jpg');
      await imageFile.writeAsBytes([1, 2, 3, 4], flush: true);
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(tailscaleChannel, null);
      await temporaryDirectory.delete(recursive: true);
    });

    test('uploads raw image bytes to expected endpoint with required data', () async {
      LocalImageServerUploadRequest? capturedRequest;
      final service = LocalImageServerUploadService(
        configuration: createTestImageServerConfiguration(
          baseUrl: 'http://images.example.test:8765',
        ),
        transport: (request) async {
          capturedRequest = request;
          final bytes = await request.body.fold<List<int>>(
            [],
            (allBytes, chunk) => allBytes..addAll(chunk),
          );
          expect(bytes, [1, 2, 3, 4]);
          return const LocalImageServerUploadResponse(
            statusCode: 201,
            body: '{"status":"saved","image_id":"order_123",'
                '"filename":"order_123.jpg","bytes":4}',
          );
        },
      );

      final result = await service.uploadImage(imageFile, imageId: 'order_123');

      expect(capturedRequest?.method, 'PUT');
      expect(capturedRequest?.uri,
          Uri.parse('http://images.example.test:8765/api/images/order_123.jpg'));
      expect(capturedRequest?.headers['X-API-Key'], 'test-api-key');
      expect(capturedRequest?.headers[HttpHeaders.contentTypeHeader], 'image/jpeg');
      expect(capturedRequest?.headers[HttpHeaders.contentLengthHeader], '4');
      expect(capturedRequest?.contentLength, 4);
      expect(result.imageId, 'order_123');
      expect(result.imageUri,
          Uri.parse('http://images.example.test:8765/api/images/order_123.jpg'));
      expect(result.filename, 'order_123.jpg');
      expect(result.bytes, 4);
      service.dispose();
    });

    test('generates a server-safe image ID when none is supplied', () async {
      String? returnedImageId;
      final service = LocalImageServerUploadService(
        configuration: createTestImageServerConfiguration(),
        transport: (request) async {
          final filename = request.uri.pathSegments.last;
          returnedImageId = filename.substring(0, filename.lastIndexOf('.'));
          return LocalImageServerUploadResponse(
            statusCode: 201,
            body: '{"status":"saved","image_id":"$returnedImageId",'
                '"filename":"$filename","bytes":4}',
          );
        },
      );
      final result = await service.uploadImage(imageFile);
      expect(result.imageId, matches(RegExp(r'^[A-Za-z0-9_-]{1,100}$')));
      expect(returnedImageId, result.imageId);
      service.dispose();
    });

    test('supports each image extension accepted by the server', () async {
      const supportedTypes = {
        '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.png': 'image/png',
        '.webp': 'image/webp', '.gif': 'image/gif', '.heic': 'image/heic',
      };
      for (final entry in supportedTypes.entries) {
        final file = File('${temporaryDirectory.path}\\supported${entry.key}');
        await file.writeAsBytes([1, 2, 3, 4]);
        String? contentType;
        final service = LocalImageServerUploadService(
          configuration: createTestImageServerConfiguration(),
          transport: (request) async {
            contentType = request.headers[HttpHeaders.contentTypeHeader];
            final filename = request.uri.pathSegments.last;
            final id = filename.substring(0, filename.lastIndexOf('.'));
            return LocalImageServerUploadResponse(
              statusCode: 201,
              body: '{"status":"saved","image_id":"$id",'
                  '"filename":"$filename","bytes":4}',
            );
          },
        );
        await service.uploadImage(file, imageId: 'image_1');
        expect(contentType, entry.value, reason: entry.key);
        service.dispose();
      }
    });

    test('rejects unsupported extension before request', () async {
      var requestCount = 0;
      final file = File('${temporaryDirectory.path}\\test.bmp');
      await file.writeAsBytes([1]);
      final service = LocalImageServerUploadService(
        configuration: createTestImageServerConfiguration(),
        transport: (_) async {
          requestCount++;
          throw StateError('Transport should not be called.');
        },
      );
      await expectLater(
        service.uploadImage(file),
        throwsA(isA<LocalImageServerUploadException>().having(
          (error) => error.kind, 'kind', ImageUploadFailureKind.rejected,
        )),
      );
      expect(requestCount, 0);
      service.dispose();
    });

    test('rejects missing file before request', () async {
      var requestCount = 0;
      final service = LocalImageServerUploadService(
        configuration: createTestImageServerConfiguration(),
        transport: (_) async {
          requestCount++;
          throw StateError('Transport should not be called.');
        },
      );
      await expectLater(
        service.uploadImage(File('${temporaryDirectory.path}\\missing.jpg')),
        throwsA(isA<LocalImageServerUploadException>().having(
          (error) => error.kind, 'kind', ImageUploadFailureKind.rejected,
        )),
      );
      expect(requestCount, 0);
      service.dispose();
    });

    test('rejects files larger than the existing 25 MiB limit', () async {
      var requestCount = 0;
      final file = File('${temporaryDirectory.path}\\oversized.png');
      final handle = await file.open(mode: FileMode.write);
      await handle.setPosition(localImageServerMaxUploadBytes);
      await handle.writeByte(0);
      await handle.close();
      final service = LocalImageServerUploadService(
        configuration: createTestImageServerConfiguration(),
        transport: (_) async {
          requestCount++;
          throw StateError('Transport should not be called.');
        },
      );
      await expectLater(
        service.uploadImage(file),
        throwsA(isA<LocalImageServerUploadException>().having(
          (error) => error.kind, 'kind', ImageUploadFailureKind.rejected,
        )),
      );
      expect(requestCount, 0);
      service.dispose();
    });

    test('HTTP application errors do not trigger Tailscale recovery', () async {
      var uploadRequests = 0;
      var healthRequests = 0;
      var connectRequests = 0;
      final service = LocalImageServerUploadService(
        configuration: createTestImageServerConfiguration(),
        transport: (_) async {
          uploadRequests++;
          return const LocalImageServerUploadResponse(statusCode: 500, body: '{}');
        },
        healthTransport: (_, _) async {
          healthRequests++;
          return const LocalImageServerHealthResponse(statusCode: 200, body:
              '{"status":"ok","service":"J&Sons local image server","version":"v1"}');
        },
        recoveryFactory: _recoveryFactory(
          connectRequest: () async {
            connectRequests++;
            return true;
          },
        ),
      );
      await expectLater(
        service.uploadImage(imageFile, imageId: 'same_id'),
        throwsA(isA<LocalImageServerUploadException>().having(
          (error) => error.kind, 'kind', ImageUploadFailureKind.retryable,
        )),
      );
      expect(uploadRequests, 1);
      expect(healthRequests, 0);
      expect(connectRequests, 0);
      service.dispose();
    });

    test('local file read failures do not trigger connection recovery', () async {
      var healthRequests = 0;
      var connectRequests = 0;
      final service = LocalImageServerUploadService(
        configuration: createTestImageServerConfiguration(),
        transport: (_) async {
          throw const FileSystemException('file became unreadable');
        },
        healthTransport: (_, _) async {
          healthRequests++;
          throw const SocketException('health check should not run');
        },
        recoveryFactory: _recoveryFactory(
          connectRequest: () async {
            connectRequests++;
            return true;
          },
        ),
      );

      await expectLater(
        service.uploadImage(imageFile, imageId: 'same_id'),
        throwsA(isA<LocalImageServerUploadException>().having(
          (error) => error.kind, 'kind', ImageUploadFailureKind.rejected,
        )),
      );

      expect(healthRequests, 0);
      expect(connectRequests, 0);
      service.dispose();
    });

    test('recovers connection, verifies server, then retries same image ID once', () async {
      var uploadAttempts = 0;
      var healthAttempts = 0;
      var connectRequests = 0;
      final uploadIds = <String>[];
      final service = LocalImageServerUploadService(
        configuration: createTestImageServerConfiguration(),
        transport: (request) async {
          uploadAttempts++;
          final filename = request.uri.pathSegments.last;
          final id = filename.substring(0, filename.lastIndexOf('.'));
          uploadIds.add(id);
          if (uploadAttempts == 1) throw const SocketException('offline');
          return LocalImageServerUploadResponse(
            statusCode: 201,
            body: '{"status":"saved","image_id":"$id",'
                '"filename":"$filename","bytes":4}',
          );
        },
        healthTransport: (_, _) async {
          healthAttempts++;
          if (healthAttempts == 1) throw const SocketException('offline');
          return const LocalImageServerHealthResponse(statusCode: 200, body:
              '{"status":"ok","service":"J&Sons local image server","version":"v1"}');
        },
        recoveryFactory: _recoveryFactory(
          connectRequest: () async {
            connectRequests++;
            return true;
          },
        ),
      );
      final result = await service.uploadImage(imageFile, imageId: 'same_id');
      expect(result.imageId, 'same_id');
      expect(uploadAttempts, 2);
      expect(uploadIds, ['same_id', 'same_id']);
      expect(connectRequests, 1);
      service.dispose();
    });

    test('does not retry upload if recovery server readiness fails', () async {
      var uploadAttempts = 0;
      var healthAttempts = 0;
      final service = LocalImageServerUploadService(
        configuration: createTestImageServerConfiguration(),
        transport: (_) async {
          uploadAttempts++;
          throw const SocketException('offline');
        },
        healthTransport: (_, _) async {
          healthAttempts++;
          throw const SocketException('offline');
        },
        recoveryFactory: _recoveryFactory(connectRequest: () async => true),
      );
      await expectLater(
        service.uploadImage(imageFile, imageId: 'same_id'),
        throwsA(isA<LocalImageServerUploadException>().having(
          (error) => error.kind, 'kind', ImageUploadFailureKind.uncertain,
        )),
      );
      expect(uploadAttempts, 1);
      expect(healthAttempts, greaterThan(1));
      service.dispose();
    });

    test('preserves uncertain timeout outcome and does not auto-retry', () async {
      var uploadAttempts = 0;
      final service = LocalImageServerUploadService(
        configuration: createTestImageServerConfiguration(),
        timeout: const Duration(milliseconds: 10),
        transport: (_) {
          uploadAttempts++;
          return Completer<LocalImageServerUploadResponse>().future;
        },
        recoveryFactory: _recoveryFactory(connectRequest: () async => true),
      );
      await expectLater(
        service.uploadImage(imageFile, imageId: 'same_id'),
        throwsA(isA<LocalImageServerUploadException>().having(
          (error) => error.kind, 'kind', ImageUploadFailureKind.uncertain,
        )),
      );
      expect(uploadAttempts, 1);
      service.dispose();
    });

    test('classifies unauthorized response as rejected without exposing API key', () async {
      final service = LocalImageServerUploadService(
        configuration: createTestImageServerConfiguration(),
        transport: (_) async => const LocalImageServerUploadResponse(
          statusCode: 401, body: '{"error":"unauthorized"}',
        ),
      );
      await expectLater(
        service.uploadImage(imageFile, imageId: 'image_1'),
        throwsA(isA<LocalImageServerUploadException>()
            .having((error) => error.kind, 'kind', ImageUploadFailureKind.rejected)
            .having((error) => error.message, 'message', isNot(contains('test-api-key')))),
      );
      service.dispose();
    });

    test('classifies server errors as retryable', () async {
      final service = LocalImageServerUploadService(
        configuration: createTestImageServerConfiguration(),
        transport: (_) async => const LocalImageServerUploadResponse(
          statusCode: 500, body: '{"error":"upload_failed"}',
        ),
      );
      await expectLater(
        service.uploadImage(imageFile, imageId: 'image_1'),
        throwsA(isA<LocalImageServerUploadException>().having(
          (error) => error.kind, 'kind', ImageUploadFailureKind.retryable,
        )),
      );
      service.dispose();
    });

    test('classifies malformed success response as uncertain', () async {
      final service = LocalImageServerUploadService(
        configuration: createTestImageServerConfiguration(),
        transport: (_) async => const LocalImageServerUploadResponse(
          statusCode: 201, body: 'not json',
        ),
      );
      await expectLater(
        service.uploadImage(imageFile, imageId: 'image_1'),
        throwsA(isA<LocalImageServerUploadException>().having(
          (error) => error.kind, 'kind', ImageUploadFailureKind.uncertain,
        )),
      );
      service.dispose();
    });

    test('dispose is safe and rejects later uploads', () async {
      final service = LocalImageServerUploadService(
        configuration: createTestImageServerConfiguration(),
      );
      service.dispose();
      service.dispose();
      await expectLater(
        service.uploadImage(imageFile, imageId: 'image_1'),
        throwsA(isA<LocalImageServerUploadException>().having(
          (error) => error.kind, 'kind', ImageUploadFailureKind.rejected,
        )),
      );
    });
  });
}

LocalImageServerRecoveryFactory _recoveryFactory({
  required Future<bool> Function() connectRequest,
}) {
  return ({
    required configuration,
    required transport,
    required client,
    required requestTimeout,
    required isDisposed,
  }) => LocalImageServerConnectionRecovery(
    configuration: configuration,
    transport: transport,
    client: client,
    requestTimeout: requestTimeout,
    isDisposed: isDisposed,
    tailscaleFactory: () {
      const channel = MethodChannel('com.jandsons.enterprises/tailscale');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'getStatus') {
              return <String, dynamic>{'installed': true, 'connectionStatus': 'unknown'};
            }
            if (call.method == 'requestConnect') return connectRequest();
            return null;
          });
      return TailscaleNativeService(channel: channel);
    },
    recoveryTimeout: const Duration(milliseconds: 50),
    readinessInterval: Duration.zero,
    maxAttempts: 2,
  );
}
