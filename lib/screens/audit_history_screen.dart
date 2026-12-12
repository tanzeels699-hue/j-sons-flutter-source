import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:pluto_grid/pluto_grid.dart';

import '../models/audit_history_record.dart';
import '../utils/constants.dart';
import '../widgets/status_indicator.dart';

class AuditHistoryScreen extends StatefulWidget {
  const AuditHistoryScreen({super.key, this.recordsStream});

  /// Optional stream seam for deterministic widget tests. Production keeps the
  /// existing live Firestore query and collection.
  final Stream<List<AuditHistoryRecord>>? recordsStream;

  @override
  State<AuditHistoryScreen> createState() => _AuditHistoryScreenState();
}

class _AuditHistoryScreenState extends State<AuditHistoryScreen> {
  late Stream<List<AuditHistoryRecord>> _recordsStream;
  final TextEditingController _searchController = TextEditingController();
  String? _selectedAction;
  DateTimeRange? _dateRange;
  AuditHistoryRecord? _selectedRecord;

  @override
  void initState() {
    super.initState();
    _recordsStream = _createRecordsStream();
  }

  @override
  void didUpdateWidget(covariant AuditHistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.recordsStream != widget.recordsStream) {
      _recordsStream = _createRecordsStream();
      _selectedRecord = null;
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Stream<List<AuditHistoryRecord>> _createRecordsStream() {
    final injected = widget.recordsStream;
    if (injected != null) return injected;

    return FirebaseFirestore.instance
        .collection('order_history')
        .orderBy('timestamp', descending: true)
        .snapshots()
        .map(
          (snapshot) => snapshot.docs
              .map(
                (doc) => AuditHistoryRecord.fromFirestore(
                  documentId: doc.id,
                  document: doc.data(),
                ),
              )
              .toList(growable: false),
        );
  }

  void _refresh() {
    setState(() {
      _recordsStream = _createRecordsStream();
      _selectedRecord = null;
    });
  }

  void _clearFilters() {
    setState(() {
      _searchController.clear();
      _selectedAction = null;
      _dateRange = null;
      _selectedRecord = null;
    });
  }

  Future<void> _pickDateRange() async {
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: DateTime(2100),
      initialDateRange: _dateRange,
      helpText: 'Filter audit history by date',
    );
    if (!mounted || range == null) return;
    setState(() {
      _dateRange = DateTimeRange(
        start: DateTime(range.start.year, range.start.month, range.start.day),
        end: DateTime(range.end.year, range.end.month, range.end.day),
      );
      _selectedRecord = null;
    });
  }

  List<AuditHistoryRecord> _filteredRecords(
    List<AuditHistoryRecord> records,
  ) => filterAuditHistoryRecords(
    records,
    query: _searchController.text,
    action: _selectedAction,
    fromDate: _dateRange?.start,
    toDate: _dateRange?.end,
  );

