import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    show databaseFactoryFfi, sqfliteFfiInit;

import '../services/windows_live_read_only_test_mode.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  Database? _database;
  Future<Database>? _databaseOpening;

  DatabaseHelper._init() {
    if (defaultTargetPlatform == TargetPlatform.windows) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
  }

  DatabaseHelper._withDatabase(this._database);

  static Future<DatabaseHelper> createForTesting(
    Database database, {
    int? oldVersion,
    int newVersion = 11,
  }) async {
    final helper = DatabaseHelper._withDatabase(database);
    if (oldVersion == null) {
      await helper._createDB(database, newVersion);
    } else {
      await database.transaction(
        (transaction) => helper._onUpgrade(transaction, oldVersion, newVersion),
      );
    }
    return helper;
  }

  Future<Database> get database async {
    if (_database != null) return _database!;

    final opening = _databaseOpening ??= _initDB('orders.db');
    try {
      final database = await opening;
      _database = database;
      return database;
    } finally {
      if (identical(_databaseOpening, opening)) {
        _databaseOpening = null;
      }
    }
  }

  Future<Database> _initDB(String filePath) async {
    final String databasePath;
    if (defaultTargetPlatform == TargetPlatform.windows) {
      final supportDirectory = await getApplicationSupportDirectory();
      final databaseDirectory = Directory(
        isWindowsLiveReadOnlyTestMode
            ? join(supportDirectory.path, 'windows_read_only_test', 'databases')
            : join(supportDirectory.path, 'databases'),
      );
      await databaseDirectory.create(recursive: true);
      databasePath = join(databaseDirectory.path, filePath);
    } else {
      databasePath = join(await getDatabasesPath(), filePath);
    }

    return await openDatabase(
      databasePath,
      version: 11,
      onCreate: _createDB,
      onUpgrade: _onUpgrade,
    );
  }

  // ---------------- CREATE DATABASE ----------------
  Future<void> _createDB(Database db, int version) async {
    await _createOrdersTable(db, 'orders');

    await db.execute('''
      CREATE TABLE vendors(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        vendorName TEXT UNIQUE
      )
    ''');

    await _createOrderNumberHistory(db);
    await _createImageUploadQueue(db);
  }

  Future<void> _createOrdersTable(DatabaseExecutor db, String tableName) async {
    await db.execute('''
      CREATE TABLE $tableName(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        vendorName TEXT,
        orderNumber TEXT,
        productName TEXT,
        quantity REAL,
        price REAL,
        paidAmount REAL,
        totalAmount REAL,
        pendingAmount REAL,
        deliveryDate TEXT,
        trialDate TEXT,
        orderDate TEXT,
        imagePath TEXT,
        localImageServerId TEXT,
        localImageServerExtension TEXT,
        syncStatus TEXT NOT NULL DEFAULT 'synced',
        historySyncStatus TEXT NOT NULL DEFAULT 'synced',
        syncAttemptCount INTEGER NOT NULL DEFAULT 0,
        syncNextAttemptAt INTEGER,
        syncError TEXT,
        firebaseId TEXT,
        delivered INTEGER DEFAULT 0,
        deliveredAt INTEGER,
        deliveryLatitude REAL,
        deliveryLongitude REAL
      )
    ''');
  }

  // ---------------- UPGRADE SAFELY ----------------
  Future<void> _onUpgrade(
    DatabaseExecutor db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS vendors(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          vendorName TEXT UNIQUE
        )
      ''');
    }

    if (oldVersion < 3) {
      // safe check pattern (avoid duplicate column crash)
      try {
        await db.execute('ALTER TABLE orders ADD COLUMN vendorName TEXT');
      } catch (_) {}

      try {
        await db.execute('ALTER TABLE orders ADD COLUMN orderNumber TEXT');
      } catch (_) {}
    }

    if (oldVersion < 4) {
      try {
        await db.execute('ALTER TABLE orders ADD COLUMN orderDate TEXT');
      } catch (_) {}
    }

    if (oldVersion < 5) {
      try {
        await db.execute('ALTER TABLE orders ADD COLUMN firebaseId TEXT');
      } catch (_) {}
    }

    if (oldVersion < 6) {
      try {
        await db.execute(
          'ALTER TABLE orders ADD COLUMN delivered INTEGER DEFAULT 0',
        );
      } catch (_) {}

      try {
        await db.execute('ALTER TABLE orders ADD COLUMN deliveredAt INTEGER');
      } catch (_) {}

      try {
        await db.execute('ALTER TABLE orders ADD COLUMN deliveryLatitude REAL');
      } catch (_) {}

      try {
        await db.execute(
          'ALTER TABLE orders ADD COLUMN deliveryLongitude REAL',
        );
      } catch (_) {}
    }

    if (oldVersion < 7) {
      await _createOrderNumberHistory(db);
      await db.execute('''
        INSERT OR IGNORE INTO order_number_history(orderNumber, vendorName)
        SELECT orderNumber, vendorName FROM orders
        WHERE orderNumber IS NOT NULL AND TRIM(orderNumber) != ''
      ''');
    }

    if (oldVersion < 9) {
      await db.execute(
        "ALTER TABLE orders ADD COLUMN syncStatus TEXT NOT NULL DEFAULT 'synced'",
      );
      await db.execute(
        "ALTER TABLE orders ADD COLUMN historySyncStatus TEXT NOT NULL DEFAULT 'synced'",
      );
      await db.execute(
        'ALTER TABLE orders ADD COLUMN syncAttemptCount INTEGER NOT NULL DEFAULT 0',
      );
      await db.execute(
        'ALTER TABLE orders ADD COLUMN syncNextAttemptAt INTEGER',
      );
      await db.execute('ALTER TABLE orders ADD COLUMN syncError TEXT');
      await _createImageUploadQueue(db);
    }

    if (oldVersion < 10) {
      await db.execute('ALTER TABLE orders ADD COLUMN localImageServerId TEXT');

      await db.execute(
        'ALTER TABLE orders ADD COLUMN localImageServerExtension TEXT',
      );

      if (oldVersion >= 9 &&
          await _hasColumn(db, 'image_upload_queue', 'uploadProvider') ==
              false) {
        await db.execute(
          "ALTER TABLE image_upload_queue ADD COLUMN uploadProvider TEXT NOT NULL DEFAULT 'local_server'",
        );
      }
    }

    if (oldVersion < 11 && newVersion >= 11) {
      await _removeLegacyImageMetadata(db);
    }
  }

  Future<bool> _hasColumn(
    DatabaseExecutor db,
    String tableName,
    String columnName,
  ) async {
    final columns = await db.rawQuery('PRAGMA table_info($tableName)');
    return columns.any((column) => column['name'] == columnName);
  }

  static const List<String> _orderColumnsWithoutLegacyMetadata = [
    'id',
    'vendorName',
    'orderNumber',
    'productName',
    'quantity',
    'price',
    'paidAmount',
    'totalAmount',
    'pendingAmount',
    'deliveryDate',
    'trialDate',
    'orderDate',
    'imagePath',
    'localImageServerId',
    'localImageServerExtension',
    'syncStatus',
    'historySyncStatus',
    'syncAttemptCount',
    'syncNextAttemptAt',
    'syncError',
    'firebaseId',
    'delivered',
    'deliveredAt',
    'deliveryLatitude',
    'deliveryLongitude',
  ];

  static const List<String> _imageQueueColumnsWithoutLegacyMetadata = [
    'queueItemId',
    'orderId',
    'localImagePath',
    'uploadStatus',
    'uploadProvider',
    'metadataSyncStatus',
    'attemptCount',
    'metadataAttemptCount',
    'lastAttemptAt',
    'nextAttemptAt',
    'metadataNextAttemptAt',
    'lastError',
    'createdAt',
    'updatedAt',
  ];

  static const Set<String> _legacyOrderMetadataColumns = {
    'cloudinarySecureUrl',
    'cloudinaryPublicId',
    'cloudinaryUploadedAt',
  };

  static const Set<String> _legacyQueueMetadataColumns = {
    'cloudinaryPublicId',
    'cloudinarySecureUrl',
    'cloudinaryUploadedAt',
  };

  Future<void> _removeLegacyImageMetadata(DatabaseExecutor db) async {
    await _rebuildTableWithoutLegacyMetadata(
      db,
      tableName: 'orders',
      temporaryTableName: 'orders_v11_rebuild',
      retainedColumns: _orderColumnsWithoutLegacyMetadata,
      legacyColumns: _legacyOrderMetadataColumns,
      createTable: (tableName) => _createOrdersTable(db, tableName),
    );
    await _rebuildTableWithoutLegacyMetadata(
      db,
      tableName: 'image_upload_queue',
      temporaryTableName: 'image_upload_queue_v11_rebuild',
      retainedColumns: _imageQueueColumnsWithoutLegacyMetadata,
      legacyColumns: _legacyQueueMetadataColumns,
      createTable: (tableName) => _createImageUploadQueue(db, tableName),
    );
  }

  Future<void> _rebuildTableWithoutLegacyMetadata(
    DatabaseExecutor db, {
    required String tableName,
    required String temporaryTableName,
    required List<String> retainedColumns,
    required Set<String> legacyColumns,
    required Future<void> Function(String tableName) createTable,
  }) async {
    final tableRows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN (?, ?)",
      [tableName, temporaryTableName],
    );
    if (!tableRows.any((row) => row['name'] == tableName)) {
      throw StateError('Required database table is missing during migration.');
    }
    if (tableRows.any((row) => row['name'] == temporaryTableName)) {
      throw StateError('A migration staging table already exists.');
    }

    final tableInfo = await db.rawQuery('PRAGMA table_info($tableName)');
    final existingColumns = tableInfo
        .map((column) => column['name'] as String)
        .toSet();
    final expectedColumns = {...retainedColumns, ...legacyColumns};
    if (!existingColumns.containsAll(retainedColumns) ||
        existingColumns.difference(expectedColumns).isNotEmpty) {
      throw StateError(
        'Database table layout is unexpected; migration stopped without '
        'rebuilding it.',
      );
    }
    if (existingColumns.intersection(legacyColumns).isEmpty) return;

    final beforeCount = await _tableRowCount(db, tableName);
    final columns = retainedColumns.join(', ');
    await createTable(temporaryTableName);
    await db.execute(
      'INSERT INTO $temporaryTableName ($columns) '
      'SELECT $columns FROM $tableName',
    );
    final afterCount = await _tableRowCount(db, temporaryTableName);
    if (beforeCount != afterCount ||
        await _tableDifferenceCount(
              db,
              tableName,
              temporaryTableName,
              columns,
            ) !=
            0 ||
        await _tableDifferenceCount(
              db,
              temporaryTableName,
              tableName,
              columns,
            ) !=
            0) {
      throw StateError(
        'Database rows failed migration verification; transaction aborted.',
      );
    }

    await db.execute('DROP TABLE $tableName');
    await db.execute('ALTER TABLE $temporaryTableName RENAME TO $tableName');
  }

  Future<int> _tableRowCount(DatabaseExecutor db, String tableName) async {
    final result = await db.rawQuery(
      'SELECT COUNT(*) AS rowCount FROM $tableName',
    );
    return result.single['rowCount'] as int;
  }

  Future<int> _tableDifferenceCount(
    DatabaseExecutor db,
    String sourceTable,
    String targetTable,
    String columns,
  ) async {
    final result = await db.rawQuery(
      'SELECT COUNT(*) AS differenceCount FROM '
      '(SELECT $columns FROM $sourceTable '
      'EXCEPT SELECT $columns FROM $targetTable)',
    );
    return result.single['differenceCount'] as int;
  }

  Future<void> _createImageUploadQueue(
    DatabaseExecutor db, [
    String tableName = 'image_upload_queue',
  ]) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableName(
        queueItemId TEXT PRIMARY KEY,
        orderId TEXT NOT NULL UNIQUE,
        localImagePath TEXT NOT NULL,
        uploadStatus TEXT NOT NULL,
        uploadProvider TEXT NOT NULL DEFAULT 'local_server',
        metadataSyncStatus TEXT NOT NULL DEFAULT 'pending',
        attemptCount INTEGER NOT NULL DEFAULT 0,
        metadataAttemptCount INTEGER NOT NULL DEFAULT 0,
        lastAttemptAt INTEGER,
        nextAttemptAt INTEGER,
        metadataNextAttemptAt INTEGER,
        lastError TEXT,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL
      )
    ''');
  }

  Future<void> _createOrderNumberHistory(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS order_number_history(
        orderNumber TEXT PRIMARY KEY COLLATE NOCASE,
        vendorName TEXT
      )
    ''');
  }

  String _vendorPrefix(String vendorName) {
    final characters = vendorName.toUpperCase().replaceAll(
      RegExp(r'[^A-Z0-9]'),
      '',
    );
    return characters.isEmpty
        ? 'VEN'
        : characters.substring(
            0,
            characters.length < 3 ? characters.length : 3,
          );
  }

  String _vendorCode(String vendorName) {
    var hash = 0x811c9dc5;
    for (final byte in vendorName.trim().toLowerCase().codeUnits) {
      hash = ((hash ^ byte) * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0').substring(0, 6).toUpperCase();
  }

  Future<String> generateInternalOrderNumber(String vendorName) async {
    final normalizedVendor = vendorName.trim();
    if (normalizedVendor.isEmpty) {
      throw ArgumentError.value(vendorName, 'vendorName', 'must not be empty');
    }

    final db = await database;
    return db.transaction((txn) async {
      final basePrefix = _vendorPrefix(normalizedVendor);
      final vendorRows = await txn.rawQuery('''
        SELECT vendorName FROM vendors
        UNION
        SELECT vendorName FROM orders
        WHERE vendorName IS NOT NULL AND TRIM(vendorName) != ''
      ''');
      final matchingVendors = vendorRows
          .map((row) => row['vendorName']?.toString().trim() ?? '')
          .where((name) => name.isNotEmpty && name != normalizedVendor)
          .where((name) => _vendorPrefix(name) == basePrefix)
          .toSet();
      final prefix = matchingVendors.isEmpty
          ? basePrefix
          : '$basePrefix-${_vendorCode(normalizedVendor)}';

      final usedRows = await txn.query(
        'order_number_history',
        columns: ['orderNumber'],
      );
      final usedNumbers = usedRows
          .map(
            (row) => row['orderNumber']?.toString().trim().toUpperCase() ?? '',
          )
          .where((number) => number.isNotEmpty)
          .toSet();
      final savedRows = await txn.query('orders', columns: ['orderNumber']);
      usedNumbers.addAll(
        savedRows
            .map(
              (row) =>
                  row['orderNumber']?.toString().trim().toUpperCase() ?? '',
            )
            .where((number) => number.isNotEmpty),
      );

      var highestSerial = 0;
      for (final number in usedNumbers) {
        final match = RegExp(
          '^${RegExp.escape(prefix)}-(\\d+)\$',
        ).firstMatch(number);
        final serial = int.tryParse(match?.group(1) ?? '');
        if (serial != null && serial > highestSerial) {
          highestSerial = serial;
        }
      }

      var serial = highestSerial + 1;
      while (true) {
        final paddedSerial = serial.toString().padLeft(3, '0');
        final candidate = '$prefix-$paddedSerial';
        if (!usedNumbers.contains(candidate.toUpperCase())) {
          await txn.insert('order_number_history', {
            'orderNumber': candidate,
            'vendorName': normalizedVendor,
          });
          return candidate;
        }
        serial++;
      }
    });
  }

  // ---------------- ORDERS ----------------
  Future<int> insertOrder(Map<String, dynamic> order) async {
    final db = await instance.database;
    return db.transaction((txn) async {
      final id = await txn.insert('orders', order);
      await _recordOrderNumber(txn, order['orderNumber'], order['vendorName']);
      return id;
    });
  }

  Future<void> insertLocalOrder(
    Map<String, dynamic> order, {
    String? queueItemId,
    String? localImagePath,
  }) async {
    debugPrint('[DB][INSERT] Starting local order insertion');
    debugPrint('[DB][INSERT] firebaseId: ${order['firebaseId']}');
    debugPrint('[DB][INSERT] queueItemId: $queueItemId');
    debugPrint('[DB][INSERT] image path supplied: ${localImagePath != null}');
    debugPrint('[DB][INSERT] image file path: $localImagePath');

    final db = await database;

    try {
      await db.transaction((txn) async {
        final orderRowId = await txn.insert('orders', {
          ...order,
          'syncStatus': 'pending',
          'historySyncStatus': 'pending',
          'syncAttemptCount': 0,
        });

        debugPrint('[DB][INSERT] Order inserted. SQLite row ID: $orderRowId');

        await _recordOrderNumber(
          txn,
          order['orderNumber'],
          order['vendorName'],
        );

        if (queueItemId != null && localImagePath != null) {
          final now = DateTime.now().millisecondsSinceEpoch;

          final queueRowId = await txn.insert('image_upload_queue', {
            'queueItemId': queueItemId,
            'orderId': order['firebaseId'],
            'localImagePath': localImagePath,
            'uploadStatus': 'pending',
            'uploadProvider': 'local_server',
            'metadataSyncStatus': 'pending',
            'metadataAttemptCount': 0,
            'attemptCount': 0,
            'createdAt': now,
            'updatedAt': now,
          });

          debugPrint(
            '[DB][INSERT] Image queue row inserted. SQLite row ID: $queueRowId',
          );
          debugPrint('[DB][INSERT] Queue status: pending');
        } else {
          debugPrint(
            '[DB][INSERT] No image queue row created. '
            'queueItemId or localImagePath is null.',
          );
        }
      });

      debugPrint('[DB][INSERT] Transaction committed successfully');
    } catch (error, stackTrace) {
      debugPrint('[DB][INSERT][ERROR] $error');
      debugPrintStack(stackTrace: stackTrace);
      rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> getOrdersNeedingCloudSync({
    required int now,
  }) async {
    final db = await database;
    return db.query(
      'orders',
      where: '''
        (syncStatus != ? OR historySyncStatus != ?)
        AND (syncNextAttemptAt IS NULL OR syncNextAttemptAt <= ?)
      ''',
      whereArgs: ['synced', 'synced', now],
      orderBy: 'orderDate ASC',
    );
  }

  Future<void> markOrderCloudSynced(String firebaseId) async {
    final db = await database;
    await db.update(
      'orders',
      {
        'syncStatus': 'synced',
        'syncAttemptCount': 0,
        'syncNextAttemptAt': null,
        'syncError': null,
      },
      where: 'firebaseId = ?',
      whereArgs: [firebaseId],
    );
  }

  Future<void> markOrderCloudSyncFailed(
    String firebaseId, {
    required int nextAttemptAt,
    required String error,
  }) async {
    final db = await database;
    await db.rawUpdate(
      '''
        UPDATE orders
        SET syncStatus = 'pending',
            syncAttemptCount = syncAttemptCount + 1,
            syncNextAttemptAt = ?,
            syncError = ?
        WHERE firebaseId = ?
      ''',
      [nextAttemptAt, error, firebaseId],
    );
  }

  Future<void> markOrderHistorySynced(String firebaseId) async {
    final db = await database;
    await db.update(
      'orders',
      {'historySyncStatus': 'synced'},
      where: 'firebaseId = ?',
      whereArgs: [firebaseId],
    );
  }

  Future<Map<String, dynamic>?> claimNextImageUpload(int now) async {
    final db = await database;

    debugPrint('[DB][CLAIM] Checking for an eligible image upload');

    return db.transaction((txn) async {
      final rows = await txn.query(
        'image_upload_queue',
        where: '''
        uploadStatus IN (?, ?, ?)
        AND (nextAttemptAt IS NULL OR nextAttemptAt <= ?)
      ''',
        whereArgs: ['pending', 'retryable', 'reconciliation', now],
        orderBy: 'createdAt ASC',
        limit: 1,
      );

      if (rows.isEmpty) {
        debugPrint('[DB][CLAIM] No eligible image upload found');

        final counts = await txn.rawQuery('''
        SELECT uploadStatus, COUNT(*) AS total
        FROM image_upload_queue
        GROUP BY uploadStatus
      ''');

        debugPrint('[DB][CLAIM] Current queue status counts: $counts');
        return null;
      }

      final row = rows.first;
      final queueItemId = row['queueItemId'] as String;
      final previousAttempts = (row['attemptCount'] as num?)?.toInt() ?? 0;

      debugPrint('[DB][CLAIM] Candidate found: $queueItemId');
      debugPrint('[DB][CLAIM] Previous status: ${row['uploadStatus']}');
      debugPrint('[DB][CLAIM] Previous attempts: $previousAttempts');
      debugPrint('[DB][CLAIM] Local path: ${row['localImagePath']}');

      final changed = await txn.update(
        'image_upload_queue',
        {
          'uploadStatus': 'uploading',
          'uploadProvider': 'local_server',
          'attemptCount': previousAttempts + 1,
          'lastAttemptAt': now,
          'updatedAt': now,
          'lastError': null,
        },
        where: 'queueItemId = ? AND uploadStatus IN (?, ?, ?)',
        whereArgs: [queueItemId, 'pending', 'retryable', 'reconciliation'],
      );

      if (changed != 1) {
        debugPrint(
          '[DB][CLAIM] Claim failed or row changed concurrently. '
          'Updated rows: $changed',
        );
        return null;
      }

      debugPrint('[DB][CLAIM] Successfully claimed: $queueItemId');

      return {
        ...row,
        'uploadStatus': 'uploading',
        'uploadProvider': 'local_server',
        'attemptCount': previousAttempts + 1,
        'lastAttemptAt': now,
        'updatedAt': now,
      };
    });
  }

  Future<void> markImageUploadFailed(
    String queueItemId, {
    String status = 'failed',
    required String error,
    required int nextAttemptAt,
  }) async {
    final db = await database;

    debugPrint('[DB][UPLOAD_FAILED] Queue ID: $queueItemId');
    debugPrint('[DB][UPLOAD_FAILED] New status: $status');
    debugPrint('[DB][UPLOAD_FAILED] Error: $error');
    debugPrint('[DB][UPLOAD_FAILED] Next retry: $nextAttemptAt');

    final changed = await db.update(
      'image_upload_queue',
      {
        'uploadStatus': status,
        'uploadProvider': 'local_server',
        'nextAttemptAt': nextAttemptAt,
        'lastError': error,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'queueItemId = ?',
      whereArgs: [queueItemId],
    );

    debugPrint('[DB][UPLOAD_FAILED] Updated rows: $changed');
  }

  Future<List<Map<String, dynamic>>> getUploadedImagesNeedingMetadataSync({
    required int now,
  }) async {
    final db = await database;

    final rows = await db.query(
      'image_upload_queue',
      where: '''
      uploadStatus = ?
      AND metadataSyncStatus != ?
      AND (metadataNextAttemptAt IS NULL OR metadataNextAttemptAt <= ?)
    ''',
      whereArgs: ['uploaded', 'synced', now],
      orderBy: 'createdAt ASC',
    );

    debugPrint('[DB][METADATA] Images awaiting metadata sync: ${rows.length}');

    for (final row in rows) {
      debugPrint(
        '[DB][METADATA] queueItemId=${row['queueItemId']} '
        'orderId=${row['orderId']} '
        'metadataStatus=${row['metadataSyncStatus']}',
      );
    }

    return rows;
  }

  Future<void> markImageMetadataSynced(String queueItemId) async {
    final db = await database;
    await db.update(
      'image_upload_queue',
      {
        'metadataSyncStatus': 'synced',
        'metadataNextAttemptAt': null,
        'lastError': null,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'queueItemId = ?',
      whereArgs: [queueItemId],
    );
  }

  Future<void> markImageMetadataSyncFailed(
    String queueItemId, {
    required String error,
    required int nextAttemptAt,
  }) async {
    final db = await database;
    await db.update(
      'image_upload_queue',
      {
        'metadataSyncStatus': 'pending',
        'metadataNextAttemptAt': nextAttemptAt,
        'metadataAttemptCount':
            (await _getMetadataAttemptCount(queueItemId)) + 1,
        'lastError': error,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'queueItemId = ?',
      whereArgs: [queueItemId],
    );
  }

  Future<int> _getMetadataAttemptCount(String queueItemId) async {
    final db = await database;
    final rows = await db.query(
      'image_upload_queue',
      columns: ['metadataAttemptCount'],
      where: 'queueItemId = ?',
      whereArgs: [queueItemId],
      limit: 1,
    );
    return rows.isEmpty ? 0 : rows.first['metadataAttemptCount'] as int;
  }

  Future<Map<String, dynamic>?> getImageUploadForOrder(String orderId) async {
    final db = await database;

    final rows = await db.query(
      'image_upload_queue',
      where: 'orderId = ?',
      whereArgs: [orderId],
      limit: 1,
    );

    if (rows.isEmpty) {
      debugPrint('[DB][QUEUE_LOOKUP] No image queue row for order: $orderId');
      return null;
    }

    debugPrint('[DB][QUEUE_LOOKUP] Found image queue row for order: $orderId');
    debugPrint('[DB][QUEUE_LOOKUP] Row: ${rows.first}');

    return rows.first;
  }

  Future<List<Map<String, dynamic>>> getImageUploadQueue() async {
    final db = await database;

    final rows = await db.query(
      'image_upload_queue',
      orderBy: 'createdAt DESC',
    );

    debugPrint('[DB][QUEUE] Total image queue rows: ${rows.length}');

    for (final row in rows) {
      debugPrint(
        '[DB][QUEUE] ID=${row['queueItemId']} '
        'order=${row['orderId']} '
        'status=${row['uploadStatus']} '
        'provider=${row['uploadProvider']} '
        'attempts=${row['attemptCount']} '
        'nextAttempt=${row['nextAttemptAt']} '
        'metadata=${row['metadataSyncStatus']} '
        'path=${row['localImagePath']}',
      );
    }

    return rows;
  }

  Future<bool> retryImageUpload(String orderId) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;

    debugPrint('[DB][RETRY] Requested retry for order: $orderId');

    final changed = await db.update(
      'image_upload_queue',
      {
        'uploadStatus': 'pending',
        'uploadProvider': 'local_server',
        'nextAttemptAt': now,
        'lastError': null,
        'updatedAt': now,
      },
      where: 'orderId = ? AND uploadStatus IN (?, ?, ?)',
      whereArgs: [orderId, 'failed', 'retryable', 'reconciliation'],
    );

    debugPrint('[DB][RETRY] Updated rows: $changed');

    return changed == 1;
  }

  Future<void> markInterruptedImageUploadsRetryable({
    required int staleBefore,
  }) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;

    debugPrint('[DB][INTERRUPTED] Checking stale uploads');
    debugPrint('[DB][INTERRUPTED] Stale threshold: $staleBefore');

    final changed = await db.update(
      'image_upload_queue',
      {
        'uploadStatus': 'retryable',
        'uploadProvider': 'local_server',
        'nextAttemptAt': now,
        'lastError': 'Image upload was interrupted; retrying with the same ID.',
        'updatedAt': now,
      },
      where: 'uploadStatus = ? AND lastAttemptAt <= ?',
      whereArgs: ['uploading', staleBefore],
    );

    debugPrint('[DB][INTERRUPTED] Rows reset to retryable: $changed');
  }

  Future<void> saveLocalImageServerUploadResult({
    required String queueItemId,
    required String orderId,
    required String imageId,
    required String extension,
  }) async {
    debugPrint('[DB][UPLOAD_SUCCESS] Saving upload result');
    debugPrint('[DB][UPLOAD_SUCCESS] Queue ID: $queueItemId');
    debugPrint('[DB][UPLOAD_SUCCESS] Order ID: $orderId');
    debugPrint('[DB][UPLOAD_SUCCESS] Image ID: $imageId');
    debugPrint('[DB][UPLOAD_SUCCESS] Extension: $extension');

    if (queueItemId != imageId) {
      throw ArgumentError.value(
        imageId,
        'imageId',
        'Must match the persisted queue item ID.',
      );
    }

    final db = await database;

    try {
      await db.transaction((txn) async {
        final now = DateTime.now().millisecondsSinceEpoch;

        final orderUpdated = await txn.update(
          'orders',
          {
            'localImageServerId': imageId,
            'localImageServerExtension': extension,
          },
          where: 'firebaseId = ?',
          whereArgs: [orderId],
        );

        debugPrint('[DB][UPLOAD_SUCCESS] Updated order rows: $orderUpdated');

        final queueUpdated = await txn.update(
          'image_upload_queue',
          {
            'uploadStatus': 'uploaded',
            'uploadProvider': 'local_server',
            'metadataSyncStatus': 'pending',
            'metadataNextAttemptAt': null,
            'metadataAttemptCount': 0,
            'lastError': null,
            'updatedAt': now,
          },
          where: 'queueItemId = ? AND uploadStatus = ?',
          whereArgs: [queueItemId, 'uploading'],
        );

        debugPrint('[DB][UPLOAD_SUCCESS] Updated queue rows: $queueUpdated');

        if (orderUpdated != 1 || queueUpdated != 1) {
          throw StateError(
            'Could not persist the local image server upload result. '
            'orderUpdated=$orderUpdated, queueUpdated=$queueUpdated',
          );
        }
      });

      debugPrint('[DB][UPLOAD_SUCCESS] Transaction committed');
    } catch (error, stackTrace) {
      debugPrint('[DB][UPLOAD_SUCCESS][ERROR] $error');
      debugPrintStack(stackTrace: stackTrace);
      rethrow;
    }
  }

  Future<List<String>> getPendingFirebaseIds() async {
    final db = await database;
    final rows = await db.query(
      'orders',
      columns: ['firebaseId'],
      where: 'syncStatus != ? OR historySyncStatus != ?',
      whereArgs: ['synced', 'synced'],
    );
    return rows
        .map((row) => row['firebaseId']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toList();
  }

  Future<void> _recordOrderNumber(
    DatabaseExecutor db,
    dynamic orderNumber,
    dynamic vendorName,
  ) async {
    final number = orderNumber?.toString().trim() ?? '';
    if (number.isEmpty) return;

    await db.insert('order_number_history', {
      'orderNumber': number,
      'vendorName': vendorName?.toString(),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<List<Map<String, dynamic>>> getOrders() async {
    final db = await instance.database;
    return await db.query('orders', orderBy: 'CAST(orderDate AS INTEGER) DESC');
  }

  Future<Map<String, dynamic>?> getOrderByFirebaseId(String firebaseId) async {
    final db = await database;

    final result = await db.query(
      'orders',
      where: 'firebaseId = ?',
      whereArgs: [firebaseId],
      limit: 1,
    );

    if (result.isEmpty) {
      return null;
    }

    return result.first;
  }

  Future<int> updateOrderByFirebaseId(
    String firebaseId,
    Map<String, dynamic> order,
  ) async {
    final db = await database;

    return db.transaction((txn) async {
      final count = await txn.update(
        'orders',
        order,
        where: 'firebaseId = ?',
        whereArgs: [firebaseId],
      );
      if (order.containsKey('orderNumber')) {
        await _recordOrderNumber(
          txn,
          order['orderNumber'],
          order['vendorName'],
        );
      }
      return count;
    });
  }

  Future<List<String>> getAllFirebaseIds() async {
    final db = await database;

    final result = await db.query('orders', columns: ['firebaseId']);

    return result
        .map((e) => e['firebaseId']?.toString() ?? '')
        .where((e) => e.isNotEmpty)
        .toList();
  }

  Future<int> deleteOrderByFirebaseId(String firebaseId) async {
    final db = await database;

    return await db.delete(
      'orders',
      where: 'firebaseId = ?',
      whereArgs: [firebaseId],
    );
  }

  Future<List<Map<String, dynamic>>> getDeliveredOrdersByVendor(
    String vendorName,
  ) async {
    final db = await database;

    return await db.query(
      'orders',
      where: '''
      vendorName = ?
      AND delivered = 1
    ''',
      whereArgs: [vendorName],
      orderBy: 'CAST(orderDate AS INTEGER) ASC',
    );
  }

  Future<List<Map<String, dynamic>>> getOrdersByVendorName(
    String vendorName,
  ) async {
    final db = await database;

    return await db.query(
      'orders',
      where: 'vendorName = ?',
      whereArgs: [vendorName],
      orderBy: 'CAST(orderDate AS INTEGER) DESC',
    );
  }

  // Read-only query used by PDF reports.
  // Date and delivery-status filtering is performed in Dart.
  Future<List<Map<String, dynamic>>> getOrdersForPdfReport(
    String vendorName,
  ) async {
    final db = await database;

    return await db.query(
      'orders',
      where: 'vendorName = ?',
      whereArgs: [vendorName],
    );
  }

  Future<List<Map<String, dynamic>>> getOrdersByVendor(
    String vendorName,
    DateTime fromDate,
    DateTime toDate,
  ) async {
    final db = await database;

    final fromMillis = fromDate.millisecondsSinceEpoch;

    final toMillis = DateTime(
      toDate.year,
      toDate.month,
      toDate.day,
      23,
      59,
      59,
    ).millisecondsSinceEpoch;

    return await db.query(
      'orders',
      where: '''
      vendorName = ?
      AND CAST(orderDate AS INTEGER) >= ?
      AND CAST(orderDate AS INTEGER) <= ?
      AND delivered = 1
    ''',
      whereArgs: [vendorName, fromMillis, toMillis],
      orderBy: 'CAST(orderDate AS INTEGER) ASC',
    );
  }

  Future<int> deleteOrder(int id) async {
    final db = await instance.database;
    return await db.delete('orders', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> updateOrder(Map<String, dynamic> order) async {
    final db = await instance.database;

    return db.transaction((txn) async {
      final count = await txn.update(
        'orders',
        order,
        where: 'id = ?',
        whereArgs: [order['id']],
      );
      await _recordOrderNumber(txn, order['orderNumber'], order['vendorName']);
      return count;
    });
  }

  // ---------------- VENDORS ----------------
  Future<int> insertVendor(String vendorName) async {
    final db = await database;

    return await db.insert('vendors', {
      'vendorName': vendorName,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<int> deleteVendor(String vendorName) async {
    final db = await database;

    return await db.delete(
      'vendors',
      where: 'vendorName = ?',
      whereArgs: [vendorName],
    );
  }

  Future<List<String>> getVendors() async {
    final db = await database;

    final result = await db.query('vendors');

    return result.map((e) => e['vendorName'].toString()).toList();
  }

  Future<int> getVendorOrderCount(String vendorName) async {
    final db = await database;

    final result = await db.rawQuery(
      '''
    SELECT COUNT(*) as total
    FROM orders
    WHERE vendorName = ?
    ''',
      [vendorName],
    );

    return Sqflite.firstIntValue(result) ?? 0;
  }

  Future<double> getVendorPaidTotal(String vendorName) async {
    final db = await database;

    final result = await db.rawQuery(
      '''
    SELECT SUM(paidAmount) as total
    FROM orders
    WHERE vendorName = ?
    ''',
      [vendorName],
    );

    return (result.first["total"] as num?)?.toDouble() ?? 0;
  }

  Future<double> getVendorPendingTotal(String vendorName) async {
    final db = await database;

    final result = await db.rawQuery(
      '''
    SELECT SUM(pendingAmount) as total
    FROM orders
    WHERE vendorName = ?
    ''',
      [vendorName],
    );

    return (result.first["total"] as num?)?.toDouble() ?? 0;
  }

  Future<Map<String, dynamic>> getVendorStatistics(String vendorName) async {
    return {
      "orders": await getVendorOrderCount(vendorName),
      "paid": await getVendorPaidTotal(vendorName),
      "pending": await getVendorPendingTotal(vendorName),
    };
  }

  /// Fetch all orders for vendor analytics (including pending/undelivered)
  /// This includes all vendors across all order statuses
  Future<List<Map<String, dynamic>>> getAllOrdersForAnalytics() async {
    final db = await database;

    return await db.query('orders', orderBy: 'CAST(orderDate AS INTEGER) DESC');
  }
}
