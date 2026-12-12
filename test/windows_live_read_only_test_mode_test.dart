import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/services/windows_live_read_only_test_mode.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  TargetPlatform? previousTargetPlatform;

  setUp(() {
    previousTargetPlatform = debugDefaultTargetPlatformOverride;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = previousTargetPlatform;
  });

  test('read-only test mode is opt-in and Windows-only', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(isWindowsLiveReadOnlyTestMode, windowsLiveReadOnlyTestRequested);

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(isWindowsLiveReadOnlyTestMode, isFalse);
  });

  test('requested mode rejects non-Windows platforms', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    if (windowsLiveReadOnlyTestRequested) {
      expect(
        validateWindowsLiveReadOnlyTestModePlatform,
        throwsUnsupportedError,
      );
    } else {
      expect(validateWindowsLiveReadOnlyTestModePlatform, returnsNormally);
    }
  });
}
