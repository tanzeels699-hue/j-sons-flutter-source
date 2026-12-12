import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/models/audit_history_record.dart';

void main() {
  group('AuditHistoryRecord', () {
    test('reads only stored fields and keeps the Firestore document ID', () {
      final timestamp = DateTime(2025, 4, 7, 14, 30);
      final record = AuditHistoryRecord.fromFirestore(
        documentId: 'create_order-1',
        document: {
          'action': 'CREATE',
          'firebaseId': 'order-1',
          'timestamp': Timestamp.fromDate(timestamp),
          'data': {
            'orderNumber': 'ORD-1',
            'vendorName': 'Northwind',
            'productName': 'Jacket',
            'quantity': 2,
            'totalAmount': 240,
            'paidAmount': 100,
            'pendingAmount': 140,
          },
        },
      );

      expect(record.recordId, 'create_order-1');
      expect(record.action, 'CREATE');
      expect(record.firebaseId, 'order-1');
      expect(record.timestamp, timestamp);
      expect(record.orderNumber, 'ORD-1');
      expect(record.vendorName, 'Northwind');
      expect(record.productName, 'Jacket');
      expect(record.detailsSummary, contains('Qty: 2'));
      expect(record.searchableText, contains('northwind'));
      expect(record.data.containsKey('user'), isFalse);
      expect(record.data.containsKey('before'), isFalse);
    });

    test('malformed optional values are handled without inventing fields', () {
      final record = AuditHistoryRecord.fromFirestore(
        documentId: 'history-unknown',
        document: {
          'action': null,
          'timestamp': 'not-a-timestamp',
          'data': <dynamic, dynamic>{1: 'not a field name', 'vendorName': null},
        },
      );

      expect(record.action, isEmpty);
      expect(record.timestamp, isNull);
      expect(record.vendorName, isEmpty);
      expect(record.data.containsKey('vendorName'), isTrue);
      expect(record.data['vendorName'], isNull);
      expect(record.detailsSummary, 'No additional details');
    });

    test('supports string and integer timestamps through the date utility', () {
      final date = DateTime(2025, 4, 7, 14, 30);
      final timestamp = Timestamp.fromDate(date);
      final millisRecord = AuditHistoryRecord.fromFirestore(
        documentId: 'millis',
        document: {
          'timestamp': date.millisecondsSinceEpoch,
          'data': const <String, dynamic>{},
        },
      );
      final stringRecord = AuditHistoryRecord.fromFirestore(
        documentId: 'iso',
        document: {
          'timestamp': date.toIso8601String(),
          'data': const <String, dynamic>{},
        },
      );
      final firestoreRecord = AuditHistoryRecord.fromFirestore(
        documentId: 'timestamp',
        document: {
          'timestamp': timestamp,
          'data': const <String, dynamic>{},
        },
      );

      expect(millisRecord.timestamp, date);
      expect(stringRecord.timestamp, date);
      expect(firestoreRecord.timestamp, date);
    });
  });

  group('filterAuditHistoryRecords', () {
    final records = [
      _record(
        id: 'create-1',
        action: 'CREATE',
        date: DateTime(2025, 4, 7, 9),
        order: 'NW-1',
        vendor: 'Northwind Tailors',
      ),
      _record(
        id: 'update-2',
        action: 'UPDATE',
        date: DateTime(2025, 4, 7, 16),
        order: 'NW-2',
        vendor: 'Northwind Tailors',
      ),
      _record(
        id: 'delete-3',
        action: 'DELETE',
        date: DateTime(2025, 4, 8, 10),
        order: 'SW-3',
        vendor: 'Southwind Tailors',
      ),
      _record(id: 'malformed-time', action: 'UPDATE', date: null),
    ];

    test('search matches IDs and available nested details locally', () {
      expect(
        filterAuditHistoryRecords(records, query: 'NW-2')
            .map((record) => record.recordId),
        ['update-2'],
      );
      expect(
        filterAuditHistoryRecords(records, query: 'southwind')
            .map((record) => record.recordId),
        ['delete-3'],
      );
    });

    test('action and inclusive calendar date filters compose', () {
      final result = filterAuditHistoryRecords(
        records,
        query: 'northwind',
        action: 'create',
        fromDate: DateTime(2025, 4, 7),
        toDate: DateTime(2025, 4, 7, 23, 59),
      );

      expect(result.map((record) => record.recordId), ['create-1']);
    });

    test('records with invalid timestamps remain unless date-filtered', () {
      expect(
        filterAuditHistoryRecords(records)
            .map((record) => record.recordId),
        ['create-1', 'update-2', 'delete-3', 'malformed-time'],
      );
      expect(
        filterAuditHistoryRecords(
          records,
          fromDate: DateTime(2025, 4, 7),
          toDate: DateTime(2025, 4, 8),
        ).map((record) => record.recordId),
        ['create-1', 'update-2', 'delete-3'],
      );
    });
  });
}

AuditHistoryRecord _record({
  required String id,
  required String action,
  required DateTime? date,
  String order = '',
  String vendor = '',
}) => AuditHistoryRecord.fromFirestore(
  documentId: id,
  document: {
    'action': action,
    'timestamp': date == null ? 'bad' : Timestamp.fromDate(date),
    'data': {
      'orderNumber': order,
      'vendorName': vendor,
      'productName': 'Uniform',
    },
  },
);
