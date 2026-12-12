import '../utils/order_date_utils.dart';

/// Read-only view model for the fields currently stored in `order_history`.
/// It does not infer a user, before/after values, or any missing audit data.
class AuditHistoryRecord {
  AuditHistoryRecord._({
    required this.recordId,
    required this.action,
    required this.firebaseId,
    required this.timestamp,
    required this.data,
  });

  factory AuditHistoryRecord.fromFirestore({
    required String documentId,
    required Map<String, dynamic> document,
  }) {
    final rawData = document['data'];
    final fields = <String, dynamic>{};
    if (rawData is Map) {
      for (final entry in rawData.entries) {
        if (entry.key is String) fields[entry.key as String] = entry.value;
      }
    }

    return AuditHistoryRecord._(
      recordId: documentId,
      action: _text(document['action']),
      firebaseId: _text(document['firebaseId']),
      timestamp: _parseTimestamp(document['timestamp']),
      data: Map<String, dynamic>.unmodifiable(fields),
    );
  }

  final String recordId;
  final String action;
  final String firebaseId;
  final DateTime? timestamp;
  final Map<String, dynamic> data;

  String get orderNumber => _text(data['orderNumber']);
  String get vendorName => _text(data['vendorName']);
  String get productName => _text(data['productName']);

  /// A compact summary made only from values that are present in the record.
  String get detailsSummary {
    final details = <String>[];
    _appendIfPresent(details, 'Qty', data['quantity']);
    _appendIfPresent(details, 'Total', data['totalAmount']);
    _appendIfPresent(details, 'Paid', data['paidAmount']);
    _appendIfPresent(details, 'Pending', data['pendingAmount']);
    return details.isEmpty ? 'No additional details' : details.join(' · ');
  }

  String get searchableText => [
    recordId,
    action,
    firebaseId,
    ...data.entries.expand((entry) => [entry.key, _text(entry.value)]),
  ].join(' ').toLowerCase();

  static DateTime? _parseTimestamp(dynamic value) {
    try {
      return parseOrderDate(value);
    } on Object {
      return null;
    }
  }

  static String _text(dynamic value) => value?.toString().trim() ?? '';

  static void _appendIfPresent(List<String> target, String label, dynamic value) {
    final text = _text(value);
    if (text.isNotEmpty) target.add('$label: $text');
  }
}

/// Applies all active audit filters locally and preserves the input order.
/// Records without a parseable timestamp remain visible unless a date filter
/// is active; the screen reports the number hidden by the current filters.
List<AuditHistoryRecord> filterAuditHistoryRecords(
  List<AuditHistoryRecord> records, {
  String query = '',
  String? action,
  DateTime? fromDate,
  DateTime? toDate,
}) {
  final normalizedQuery = query.trim().toLowerCase();
  final start = fromDate == null
      ? null
      : DateTime(fromDate.year, fromDate.month, fromDate.day);
  final endExclusive = toDate == null
      ? null
      : DateTime(toDate.year, toDate.month, toDate.day + 1);
  final selectedAction = action?.trim().toUpperCase();

  return records.where((record) {
    final matchesQuery =
        normalizedQuery.isEmpty || record.searchableText.contains(normalizedQuery);
    final matchesAction =
        selectedAction == null ||
        selectedAction.isEmpty ||
        record.action.trim().toUpperCase() == selectedAction;

    var matchesDate = true;
    if (start != null || endExclusive != null) {
      final timestamp = record.timestamp?.toLocal();
      matchesDate =
          timestamp != null &&
          (start == null || !timestamp.isBefore(start)) &&
          (endExclusive == null || timestamp.isBefore(endExclusive));
    }

    return matchesQuery && matchesAction && matchesDate;
  }).toList(growable: false);
}
