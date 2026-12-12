import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/services/firebase_options.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  debugDefaultTargetPlatformOverride = TargetPlatform.android;

  final options = DefaultFirebaseOptions.currentPlatform;
  FirebaseApp? app;
  String? initializationFailure;

  setUpAll(() async {
    try {
      app = await Firebase.initializeApp(options: options);
    } on FirebaseException catch (error) {
      initializationFailure =
          'FirebaseException(code=${error.code}, plugin=${error.plugin})';
    } catch (error) {
      initializationFailure = error.runtimeType.toString();
    }
  });

  tearDownAll(() {
    debugDefaultTargetPlatformOverride = null;
  });

  test('read-only Firestore connectivity diagnostic', () async {
    expect(options.projectId, 'customer-management-syst-52e47');
    expect(options.appId, '1:791729437912:android:32de3b797945213b816bad');

    debugPrint('Firebase project: ${options.projectId}');
    debugPrint('Firebase app ID: ${options.appId}');
    debugPrint('Firestore database: (default)');
    debugPrint('Authentication: no Firebase Auth session initialized');

    if (app == null) {
      debugPrint('Firebase initialization: FAILED ($initializationFailure)');
      for (final collection in ['vendors', 'orders', 'order_history']) {
        debugPrint(
          '$collection: NOT ATTEMPTED (Firebase initialization failed)',
        );
      }
      return;
    }

    debugPrint('Firebase initialization: SUCCEEDED');
    for (final collection in ['vendors', 'orders', 'order_history']) {
      try {
        final snapshot = await FirebaseFirestore.instance
            .collection(collection)
            .get(const GetOptions(source: Source.server));
        final result = snapshot.docs.isEmpty
            ? 'READ_OK_ZERO_DOCUMENTS'
            : 'READ_OK_WITH_DOCUMENTS';
        debugPrint('$collection: $result count=${snapshot.size}');
      } on FirebaseException catch (error) {
        final result = switch (error.code) {
          'permission-denied' => 'PERMISSION_DENIED',
          'unauthenticated' => 'UNAUTHENTICATED',
          'unavailable' || 'deadline-exceeded' => 'NETWORK_UNAVAILABLE',
          _ => 'FIRESTORE_ERROR',
        };
        debugPrint(
          '$collection: $result code=${error.code} plugin=${error.plugin}',
        );
      } catch (error) {
        debugPrint('$collection: OTHER_ERROR type=${error.runtimeType}');
      }
    }
  });
}
