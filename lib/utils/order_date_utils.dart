import 'package:cloud_firestore/cloud_firestore.dart';

DateTime? parseOrderDate(dynamic value) {
  if (value is Timestamp) return _validDate(value.toDate());
  if (value is DateTime) return _validDate(value);
  if (value is int) return _dateFromMilliseconds(value);

  final text = value?.toString().trim() ?? '';
  if (text.isEmpty) return null;

  final milliseconds = int.tryParse(text);
  if (milliseconds != null) {
    return _dateFromMilliseconds(milliseconds);
  }

  final parsed = DateTime.tryParse(text);
  if (parsed != null) return _validDate(parsed);

  final match = RegExp(
    r'^(\d{1,2})[/\-.](\d{1,2})[/\-.](\d{4})$',
  ).firstMatch(text);
  if (match != null) {
    final day = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final year = int.parse(match.group(3)!);
    final date = DateTime(year, month, day);
    if (date.year == year && date.month == month && date.day == day) {
      return _validDate(date);
    }
  }

  return null;
}

DateTime? _dateFromMilliseconds(int milliseconds) {
  if (milliseconds == 0) return null;

  // Values below this threshold are Unix seconds.
  // Larger values are Unix milliseconds.
  final normalizedMilliseconds = milliseconds.abs() < 100000000000
      ? milliseconds * 1000
      : milliseconds;

  try {
    return DateTime.fromMillisecondsSinceEpoch(normalizedMilliseconds);
  } on RangeError {
    return null;
  }
}

DateTime? _validDate(DateTime date) {
  return date.millisecondsSinceEpoch == 0 ? null : date;
}

Timestamp? firestoreOrderDate(dynamic value) {
  final date = parseOrderDate(value);
  return date == null ? null : Timestamp.fromDate(date);
}

int? localOrderDate(dynamic value) {
  return parseOrderDate(value)?.millisecondsSinceEpoch;
}
