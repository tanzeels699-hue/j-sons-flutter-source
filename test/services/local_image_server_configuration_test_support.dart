import 'dart:convert';

import 'package:flutter_application_1/services/local_image_server_configuration.dart';

class InMemoryLocalImageServerConfigurationStore
    implements LocalImageServerConfigurationStore {
  InMemoryLocalImageServerConfigurationStore({this.value});

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async {
    this.value = value;
  }
}

LocalImageServerConfiguration createTestImageServerConfiguration({
  String baseUrl = defaultLocalImageServerBaseUrl,
  String apiKey = 'test-api-key',
}) {
  return LocalImageServerConfiguration(
    store: InMemoryLocalImageServerConfigurationStore(
      value: jsonEncode({'baseUrl': baseUrl, 'apiKey': apiKey}),
    ),
  );
}
