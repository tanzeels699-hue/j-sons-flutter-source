import 'package:flutter/material.dart';
import 'package:pluto_grid/pluto_grid.dart';

import '../models/order_model.dart';

/// An isolated Windows-only grid prototype. It adapts existing order maps for
/// display while retaining each complete source map for existing workflows.
class WindowsPlutoOrderPrototype extends StatefulWidget {
  const WindowsPlutoOrderPrototype({
    super.key,
    required this.orders,
    required this.onDetails,
    required this.onDeliveryChanged,
    required this.onEdit,
    required this.onDelete,
    this.readOnly = false,
    this.title = 'Windows PlutoGrid Prototype',
    this.showCloseButton = true,
  });

  final List<Map<String, dynamic>> orders;
  final ValueChanged<Map<String, dynamic>> onDetails;
  final ValueChanged<Map<String, dynamic>> onDeliveryChanged;
  final ValueChanged<Map<String, dynamic>> onEdit;
  final ValueChanged<Map<String, dynamic>> onDelete;
  final bool readOnly;
  final String title;
  final bool showCloseButton;

  @override
  State<WindowsPlutoOrderPrototype> createState() =>
      _WindowsPlutoOrderPrototypeState();
}

class _WindowsPlutoOrderPrototypeState
    extends State<WindowsPlutoOrderPrototype> {
  late final List<PlutoColumn> _columns;
  late List<PlutoRow> _rows;
  String _search = '';
  String _paymentFilter = 'All';

  @override
  void initState() {
    super.initState();
    _columns = _buildColumns();
    _rows = _buildRows(widget.orders);
  }

  @override
  void didUpdateWidget(covariant WindowsPlutoOrderPrototype oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.orders, widget.orders)) {
      _rows = _buildRows(widget.orders);
    }
  }

  List<PlutoColumn> _buildColumns() => [
    PlutoColumn(
      title: 'Delivered',
      field: 'delivered',
      type: PlutoColumnType.text(),
      width: 110,
      enableSorting: false,
      enableContextMenu: false,
      renderer: (context) {
        final order = _sourceOrder(context.row);
        final delivered = _isDelivered(order['delivered']);
        return Center(
          child: Checkbox(
            value: delivered,
            onChanged: widget.readOnly
                ? null
                : (_) => widget.onDeliveryChanged(order),
          ),
        );
      },
    ),
    _textColumn('Date', 'orderDate', 130),
    _textColumn('Vendor', 'vendorName', 180),
    _textColumn('Order No.', 'orderNumber', 130),
    _textColumn('Product', 'productName', 180),
    _textColumn('Qty', 'quantity', 80, align: PlutoColumnTextAlign.right),
    _textColumn('Total', 'totalAmount', 120, align: PlutoColumnTextAlign.right),
    _textColumn('Paid', 'paidAmount', 120, align: PlutoColumnTextAlign.right),
    _textColumn(
      'Pending',
      'pendingAmount',
      120,
      align: PlutoColumnTextAlign.right,
    ),
    PlutoColumn(
      title: 'Payment',
      field: 'paymentStatus',
      type: PlutoColumnType.text(),
      width: 120,
      enableSorting: true,
      enableContextMenu: false,
      renderer: (context) {
        final paid = context.cell.value == 'Paid';
        return Center(
          child: Chip(
            label: Text(
              context.cell.value.toString(),
              key: ValueKey('payment-status-${context.cell.value}'),
            ),
            visualDensity: VisualDensity.compact,
            backgroundColor: paid
                ? const Color(0xFFE8F5E9)
                : const Color(0xFFFFF3E0),
          ),
        );
      },
    ),
    PlutoColumn(
      title: 'Actions',
      field: 'actions',
      type: PlutoColumnType.text(),
      width: 174,
      enableSorting: false,
      enableContextMenu: false,
      renderer: (context) {
        final order = _sourceOrder(context.row);
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: 'Details',
              onPressed: () => widget.onDetails(order),
              icon: const Icon(Icons.info_outline),
            ),
            IconButton(
              tooltip: 'Edit order',
              onPressed: widget.readOnly ? null : () => widget.onEdit(order),
              icon: const Icon(Icons.edit_outlined),
            ),
            IconButton(
              tooltip: 'Delete order',
              onPressed: widget.readOnly ? null : () => widget.onDelete(order),
              color: Colors.red,
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        );
      },
    ),
  ];

  PlutoColumn _textColumn(
    String title,
    String field,
    double width, {
    PlutoColumnTextAlign align = PlutoColumnTextAlign.start,
  }) => PlutoColumn(
    title: title,
    field: field,
    type: PlutoColumnType.text(),
    width: width,
    textAlign: align,
    enableEditingMode: false,
  );

  List<PlutoRow> _buildRows(List<Map<String, dynamic>> orders) => orders
      .map((source) {
        final model = OrderModel.fromMap(source);
        final order = Map<String, dynamic>.from(source);
        final date = model.orderDate == null
            ? 'Unknown'
            : DateTime.fromMillisecondsSinceEpoch(
                model.orderDate!,
              ).toString().split(' ').first;
        final delivered = _isDelivered(order['delivered']);
        return PlutoRow(
          cells: {
            'delivered': PlutoCell(
              value: delivered ? 'Delivered' : 'Not delivered',
            ),
            'orderDate': PlutoCell(value: date),
            'vendorName': PlutoCell(value: model.vendorName),
            'orderNumber': PlutoCell(value: model.orderNumber),
            'productName': PlutoCell(value: model.productName),
            'quantity': PlutoCell(value: _displayNumber(model.quantity)),
            'totalAmount': PlutoCell(value: _displayNumber(model.totalAmount)),
            'paidAmount': PlutoCell(value: _displayNumber(model.paidAmount)),
            'pendingAmount': PlutoCell(
              value: _displayNumber(model.pendingAmount),
            ),
            'paymentStatus': PlutoCell(
              value: model.pendingAmount > 0 ? 'Pending' : 'Paid',
            ),
            'actions': PlutoCell(value: ''),
            '_sourceOrder': PlutoCell(value: order),
          },
        );
      })
      .where((row) {
        final order = _sourceOrder(row);
        final query = _search.trim().toLowerCase();
        final matchesSearch =
            query.isEmpty ||
            [
              order['vendorName'],
              order['orderNumber'],
              order['productName'],
            ].any(
              (value) =>
                  value?.toString().toLowerCase().contains(query) ?? false,
            );
        final pending = _toDouble(order['pendingAmount']);
        final matchesPayment =
            _paymentFilter == 'All' ||
            (_paymentFilter == 'Pending' ? pending > 0 : pending <= 0);
        return matchesSearch && matchesPayment;
      })
      .toList();

  static Map<String, dynamic> _sourceOrder(PlutoRow row) =>
      Map<String, dynamic>.from(row.cells['_sourceOrder']!.value as Map);

  static bool _isDelivered(dynamic value) => value == true || value == 1;

  static double _toDouble(dynamic value) => value is num
      ? value.toDouble()
      : double.tryParse(value?.toString() ?? '') ?? 0;

  static String _displayNumber(num value) =>
      value % 1 == 0 ? value.toInt().toString() : value.toString();

  void _applyFilters() => setState(() => _rows = _buildRows(widget.orders));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: widget.showCloseButton
            ? [
                IconButton(
                  tooltip: 'Close prototype',
                  onPressed: () => Navigator.maybePop(context),
                  icon: const Icon(Icons.close),
                ),
              ]
            : null,
      ),
      body: Container(
        color: const Color(0xFFFFF8E7),
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    key: const ValueKey('prototype-search'),
                    decoration: const InputDecoration(
                      labelText: 'Search vendor, order or product',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (value) {
                      _search = value;
                      _applyFilters();
                    },
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 210,
                  child: DropdownButtonFormField<String>(
                    isExpanded: true,
                    key: const ValueKey('prototype-payment-filter'),
                    initialValue: _paymentFilter,
                    decoration: const InputDecoration(
                      labelText: 'Payment status',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'All',
                        child: Text('All payments'),
                      ),
                      DropdownMenuItem(
                        value: 'Pending',
                        child: Text('Pending'),
                      ),
                      DropdownMenuItem(value: 'Paid', child: Text('Paid')),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      _paymentFilter = value;
                      _applyFilters();
                    },
                  ),
                ),
                const SizedBox(width: 16),
                Text('${_rows.length} orders'),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _rows.isEmpty
                  ? const Center(child: Text('No orders match these filters.'))
                  : PlutoGrid(
                      key: ValueKey('$_search|$_paymentFilter'),
                      columns: _columns,
                      rows: _rows,
                      mode: PlutoGridMode.readOnly,
                      onSelected: (event) {
                        final row = event.row;
                        if (row != null) widget.onDetails(_sourceOrder(row));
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
            ),
          ],
        ),
      ),
    );
  }
}
