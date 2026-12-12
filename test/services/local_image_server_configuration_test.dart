import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/services/local_image_server_configuration.dart';

import 'local_image_server_configuration_test_support.dart';

void main() {
  group('LocalImageServerConfiguration', () {
    test('uses the loopback default on Windows', () async {
      final configuration = LocalImageServerConfiguration(
        store: InMemoryLocalImageServerConfigurationStore(),
        isWindows: true,
      );

      final settings = await configuration.load();

      expect(settings.baseUrl, windowsLocalImageServerBaseUrl);
      expect(settings.isConfigured, isFalse);
    });

    test('keeps the MagicDNS default on non-Windows platforms', () async {
      final configuration = LocalImageServerConfiguration(
        store: InMemoryLocalImageServerConfigurationStore(),
        isWindows: false,
      );

      final settings = await configuration.load();

      expect(settings.baseUrl, defaultLocalImageServerBaseUrl);
    });

    test('persists URL and API key together and reloads them', () async {
      final store = InMemoryLocalImageServerConfigurationStore();
      final configuration = LocalImageServerConfiguration(store: store);

      await configuration.save(
        baseUrl: 'https://images.example.test:8765',
        apiKey: 'test-api-key',
      );
      final reloaded = LocalImageServerConfiguration(store: store);
      final settings = await reloaded.load();

      expect(settings.baseUrl, 'https://images.example.test:8765');
      expect(settings.apiKey, 'test-api-key');
      expect(jsonDecode(store.value!)['baseUrl'], settings.baseUrl);
    });

    test('migrates the former server IP to loopback on Windows', () async {
      final store = InMemoryLocalImageServerConfigurationStore(
        value: jsonEncode({
          'baseUrl': 'http://100.83.8.32:8765/',
          'apiKey': 'test-api-key',
        }),
      );
      final configuration = LocalImageServerConfiguration(
        store: store,
        isWindows: true,
      );

      final settings = await configuration.load();

      expect(settings.baseUrl, windowsLocalImageServerBaseUrl);
      expect(settings.apiKey, 'test-api-key');
      expect(
        jsonDecode(store.value!)['baseUrl'],
        windowsLocalImageServerBaseUrl,
      );
    });

    test(
      'keeps legacy IP migration to MagicDNS on non-Windows platforms',
      () async {
        final store = InMemoryLocalImageServerConfigurationStore(
          value: jsonEncode({
            'baseUrl': 'http://100.83.8.32:8765/',
            'apiKey': 'test-api-key',
          }),
        );
        final configuration = LocalImageServerConfiguration(
          store: store,
          isWindows: false,
        );

        final settings = await configuration.load();

        expect(settings.baseUrl, defaultLocalImageServerBaseUrl);
        expect(
          jsonDecode(store.value!)['baseUrl'],
          defaultLocalImageServerBaseUrl,
        );
      },
    );

    test('migrates the stale MagicDNS alias to loopback on Windows', () async {
      final store = InMemoryLocalImageServerConfigurationStore(
        value: jsonEncode({
          'baseUrl': '$defaultLocalImageServerBaseUrl/',
          'apiKey': 'test-api-key',
        }),
      );
      final configuration = LocalImageServerConfiguration(
        store: store,
        isWindows: true,
      );

      final settings = await configuration.load();

      expect(settings.baseUrl, windowsLocalImageServerBaseUrl);
      expect(settings.apiKey, 'test-api-key');
      expect(
        jsonDecode(store.value!)['baseUrl'],
        windowsLocalImageServerBaseUrl,
      );
    });

    test('normalizes the stale alias when saved on Windows', () async {
      final store = InMemoryLocalImageServerConfigurationStore();
      final configuration = LocalImageServerConfiguration(
        store: store,
        isWindows: true,
      );

      await configuration.save(
        baseUrl: defaultLocalImageServerBaseUrl,
        apiKey: 'test-api-key',
      );

      expect(
        (await configuration.load()).baseUrl,
        windowsLocalImageServerBaseUrl,
      );
    });

    test(
      'creates the authenticated download URI and headers from settings',
      () async {
        final settings = await createTestImageServerConfiguration(
          baseUrl: 'http://images.example.test:8765',
        ).load();

        expect(
          settings.imageUri(imageId: 'order_123', extension: '.jpg'),
          Uri.parse('http://images.example.test:8765/api/images/order_123.jpg'),
        );
        expect(settings.authenticatedHeaders, {'X-API-Key': 'test-api-key'});
      },
    );

    test('rejects invalid URLs and missing keys without persisting', () async {
      final store = InMemoryLocalImageServerConfigurationStore();
      final configuration = LocalImageServerConfiguration(store: store);

      await expectLater(
        configuration.save(baseUrl: 'file:///tmp/images', apiKey: 'test'),
        throwsFormatException,
      );
      await expectLater(
        configuration.save(
          baseUrl: defaultLocalImageServerBaseUrl,
          apiKey: '  ',
        ),
        throwsFormatException,
      );
      expect(store.value, isNull);
    });

    test(
      'reports malformed stored configuration instead of using defaults',
      () async {
        final configuration = LocalImageServerConfiguration(
          store: InMemoryLocalImageServerConfigurationStore(value: '{'),
        );

        await expectLater(configuration.load(), throwsFormatException);
      },
    );
  });
}
