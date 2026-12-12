import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/services/local_image_server_configuration.dart';
import 'package:flutter_application_1/services/local_image_server_health_service.dart';
import 'package:flutter_application_1/services/tailscale_native_service.dart';

import 'local_image_server_configuration_test_support.dart';

void main() {
  const channel = MethodChannel('com.jandsons.enterprises/tailscale');
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LocalImageServerHealthService', () {
    test('accepts a valid health response without recovery', () async {
      Uri? requestedUri;
      Duration? requestedTimeout;
      var tailscaleCalls = 0;
      final service = LocalImageServerHealthService(
        configuration: createTestImageServerConfiguration(),
        transport: (uri, timeout) async {
          requestedUri = uri;
          requestedTimeout = timeout;
          return const LocalImageServerHealthResponse(
            statusCode: 200,
            body:
                '{"status":"ok","service":"J&Sons local image server",'
                '"version":"JSonsLocalServer/0.1",'
                '"utc":"2026-10-30T03:26:54.135579+00:00"}',
          );
        },
        tailscaleFactory: () {
          tailscaleCalls++;
          return TailscaleNativeService(channel: channel);
        },
      );

      final result = await service.checkHealth();

      expect(result.isReachable, isTrue);
      expect(result.version, 'JSonsLocalServer/0.1');
      expect(result.failureReason, isNull);
      final expectedBaseUrl = Platform.isWindows
          ? windowsLocalImageServerBaseUrl
          : defaultLocalImageServerBaseUrl;
      expect(requestedUri, Uri.parse('$expectedBaseUrl/health'));
      expect(requestedTimeout, const Duration(seconds: 5));
      expect(tailscaleCalls, 0);
      service.dispose();
    });

    test('returns a meaningful failure when Tailscale is absent', () async {
      var requestCount = 0;
      final service = LocalImageServerHealthService(
        configuration: createTestImageServerConfiguration(),
        transport: (_, _) async {
          requestCount++;
          throw const SocketException('unreachable');
        },
        tailscaleFactory: () => _tailscale(installed: false),
      );

      final result = await service.checkHealth();

      expect(result.isReachable, isFalse);
      expect(
        result.recoveryState,
        LocalImageServerRecoveryState.tailscaleMissing,
      );
      expect(result.failureReason, contains('Tailscale is not installed'));
      expect(requestCount, 1);
      service.dispose();
    });

    test(
      'requests recovery and succeeds when readiness check succeeds',
      () async {
        var healthChecks = 0;
        var connectRequests = 0;
        final service = LocalImageServerHealthService(
          configuration: createTestImageServerConfiguration(),
          transport: (_, _) async {
            healthChecks++;
            if (healthChecks == 1) throw const SocketException('offline');
            return const LocalImageServerHealthResponse(
              statusCode: 200,
              body:
                  '{"status":"ok","service":"J&Sons local image server",'
                  '"version":"v1"}',
            );
          },
          tailscaleFactory: () => _tailscale(
            installed: true,
            onConnect: () async {
              connectRequests++;
              return true;
            },
          ),
          recoveryTimeout: const Duration(seconds: 1),
          readinessInterval: Duration.zero,
        );

        final result = await service.checkHealth();

        expect(result.isReachable, isTrue);
        expect(healthChecks, 2);
        expect(connectRequests, 1);
        service.dispose();
      },
    );

    test(
      'deduplicates concurrent recovery requests for the same server',
      () async {
        var connectRequests = 0;
        final configuration = createTestImageServerConfiguration();
        LocalImageServerHealthService createService() {
          return LocalImageServerHealthService(
            configuration: configuration,
            transport: (_, _) async {
              throw const SocketException('offline');
            },
            tailscaleFactory: () => _tailscale(
              installed: true,
              onConnect: () async {
                connectRequests++;
                return true;
              },
            ),
            recoveryTimeout: const Duration(milliseconds: 100),
            readinessInterval: Duration.zero,
            maxReadinessAttempts: 1,
          );
        }

        final first = createService();
        final second = createService();
        final results = await Future.wait([
          first.checkHealth(),
          second.checkHealth(),
        ]);

        expect(results.every((result) => !result.isReachable), isTrue);
        expect(connectRequests, 1);
        first.dispose();
        second.dispose();
      },
    );

    test(
      'does not let a readiness request exceed the recovery deadline',
      () async {
        var healthChecks = 0;
        var connectRequests = 0;
        final stalledReadiness = Completer<LocalImageServerHealthResponse>();
        final service = LocalImageServerHealthService(
          configuration: createTestImageServerConfiguration(),
          timeout: const Duration(seconds: 1),
          transport: (_, _) {
            healthChecks++;
            if (healthChecks == 1) {
              throw const SocketException('offline');
            }
            return stalledReadiness.future;
          },
          tailscaleFactory: () => _tailscale(
            installed: true,
            onConnect: () async {
              connectRequests++;
              return true;
            },
          ),
          recoveryTimeout: const Duration(milliseconds: 40),
          readinessInterval: Duration.zero,
          maxReadinessAttempts: 5,
        );

        final stopwatch = Stopwatch()..start();
        final result = await service.checkHealth();
        stopwatch.stop();
        stalledReadiness.complete(
          const LocalImageServerHealthResponse(
            statusCode: 200,
            body:
                '{"status":"ok","service":"J&Sons local image server",'
                '"version":"v1"}',
          ),
        );

        expect(result.isReachable, isFalse);
        expect(
          result.recoveryState,
          LocalImageServerRecoveryState.serverUnavailable,
        );
        expect(healthChecks, 2);
        expect(connectRequests, 1);
        expect(stopwatch.elapsed, lessThan(const Duration(milliseconds: 500)));
        service.dispose();
      },
    );

    test('bounds recovery if server remains unavailable', () async {
      var connectRequests = 0;
      var healthChecks = 0;
      final service = LocalImageServerHealthService(
        configuration: createTestImageServerConfiguration(),
        transport: (_, _) async {
          healthChecks++;
          throw const SocketException('offline');
        },
        tailscaleFactory: () => _tailscale(
          installed: true,
          onConnect: () async {
            connectRequests++;
            return true;
          },
        ),
        recoveryTimeout: const Duration(milliseconds: 80),
        readinessInterval: const Duration(milliseconds: 10),
        maxReadinessAttempts: 3,
      );

      final stopwatch = Stopwatch()..start();
      final result = await service.checkHealth();
      stopwatch.stop();

      expect(result.isReachable, isFalse);
      expect(
        result.recoveryState,
        LocalImageServerRecoveryState.serverUnavailable,
      );
      expect(result.failureReason, contains('did not become ready'));
      expect(connectRequests, 1);
      expect(healthChecks, inInclusiveRange(2, 4));
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 1)));
      service.dispose();
    });

    test(
      'does not request Tailscale for invalid health payload or HTTP errors',
      () async {
        var connectRequests = 0;
        final service = LocalImageServerHealthService(
          configuration: createTestImageServerConfiguration(),
          transport: (_, _) async => const LocalImageServerHealthResponse(
            statusCode: 500,
            body: '{"error":"server_error"}',
          ),
          tailscaleFactory: () => _tailscale(
            installed: true,
            onConnect: () async {
              connectRequests++;
              return true;
            },
          ),
        );

        final result = await service.checkHealth();

        expect(result.isReachable, isFalse);
        expect(result.failureReason, contains('HTTP 500'));
        expect(connectRequests, 0);
        service.dispose();
      },
    );

    test('reports malformed JSON and wrong service without recovery', () async {
      var tailscaleCalls = 0;
      final responses = <LocalImageServerHealthResponse>[
        const LocalImageServerHealthResponse(statusCode: 200, body: '{invalid'),
        const LocalImageServerHealthResponse(
          statusCode: 200,
          body: '{"status":"ok","service":"another server","version":"v1"}',
        ),
      ];
      for (final response in responses) {
        final service = LocalImageServerHealthService(
          configuration: createTestImageServerConfiguration(),
          transport: (_, _) async => response,
          tailscaleFactory: () {
            tailscaleCalls++;
            return _tailscale(installed: true);
          },
        );
        final result = await service.checkHealth();
        expect(result.isReachable, isFalse);
        service.dispose();
      }
      expect(tailscaleCalls, 0);
    });

    test(
      'reports timeout and gracefully handles Tailscale channel errors',
      () async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              throw PlatformException(
                code: 'TEST_CHANNEL_FAILURE',
                message: 'Tailscale is unavailable to the test process.',
              );
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null),
        );
        final service = LocalImageServerHealthService(
          configuration: createTestImageServerConfiguration(),
          timeout: const Duration(milliseconds: 10),
          transport: (_, _) =>
              Completer<LocalImageServerHealthResponse>().future,
          tailscaleFactory: () => TailscaleNativeService(channel: channel),
        );

        final result = await service.checkHealth();

        expect(result.isReachable, isFalse);
        expect(
          result.recoveryState,
          LocalImageServerRecoveryState.recoveryError,
        );
        service.dispose();
      },
    );

    test('uses the configured base URL and timeout', () async {
      Uri? requestedUri;
      Duration? requestedTimeout;
      final service = LocalImageServerHealthService(
        configuration: createTestImageServerConfiguration(
          baseUrl: 'http://images.example.test:8765',
        ),
        timeout: const Duration(seconds: 2),
        transport: (uri, timeout) async {
          requestedUri = uri;
          requestedTimeout = timeout;
          return const LocalImageServerHealthResponse(
            statusCode: 200,
            body:
                '{"status":"ok","service":"J&Sons local image server",'
                '"version":"v1"}',
          );
        },
      );

      await service.checkHealth();

      expect(requestedUri, Uri.parse('http://images.example.test:8765/health'));
      expect(requestedTimeout, const Duration(seconds: 2));
      service.dispose();
    });

    test('dispose is safe and prevents later requests', () async {
      var requestCount = 0;
      final service = LocalImageServerHealthService(
        configuration: createTestImageServerConfiguration(),
        transport: (_, _) async {
          requestCount++;
          return const LocalImageServerHealthResponse(
            statusCode: 200,
            body:
                '{"status":"ok","service":"J&Sons local image server",'
                '"version":"v1"}',
          );
        },
      );

      service.dispose();
      service.dispose();
      final result = await service.checkHealth();

      expect(requestCount, 0);
      expect(result.isReachable, isFalse);
      expect(result.failureReason, contains('disposed'));
    });
  });
}

TailscaleNativeService _tailscale({
  required bool installed,
  Future<bool> Function()? onConnect,
}) {
  const channel = MethodChannel('com.jandsons.enterprises/tailscale');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'getStatus':
            return <String, dynamic>{
              'installed': installed,
              'connectionStatus': 'unknown',
            };
          case 'requestConnect':
            return await onConnect?.call() ?? true;
          default:
            return null;
        }
      });
  return TailscaleNativeService(channel: channel);
}
