import 'package:cloud_firestore/cloud_firestore.dart';

class LegacyCloudinaryMetadataCleanupScope {
  const LegacyCloudinaryMetadataCleanupScope({
    required this.orderDocumentCount,
    required this.orderFieldCount,
    required this.historyDocumentCount,
    required this.historyFieldCount,
  });

  final int orderDocumentCount;
  final int orderFieldCount;
  final int historyDocumentCount;
  final int historyFieldCount;

  int get totalDocumentCount => orderDocumentCount + historyDocumentCount;

  int get totalFieldCount => orderFieldCount + historyFieldCount;

  bool get isEmpty => totalFieldCount == 0;

  bool hasSameScope(LegacyCloudinaryMetadataCleanupScope other) {
    return orderDocumentCount == other.orderDocumentCount &&
        orderFieldCount == other.orderFieldCount &&
        historyDocumentCount == other.historyDocumentCount &&
        historyFieldCount == other.historyFieldCount;
  }

  Map<String, int> toMap() => {
    'orders.documents': orderDocumentCount,
    'orders.fields': orderFieldCount,
    'order_history.documents': historyDocumentCount,
    'order_history.fields': historyFieldCount,
    'total.documents': totalDocumentCount,
    'total.fields': totalFieldCount,
  };
}

class LegacyCloudinaryMetadataCleanup {
  LegacyCloudinaryMetadataCleanup({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  static const int _pageSize = 400;
  static const List<String> _metadataFields = [
    'cloudinarySecureUrl',
    'cloudinaryPublicId',
    'cloudinaryUploadedAt',
  ];

  final FirebaseFirestore _firestore;

  /// Counts matching fields in both collections without changing any document.
  Future<LegacyCloudinaryMetadataCleanupScope> inspectScope() async {
    final orders = await _findLegacyFields(
      _firestore.collection('orders'),
      historyDocuments: false,
      includeReferences: false,
    );
    final history = await _findLegacyFields(
      _firestore.collection('order_history'),
      historyDocuments: true,
      includeReferences: false,
    );
    return LegacyCloudinaryMetadataCleanupScope(
      orderDocumentCount: orders.documentCount,
      orderFieldCount: orders.fieldCount,
      historyDocumentCount: history.documentCount,
      historyFieldCount: history.fieldCount,
    );
  }

  /// Removes only matching keys after explicit confirmation and a scope recheck.
  Future<LegacyCloudinaryMetadataCleanupScope> removeReviewedScope({
    required LegacyCloudinaryMetadataCleanupScope reviewedScope,
    required bool confirmed,
  }) async {
    if (!confirmed) {
      throw StateError(
        'Explicit confirmation is required before removing metadata.',
      );
    }

    final orders = await _findLegacyFields(
      _firestore.collection('orders'),
      historyDocuments: false,
      includeReferences: true,
    );
    final history = await _findLegacyFields(
      _firestore.collection('order_history'),
      historyDocuments: true,
      includeReferences: true,
    );
    final currentScope = LegacyCloudinaryMetadataCleanupScope(
      orderDocumentCount: orders.documentCount,
      orderFieldCount: orders.fieldCount,
      historyDocumentCount: history.documentCount,
      historyFieldCount: history.fieldCount,
    );
    if (!reviewedScope.hasSameScope(currentScope)) {
      throw StateError(
        'Firestore cleanup scope changed after review. Inspect it again '
        'before confirming.',
      );
    }
    if (currentScope.isEmpty) return currentScope;

    await _applyFieldDeletes(orders.documents);
    await _applyFieldDeletes(history.documents);
    return currentScope;
  }

  Future<_LegacyFieldScan> _findLegacyFields(
    CollectionReference<Map<String, dynamic>> collection, {
    required bool historyDocuments,
    required bool includeReferences,
  }) async {
    var query = collection.orderBy(FieldPath.documentId).limit(_pageSize);
    DocumentSnapshot<Map<String, dynamic>>? lastDocument;
    var documentCount = 0;
    var fieldCount = 0;
    final matches = <_LegacyFieldDocument>[];

    while (true) {
      if (lastDocument != null) {
        query = collection
            .orderBy(FieldPath.documentId)
            .startAfterDocument(lastDocument)
            .limit(_pageSize);
      }
      final page = await query.get();
      if (page.docs.isEmpty) break;

      for (final document in page.docs) {
        final update = _deleteFieldMap(
          document.data(),
          historyDocuments: historyDocuments,
        );
        if (update.isEmpty) continue;
        documentCount++;
        fieldCount += update.length;
        if (includeReferences) {
          matches.add(_LegacyFieldDocument(document.reference, update));
        }
      }

      lastDocument = page.docs.last;
      if (page.docs.length < _pageSize) break;
    }

    return _LegacyFieldScan(
      documentCount: documentCount,
      fieldCount: fieldCount,
      documents: matches,
    );
  }

  Map<String, Object> _deleteFieldMap(
    Map<String, dynamic> data, {
    required bool historyDocuments,
  }) {
    final update = <String, Object>{};
    for (final field in _metadataFields) {
      if (data.containsKey(field)) {
        update[field] = FieldValue.delete();
      }
    }
    if (historyDocuments && data['data'] is Map) {
      final historyData = Map<String, dynamic>.from(data['data'] as Map);
      for (final field in _metadataFields) {
        if (historyData.containsKey(field)) {
          update['data.$field'] = FieldValue.delete();
        }
      }
    }
    return update;
  }

  Future<void> _applyFieldDeletes(List<_LegacyFieldDocument> documents) async {
    for (var start = 0; start < documents.length; start += _pageSize) {
      final candidateEnd = start + _pageSize;
      final end = candidateEnd < documents.length
          ? candidateEnd
          : documents.length;
      final batch = _firestore.batch();
      for (final document in documents.sublist(start, end)) {
        batch.update(document.reference, document.fields);
      }
      await batch.commit();
    }
  }
}

class _LegacyFieldScan {
  const _LegacyFieldScan({
    required this.documentCount,
    required this.fieldCount,
    required this.documents,
  });

  final int documentCount;
  final int fieldCount;
  final List<_LegacyFieldDocument> documents;
}

class _LegacyFieldDocument {
  const _LegacyFieldDocument(this.reference, this.fields);

  final DocumentReference<Map<String, dynamic>> reference;
  final Map<String, Object> fields;
}
