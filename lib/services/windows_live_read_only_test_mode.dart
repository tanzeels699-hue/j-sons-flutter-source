import 'package:flutter/foundation.dart';

const bool windowsLiveReadOnlyTestRequested = bool.fromEnvironment(
  'WINDOWS_LIVE_READ_ONLY_TEST',
);

bool get isWindowsLiveReadOnlyTestMode =>
    windowsLiveReadOnlyTestRequested &&
    !kIsWeb &&
    defaultTargetPlatform == TargetPlatform.windows;

void validateWindowsLiveReadOnlyTestModePlatform() {
  if (windowsLiveReadOnlyTestRequested &&
      (kIsWeb || defaultTargetPlatform != TargetPlatform.windows)) {
    throw UnsupportedError(
      'The live read-only test mode can only run on Windows.',
    );
  }
}