  bool get _hasFilters =>
      _searchController.text.trim().isNotEmpty ||
      _selectedAction != null ||
      _dateRange != null;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Audit History'),
        actions: [
          IconButton(
            key: const ValueKey('audit-refresh'),
            tooltip: 'Refresh audit history',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: StreamBuilder<List<AuditHistoryRecord>>(
        stream: _recordsStream,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _buildMessageState(
              icon: Icons.error_outline,
              title: 'Unable to load audit history',
              message: 'Check your connection and try refreshing.',
              color: AppColors.error,
              action: OutlinedButton.icon(
                onPressed: _refresh,
                icon: const Icon(Icons.refresh),
                label: const Text('Try again'),
              ),
            );
          }

          if (!snapshot.hasData) {
            return const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: AppSpacing.medium),
                  Text('Loading audit history...'),
                ],
              ),
            );
          }

          final records = snapshot.data!;
          if (records.isEmpty) {
            return _buildMessageState(
              icon: Icons.history_outlined,
              title: 'No history found',
              message: 'Order activity will appear here when available.',
              color: AppColors.secondary,
            );
          }

          final filtered = _filteredRecords(records);
          return Column(
            children: [
              _buildFilters(records),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.large,
                  AppSpacing.small,
                  AppSpacing.large,
                  AppSpacing.small,
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _hasFilters
                        ? 'Showing ${filtered.length} of ${records.length} records'
                        : '${records.length} records',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
              ),
              Expanded(
                child: filtered.isEmpty
                    ? _buildMessageState(
                        icon: Icons.filter_alt_off_outlined,
                        title: 'No matching records',
                        message:
                            'No audit records match the current search and filters.',
                        color: AppColors.secondary,
                        action: TextButton.icon(
                          onPressed: _clearFilters,
                          icon: const Icon(Icons.clear_all),
                          label: const Text('Clear filters'),
                        ),
                      )
                    : Theme.of(context).platform == TargetPlatform.windows
                    ? _buildWindowsGrid(filtered)
                    : _buildAndroidCards(filtered),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildFilters(List<AuditHistoryRecord> records) {
    final actions = records
        .map((record) => record.action.trim())
        .where((action) => action.isNotEmpty)
        .toSet()
        .toList()
      ..sort();

    return LayoutBuilder(
      builder: (context, constraints) {
        final searchWidth = constraints.maxWidth >= 760
            ? 340.0
            : constraints.maxWidth;
        return Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.large,
            AppSpacing.large,
            AppSpacing.large,
            0,
          ),
          child: Wrap(
            spacing: AppSpacing.medium,
            runSpacing: AppSpacing.medium,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: searchWidth,
                child: TextField(
                  key: const ValueKey('audit-search'),
                  controller: _searchController,
                  onChanged: (_) => setState(() => _selectedRecord = null),
                  decoration: InputDecoration(
                    labelText: 'Search audit history',
                    hintText: 'Record, order, vendor or product',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _searchController.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _selectedRecord = null);
                            },
                            icon: const Icon(Icons.clear),
                          ),
                  ),
                ),
              ),
              SizedBox(
                width: 190,
                child: DropdownButtonFormField<String?>(
                  key: const ValueKey('audit-action-filter'),
                  initialValue: _selectedAction,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Action'),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('All actions'),
                    ),
                    ...actions.map(
                      (action) => DropdownMenuItem<String?>(
                        value: action,
                        child: Text(action),
                      ),
                    ),
                  ],
                  onChanged: (value) => setState(() {
                    _selectedAction = value;
                    _selectedRecord = null;
                  }),
                ),
              ),
              OutlinedButton.icon(
                key: const ValueKey('audit-date-filter'),
                onPressed: _pickDateRange,
                icon: const Icon(Icons.date_range_outlined),
                label: Text(_dateRangeLabel),
              ),
              if (_hasFilters)
                TextButton.icon(
                  key: const ValueKey('audit-clear-filters'),
                  onPressed: _clearFilters,
                  icon: const Icon(Icons.clear_all),
                  label: const Text('Clear filters'),
                ),
              if (Theme.of(context).platform == TargetPlatform.windows)
                OutlinedButton.icon(
                  onPressed: _selectedRecord == null
                      ? null
                      : () => _showRecordDetails(_selectedRecord!),
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('View selected'),
                ),
            ],
          ),
        );
      },
    );
  }

  String get _dateRangeLabel {
    final range = _dateRange;
    if (range == null) return 'Date range';
    return '${_formatDateOnly(range.start)} – ${_formatDateOnly(range.end)}';
  }

  Widget _buildWindowsGrid(List<AuditHistoryRecord> records) {
    final columns = <PlutoColumn>[
      PlutoColumn(
        title: 'Record ID',
        field: 'recordId',
        type: PlutoColumnType.text(),
        width: 190,
        enableEditingMode: false,
      ),
      PlutoColumn(
        title: 'Date & Time',
        field: 'timestamp',
        type: PlutoColumnType.text(),
        width: 190,
        enableEditingMode: false,
        enableSorting: true,
        renderer: (context) {
          final record = _recordFromRow(context.row);
          return Text(_formatTimestamp(record.timestamp));
        },
      ),
      PlutoColumn(
        title: 'Action',
        field: 'action',
        type: PlutoColumnType.text(),
        width: 120,
        enableEditingMode: false,
        enableSorting: true,
        renderer: (context) {
          final record = _recordFromRow(context.row);
          return Center(
            child: StatusIndicator(
              label: _actionLabel(record.action),
              type: _actionType(record.action),
            ),
          );
        },
      ),
      _textColumn('Order Number', 'orderNumber', 150),
      _textColumn('Vendor', 'vendorName', 180),
      _textColumn('Product', 'productName', 180),
      PlutoColumn(
        title: 'Details',
        field: 'details',
        type: PlutoColumnType.text(),
        width: 270,
        enableEditingMode: false,
      ),
    ];
    final rows = records.map((record) {
      return PlutoRow(
        cells: {
          'recordId': PlutoCell(value: record.recordId),
          'timestamp': PlutoCell(
            value: record.timestamp?.toUtc().toIso8601String() ?? '',
          ),
          'action': PlutoCell(value: record.action),
          'orderNumber': PlutoCell(value: _displayOrDash(record.orderNumber)),
          'vendorName': PlutoCell(value: _displayOrDash(record.vendorName)),
          'productName': PlutoCell(value: _displayOrDash(record.productName)),
          'details': PlutoCell(value: record.detailsSummary),
          '_record': PlutoCell(value: record),
        },
      );
    }).toList(growable: false);

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.large,
        0,
        AppSpacing.large,
        AppSpacing.large,
      ),
      child: PlutoGrid(
        key: ValueKey(
          'audit-windows-grid-${_searchController.text}|$_selectedAction|$_dateRange',
        ),
        columns: columns,
        rows: rows,
        // `onSelected` is only dispatched by PlutoGrid in a select mode. This
        // mode keeps cells non-editable while making single-tap row selection
        // available for opening the read-only audit details.
        mode: PlutoGridMode.selectWithOneTap,
        onSelected: (event) {
          final row = event.row;
          if (row == null) return;
          setState(() => _selectedRecord = _recordFromRow(row));
        },
        configuration: const PlutoGridConfiguration(
          style: PlutoGridStyleConfig(
            gridBackgroundColor: Colors.white,
            rowColor: Colors.white,
            oddRowColor: Color(0xFFFFFCF4),
            activatedColor: Color(0xFFFFEDC2),
            enableGridBorderShadow: false,
          ),
          columnSize: PlutoGridColumnSizeConfig(
            autoSizeMode: PlutoAutoSizeMode.none,
          ),
        ),
      ),
    );
  }

  PlutoColumn _textColumn(String title, String field, double width) =>
      PlutoColumn(
        title: title,
        field: field,
        type: PlutoColumnType.text(),
        width: width,
        enableEditingMode: false,
        enableSorting: true,
      );

  AuditHistoryRecord _recordFromRow(PlutoRow row) =>
      row.cells['_record']!.value as AuditHistoryRecord;

  Widget _buildAndroidCards(List<AuditHistoryRecord> records) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: ListView.separated(
          key: const ValueKey('audit-android-cards'),
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.screenPadding,
            0,
            AppSpacing.screenPadding,
            AppSpacing.screenPadding,
          ),
          itemCount: records.length,
          separatorBuilder: (_, _) =>
              const SizedBox(height: AppSpacing.medium),
          itemBuilder: (context, index) {
            final record = records[index];
            return Card(
              clipBehavior: Clip.antiAlias,
              child: ExpansionTile(
                leading: Icon(
                  _actionIcon(record.action),
                  color: _actionColor(record.action),
                ),
                title: Text(
                  record.orderNumber.isNotEmpty
                      ? 'Order ${record.orderNumber}'
                      : record.recordId,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: AppSpacing.xSmall),
                    StatusIndicator(
                      label: _actionLabel(record.action),
                      type: _actionType(record.action),
                    ),
                    const SizedBox(height: AppSpacing.xSmall),
                    Text(_formatTimestamp(record.timestamp)),
                    if (record.vendorName.isNotEmpty ||
                        record.productName.isNotEmpty)
                      Text(
                        [record.vendorName, record.productName]
                            .where((value) => value.isNotEmpty)
                            .join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
                children: [
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.all(AppSpacing.large),
                    child: _buildDetailFields(record),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildDetailFields(AuditHistoryRecord record) {
    final fields = _recordFields(record);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: fields
          .map(
            (field) => Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xSmall),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth < 440) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(field.key, style: Theme.of(context).textTheme.labelLarge),
                        SelectableText(field.value),
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 150,
                        child: Text(
                          field.key,
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                      ),
                      Expanded(child: SelectableText(field.value)),
                    ],
                  );
                },
              ),
            ),
          )
          .toList(growable: false),
    );
  }

  List<MapEntry<String, String>> _recordFields(AuditHistoryRecord record) {
    final fields = <MapEntry<String, String>>[
      MapEntry('Record ID', record.recordId),
      if (record.action.isNotEmpty) MapEntry('Action', record.action),
      if (record.firebaseId.isNotEmpty)
        MapEntry('Firebase order ID', record.firebaseId),
      if (record.timestamp != null)
        MapEntry('Date & time', _formatTimestamp(record.timestamp)),
    ];
    for (final entry in record.data.entries) {
      fields.add(MapEntry(entry.key, _formatValue(entry.value)));
    }
    return fields;
  }

  Future<void> _showRecordDetails(AuditHistoryRecord record) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Row(
          children: [
            Icon(
              _actionIcon(record.action),
              color: _actionColor(record.action),
            ),
            const SizedBox(width: AppSpacing.small),
            Expanded(child: Text(_actionLabel(record.action))),
          ],
        ),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(child: _buildDetailFields(record)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _buildMessageState({
    required IconData icon,
    required String title,
    required String message,
    required Color color,
    Widget? action,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xLarge),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.xLarge),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 40, color: color),
                  const SizedBox(height: AppSpacing.medium),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(color: AppColors.primary),
                  ),
                  const SizedBox(height: AppSpacing.small),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  if (action != null) ...[
                    const SizedBox(height: AppSpacing.medium),
                    action,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _formatTimestamp(DateTime? value) {
    if (value == null) return 'Date and time unavailable';
    final local = value.toLocal();
    final date = MaterialLocalizations.of(context).formatMediumDate(local);
    final time = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
    );
    return '$date $time';
  }

  String _formatDateOnly(DateTime value) =>
      MaterialLocalizations.of(context).formatMediumDate(value);

  String _formatValue(dynamic value) {
    if (value == null) return '—';
    if (value is Timestamp) return _formatTimestamp(value.toDate());
    if (value is DateTime) return _formatTimestamp(value);
    return value.toString();
  }

  String _displayOrDash(String value) => value.isEmpty ? '—' : value;

  String _actionLabel(String action) =>
      action.trim().isEmpty ? 'Unknown action' : action.trim();

  StatusIndicatorType _actionType(String action) => switch (action.trim().toUpperCase()) {
    'CREATE' => StatusIndicatorType.success,
    'UPDATE' => StatusIndicatorType.info,
    'DELETE' => StatusIndicatorType.error,
    _ => StatusIndicatorType.warning,
  };

  Color _actionColor(String action) => switch (action.trim().toUpperCase()) {
    'CREATE' => AppColors.success,
    'UPDATE' => AppColors.accentBlue,
    'DELETE' => AppColors.error,
    _ => AppColors.secondary,
  };

  IconData _actionIcon(String action) => switch (action.trim().toUpperCase()) {
    'CREATE' => Icons.add_circle_outline,
    'UPDATE' => Icons.edit_outlined,
    'DELETE' => Icons.delete_outline,
    _ => Icons.history_outlined,
  };
}
