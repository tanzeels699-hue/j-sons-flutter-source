import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

import 'package:flutter_application_1/database/database_helper.dart';
import 'package:flutter_application_1/services/windows_live_read_only_test_mode.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory appSupportDirectory;
  TargetPlatform? previousTargetPlatform;
  Database? database;
  var supportDirectoryRequestCount = 0;

  setUp(() async {
    previousTargetPlatform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    supportDirectoryRequestCount = 0;
    appSupportDirectory = await Directory.systemTemp.createTemp(
      'windows-database-',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
          if (call.method == 'getApplicationSupportDirectory') {
            supportDirectoryRequestCount++;
            return appSupportDirectory.path;
          }
          throw MissingPluginException('Unexpected method: ${call.method}');
        });
  });

  tearDown(() async {
    if (database?.isOpen ?? false) {
      await database!.close();
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    debugDefaultTargetPlatformOverride = previousTargetPlatform;
    await appSupportDirectory.delete(recursive: true);
  });

  test(
    'uses FFI in a stable app-support path and creates the existing schema',
    () async {
      final openedDatabases = await Future.wait([
        DatabaseHelper.instance.database,
        DatabaseHelper.instance.database,
      ]);
      database = openedDatabases.first;

      expect(identical(openedDatabases.first, openedDatabases.last), isTrue);
      expect(supportDirectoryRequestCount, 1);
      final expectedDatabaseDirectory = isWindowsLiveReadOnlyTestMode
          ? path.join(
              appSupportDirectory.path,
              'windows_read_only_test',
              'databases',
            )
          : path.join(appSupportDirectory.path, 'databases');
      expect(database!.path, path.join(expectedDatabaseDirectory, 'orders.db'));
      expect(await database!.getVersion(), 11);

      final tables = (await database!.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      )).map((row) => row['name']);
      expect(
        tables,
        containsAll([
          'orders',
          'vendors',
          'order_number_history',
          'image_upload_queue',
        ]),
      );
    },
  );
}
