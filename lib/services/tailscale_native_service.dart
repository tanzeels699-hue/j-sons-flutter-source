import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef TailscaleProcessRunner =
    Future<ProcessResult> Function(
      String executable,
      List<String> arguments,
      Duration timeout,
    );

enum TailscaleConnectionState { connected, disconnected, unknown }

class TailscaleCliException implements Exception {
  const TailscaleCliException(this.message);

  final String message;

  @override
  String toString() => message;
}

class TailscaleStatus {
  final bool installed;
  final TailscaleConnectionState connectionState;

  const TailscaleStatus({
    required this.installed,
    this.connectionState = TailscaleConnectionState.unknown,
  });

  String get connectionStatus => switch (connectionState) {
    TailscaleConnectionState.connected => 'connected',
    TailscaleConnectionState.disconnected => 'disconnected',
    TailscaleConnectionState.unknown => 'unknown',
  };
}

class TailscaleNativeService {
  TailscaleNativeService({
    MethodChannel? channel,
    TailscaleProcessRunner? processRunner,
  }) : _channel = channel ?? _defaultChannel,
       _processRunner = processRunner ?? _runProcess;

  static const MethodChannel _defaultChannel = MethodChannel(
    'com.jandsons.enterprises/tailscale',
  );
  static const Duration _windowsConnectTimeout = Duration(seconds: 20);
  static const Duration _processShutdownTimeout = Duration(seconds: 2);

  final MethodChannel _channel;
  final TailscaleProcessRunner _processRunner;

  bool get isRecoverySupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<TailscaleStatus> getStatus() async {
    if (!isRecoverySupported) {
      return const TailscaleStatus(installed: false);
    }

    final result = await _channel.invokeMapMethod<String, dynamic>('getStatus');
    if (result == null) {
      throw PlatformException(
        code: 'EMPTY_RESPONSE',
        message: 'Android returned an empty Tailscale status response.',
      );
    }

    final reportedState = result['connectionStatus']?.toString().toLowerCase();
    final state = switch (reportedState) {
      'connected' => TailscaleConnectionState.connected,
      'disconnected' => TailscaleConnectionState.disconnected,
      _ => TailscaleConnectionState.unknown,
    };
    return TailscaleStatus(
      installed: result['installed'] == true,
      connectionState: state,
    );
  }

  Future<bool> openTailscale() async {
    if (!isRecoverySupported) return false;
    return await _channel.invokeMethod<bool>('openTailscale') ?? false;
  }

  Future<bool> requestConnect() async {
    if (!isRecoverySupported) return false;
    return await _channel.invokeMethod<bool>('requestConnect') ?? false;
  }

  Future<String?> requestWindowsConnect() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) {
      throw UnsupportedError(
        'The Tailscale CLI connect action is available only on Windows.',
      );
    }

    final result = await _processRunner('tailscale.exe', [
      'up',
    ], _windowsConnectTimeout);
    final output = [
      result.stdout.toString().trim(),
      result.stderr.toString().trim(),
    ].where((value) => value.isNotEmpty).join('\n');

    if (result.exitCode != 0) {
      throw TailscaleCliException(
        output.isEmpty
            ? 'The Tailscale CLI exited with code ${result.exitCode}.'
            : output,
      );
    }

    return output.isEmpty ? null : output;
  }

  static Future<ProcessResult> _runProcess(
    String executable,
    List<String> arguments,
    Duration timeout,
  ) async {
    final process = await Process.start(
      executable,
      arguments,
      runInShell: false,
    );
    final stdout = process.stdout.transform(utf8.decoder).join();
    final stderr = process.stderr.transform(utf8.decoder).join();

    try {
      final exitCode = await process.exitCode.timeout(timeout);
      final output = await Future.wait<String>([
        stdout,
        stderr,
      ]).timeout(_processShutdownTimeout);
      return ProcessResult(process.pid, exitCode, output[0], output[1]);
    } on TimeoutException {
      process.kill();
      await process.exitCode.timeout(
        _processShutdownTimeout,
        onTimeout: () => -1,
      );
      rethrow;
    }
  }
}
