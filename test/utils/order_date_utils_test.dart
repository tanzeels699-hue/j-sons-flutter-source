import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/utils/order_date_utils.dart';

void main() {
  group('parseOrderDate', () {
    test('parses integer milliseconds since epoch', () {
      expect(
        parseOrderDate(1729166400000),
        DateTime.fromMillisecondsSinceEpoch(1729166400000),
      );
    });

    test('parses numeric-string milliseconds since epoch', () {
      expect(
        parseOrderDate('1729166400000'),
        DateTime.fromMillisecondsSinceEpoch(1729166400000),
      );
    });

    test('preserves formatted date-string parsing', () {
      expect(parseOrderDate('2024-10-17'), DateTime(2024, 10, 17));
      expect(parseOrderDate('17/10/2024'), DateTime(2024, 10, 17));
    });

    test('parses Firestore Timestamp values', () {
      final timestamp = Timestamp.fromDate(DateTime(2024, 10, 17, 12));
      expect(parseOrderDate(timestamp), timestamp.toDate());
    });

    test('preserves DateTime values', () {
      final date = DateTime(2024, 10, 17, 12);
      expect(parseOrderDate(date), date);
    });

    test('returns null for missing, invalid, and zero sentinel dates', () {
      expect(parseOrderDate(null), isNull);
      expect(parseOrderDate('not a date'), isNull);
      expect(parseOrderDate(0), isNull);
      expect(parseOrderDate('0'), isNull);
      expect(firestoreOrderDate(null), isNull);
      expect(localOrderDate(null), isNull);
      expect(localOrderDate('not a date'), isNull);
    });
  });

  test('converts numeric-string milliseconds consistently for storage', () {
    const milliseconds = 1729166400000;
    final firestoreDate = firestoreOrderDate(milliseconds.toString());

    expect(firestoreDate, isNotNull);
    expect(
      firestoreDate!.toDate(),
      DateTime.fromMillisecondsSinceEpoch(milliseconds),
    );
    expect(localOrderDate(milliseconds.toString()), milliseconds);
  });
}
