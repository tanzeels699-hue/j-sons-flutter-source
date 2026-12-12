import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:flutter_application_1/database/database_helper.dart';

void main() {
  late Directory testDirectory;
  late Database database;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    testDirectory = await Directory.systemTemp.createTemp('database-v11-');
    database = await databaseFactoryFfi.openDatabase(
      path.join(testDirectory.path, 'orders.db'),
    );
    await DatabaseHelper.createForTesting(database);
  });

  tearDown(() async {
    await database.close();
    await testDirectory.delete(recursive: true);
  });

  test(
    'version 11 removes legacy image metadata and preserves order and queue data',
    () async {
      await database.execute(
        'ALTER TABLE orders ADD COLUMN cloudinarySecureUrl TEXT',
      );
      await database.execute(
        'ALTER TABLE orders ADD COLUMN cloudinaryPublicId TEXT',
      );
      await database.execute(
        'ALTER TABLE orders ADD COLUMN cloudinaryUploadedAt INTEGER',
      );
      await database.execute(
        'ALTER TABLE image_upload_queue ADD COLUMN cloudinaryPublicId TEXT',
      );
      await database.execute(
        'ALTER TABLE image_upload_queue ADD COLUMN cloudinarySecureUrl TEXT',
      );
      await database.execute(
        'ALTER TABLE image_upload_queue ADD COLUMN cloudinaryUploadedAt INTEGER',
      );

      await database.insert('vendors', {'vendorName': 'Vendor 1'});
      await database.insert('order_number_history', {
        'orderNumber': 'V1-000001',
        'vendorName': 'Vendor 1',
      });
      await database.insert('orders', {
        'id': 42,
        'firebaseId': 'firebase-order-42',
        'vendorName': 'Vendor 1',
        'orderNumber': 'V1-000001',
        'productName': 'Product 1',
        'quantity': 2.5,
        'price': 120.0,
        'paidAmount': 50.0,
        'totalAmount': 300.0,
        'pendingAmount': 250.0,
        'deliveryDate': '2026-11-20',
        'trialDate': '2026-11-18',
        'orderDate': '1794000000000',
        'imagePath': 'C:\\app\\product_images\\image-42.jpg',
        'localImageServerId': 'image-42',
        'localImageServerExtension': '.jpg',
        'syncStatus': 'synced',
        'historySyncStatus': 'synced',
        'syncAttemptCount': 3,
        'syncNextAttemptAt': 1794000000001,
        'syncError': null,
        'delivered': 0,
        'deliveredAt': null,
        'deliveryLatitude': 12.5,
        'deliveryLongitude': 77.5,
        'cloudinarySecureUrl': 'legacy-url',
        'cloudinaryPublicId': 'legacy-id',
        'cloudinaryUploadedAt': 1794000000002,
      });
      await database.insert('image_upload_queue', {
        'queueItemId': 'image-42',
        'orderId': 'firebase-order-42',
        'localImagePath': 'C:\\app\\product_images\\image-42.jpg',
        'uploadStatus': 'retryable',
        'uploadProvider': 'local_server',
        'metadataSyncStatus': 'pending',
        'attemptCount': 4,
        'metadataAttemptCount': 2,
        'lastAttemptAt': 1794000000003,
        'nextAttemptAt': 1794000000004,
        'metadataNextAttemptAt': 1794000000005,
        'lastError': 'server temporarily unavailable',
        'createdAt': 1794000000006,
        'updatedAt': 1794000000007,
        'cloudinaryPublicId': 'legacy-queue-id',
        'cloudinarySecureUrl': 'legacy-queue-url',
        'cloudinaryUploadedAt': 1794000000008,
      });

      final beforeOrders = await database.rawQuery(
        'SELECT COUNT(*) AS rowCount FROM orders',
      );
      final beforeQueue = await database.rawQuery(
        'SELECT COUNT(*) AS rowCount FROM image_upload_queue',
      );

      await DatabaseHelper.createForTesting(
        database,
        oldVersion: 10,
        newVersion: 11,
      );

      final order = (await database.query('orders')).single;
      final queueItem = (await database.query('image_upload_queue')).single;
      final afterOrders = await database.rawQuery(
        'SELECT COUNT(*) AS rowCount FROM orders',
      );
      final afterQueue = await database.rawQuery(
        'SELECT COUNT(*) AS rowCount FROM image_upload_queue',
      );
      final orderColumns = (await database.rawQuery(
        'PRAGMA table_info(orders)',
      )).map((column) => column['name']).toSet();
      final queueColumns = (await database.rawQuery(
        'PRAGMA table_info(image_upload_queue)',
      )).map((column) => column['name']).toSet();

      expect(afterOrders.single['rowCount'], beforeOrders.single['rowCount']);
      expect(afterQueue.single['rowCount'], beforeQueue.single['rowCount']);
      expect(order['id'], 42);
      expect(order['firebaseId'], 'firebase-order-42');
      expect(order['vendorName'], 'Vendor 1');
      expect(order['orderNumber'], 'V1-000001');
      expect(order['productName'], 'Product 1');
      expect(order['quantity'], 2.5);
      expect(order['price'], 120.0);
      expect(order['paidAmount'], 50.0);
      expect(order['totalAmount'], 300.0);
      expect(order['pendingAmount'], 250.0);
      expect(order['deliveryDate'], '2026-11-20');
      expect(order['trialDate'], '2026-11-18');
      expect(order['imagePath'], 'C:\\app\\product_images\\image-42.jpg');
      expect(order['localImageServerId'], 'image-42');
      expect(order['localImageServerExtension'], '.jpg');
      expect(order['syncAttemptCount'], 3);
      expect(order['deliveryLatitude'], 12.5);
      expect(order['deliveryLongitude'], 77.5);

      expect(queueItem['queueItemId'], 'image-42');
      expect(queueItem['orderId'], 'firebase-order-42');
      expect(queueItem['localImagePath'], order['imagePath']);
      expect(queueItem['uploadStatus'], 'retryable');
      expect(queueItem['uploadProvider'], 'local_server');
      expect(queueItem['attemptCount'], 4);
      expect(queueItem['metadataAttemptCount'], 2);
      expect(queueItem['lastAttemptAt'], 1794000000003);
      expect(queueItem['nextAttemptAt'], 1794000000004);
      expect(queueItem['metadataNextAttemptAt'], 1794000000005);
      expect(queueItem['lastError'], 'server temporarily unavailable');

      expect(
        await database.query('vendors'),
        contains(containsPair('vendorName', 'Vendor 1')),
      );
      expect(
        await database.query('order_number_history'),
        contains(containsPair('orderNumber', 'V1-000001')),
      );
      expect(
        orderColumns.intersection({
          'cloudinarySecureUrl',
          'cloudinaryPublicId',
          'cloudinaryUploadedAt',
        }),
        isEmpty,
      );
      expect(
        queueColumns.intersection({
          'cloudinarySecureUrl',
          'cloudinaryPublicId',
          'cloudinaryUploadedAt',
        }),
        isEmpty,
      );
    },
  );
}
