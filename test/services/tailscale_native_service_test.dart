import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/services/tailscale_native_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.jandsons.enterprises/tailscale');
  final service = TailscaleNativeService(channel: channel);
  TargetPlatform? previousTargetPlatform;

  setUp(() {
    previousTargetPlatform = debugDefaultTargetPlatformOverride;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'getStatus') {
            return <String, dynamic>{
              'installed': true,
              'connectionStatus': 'unknown',
            };
          }
          return null;
        });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = previousTargetPlatform;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('returns installed status and unknown connection state', () async {
    final status = await service.getStatus();

    expect(status.installed, isTrue);
    expect(status.connectionStatus, 'unknown');
  });

  test('returns not installed when Android reports false', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          return <String, dynamic>{
            'installed': false,
            'connectionStatus': 'unknown',
          };
        });

    final status = await service.getStatus();

    expect(status.installed, isFalse);
    expect(status.connectionStatus, 'unknown');
  });

  test('maps only explicit native connection states', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          return <String, dynamic>{
            'installed': true,
            'connectionStatus': 'connected',
          };
        });

    final status = await service.getStatus();

    expect(status.connectionState, TailscaleConnectionState.connected);
  });

  test('defaults missing connection status to unknown', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          return <String, dynamic>{'installed': true};
        });

    final status = await service.getStatus();

    expect(status.installed, isTrue);
    expect(status.connectionStatus, 'unknown');
  });

  test('runs Windows connect only through the explicit CLI action', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    String? executable;
    List<String>? arguments;
    Duration? timeout;
    final windowsService = TailscaleNativeService(
      channel: channel,
      processRunner: (command, commandArguments, commandTimeout) async {
        executable = command;
        arguments = commandArguments;
        timeout = commandTimeout;
        return ProcessResult(1, 0, 'Tailscale connection requested.', '');
      },
    );

    expect(windowsService.isRecoverySupported, isFalse);
    final output = await windowsService.requestWindowsConnect();

    expect(executable, 'tailscale.exe');
    expect(arguments, ['up']);
    expect(timeout, const Duration(seconds: 20));
    expect(output, 'Tailscale connection requested.');
  });

  test('does not run the Windows CLI on other platforms', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    var processCalls = 0;
    final windowsService = TailscaleNativeService(
      channel: channel,
      processRunner: (_, _, _) async {
        processCalls++;
        return ProcessResult(1, 0, '', '');
      },
    );

    await expectLater(
      windowsService.requestWindowsConnect(),
      throwsUnsupportedError,
    );
    expect(processCalls, 0);
  });

  test('surfaces a non-zero Windows CLI result', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final windowsService = TailscaleNativeService(
      channel: channel,
      processRunner: (_, _, _) async =>
          ProcessResult(1, 1, '', 'Needs user sign-in.'),
    );

    await expectLater(
      windowsService.requestWindowsConnect(),
      throwsA(
        isA<TailscaleCliException>().having(
          (error) => error.message,
          'message',
          contains('Needs user sign-in'),
        ),
      ),
    );
  });
}
