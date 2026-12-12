import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:pluto_grid/pluto_grid.dart';

import 'windows_pluto_order_prototype.dart';

/// Temporary, synthetic-data-only profile benchmark. Remove this screen and
/// [../benchmark_main.dart] after measurements are accepted.
class WindowsPlutoGridBenchmarkScreen extends StatefulWidget {
  const WindowsPlutoGridBenchmarkScreen({super.key});

  @override
  State<WindowsPlutoGridBenchmarkScreen> createState() =>
      _WindowsPlutoGridBenchmarkScreenState();
}

class _WindowsPlutoGridBenchmarkScreenState
    extends State<WindowsPlutoGridBenchmarkScreen> {
  static const _rowCounts = [50, 100, 500, 1000, 5000];
  static const _inputKinds = [
    'Vertical mouse wheel',
    'Precision touchpad',
    'Horizontal wheel',
    'Horizontal touchpad',
  ];
  static const _displayRefreshHz = 60.0;
  static const _captureDuration = Duration(seconds: 10);

  int _rowCount = 50;
  String _cellSet = 'Current prototype';
  String _inputKind = _inputKinds.first;
  late List<Map<String, dynamic>> _orders;
  late List<PlutoColumn> _simpleColumns;
  late List<PlutoRow> _simpleRows;
  final List<FrameTiming> _capturedFrames = [];
  int _wheelEvents = 0;
  int _panZoomUpdates = 0;
  double _wheelDx = 0;
  double _wheelDy = 0;
  double _panZoomDx = 0;
  double _panZoomDy = 0;
  Timer? _captureTimer;
  bool _capturing = false;
  bool _recordingFrames = false;
  String _lastResult = 'No capture recorded.';

  @override
  void initState() {
    super.initState();
    _replaceDataset(_rowCount);
    SchedulerBinding.instance.addTimingsCallback(_onFrameTimings);
  }

  @override
  void dispose() {
    _captureTimer?.cancel();
    SchedulerBinding.instance.removeTimingsCallback(_onFrameTimings);
    super.dispose();
  }

  void _replaceDataset(int count) {
    _orders = List.generate(count, (i) {
      final id = i + 1;
      final total = 100.0 + (id % 97) * 7.5;
      final paid = total;
      return <String, dynamic>{
        'id': id,
        'firebaseId': 'synthetic-$id',
        'vendorName': 'Synthetic Vendor ${id % 37}',
        'orderNumber': 'SYN-${id.toString().padLeft(5, '0')}',
        'productName': 'Synthetic product ${id % 19}',
        'quantity': (id % 8) + 1,
        'price': total / ((id % 8) + 1),
        'paidAmount': paid,
        'totalAmount': total,
        'pendingAmount': total - paid,
        'deliveryDate': '2026-12-20',
        'trialDate': '2026-12-18',
        'orderDate': '2026-12-01',
        'imagePath': '',
        'createdAt': 1796083200000,
        'updatedAt': 1796083200000,
        'delivered': id.isEven ? 1 : 0,
      };
    });
    _simpleColumns = [
      _column('Delivered', 'delivered', 110),
      _column('Date', 'orderDate', 130),
      _column('Vendor', 'vendorName', 180),
      _column('Order No.', 'orderNumber', 130),
      _column('Product', 'productName', 180),
      _column('Qty', 'quantity', 80),
      _column('Total', 'totalAmount', 120),
      _column('Paid', 'paidAmount', 120),
      _column('Pending', 'pendingAmount', 120),
      _column('Payment', 'paymentStatus', 120),
      _column('Actions', 'actions', 174),
    ];
    _simpleRows = _orders.map((order) {
      final paid = (order['pendingAmount'] as num) <= 0;
      return PlutoRow(
        cells: {
          'delivered': PlutoCell(value: order['delivered'] == 1 ? 'Yes' : 'No'),
          'orderDate': PlutoCell(value: order['orderDate']),
          'vendorName': PlutoCell(value: order['vendorName']),
          'orderNumber': PlutoCell(value: order['orderNumber']),
          'productName': PlutoCell(value: order['productName']),
          'quantity': PlutoCell(value: '${order['quantity']}'),
          'totalAmount': PlutoCell(value: '${order['totalAmount']}'),
          'paidAmount': PlutoCell(value: '${order['paidAmount']}'),
          'pendingAmount': PlutoCell(value: '${order['pendingAmount']}'),
          'paymentStatus': PlutoCell(value: paid ? 'Paid' : 'Pending'),
          'actions': PlutoCell(value: ''),
        },
      );
    }).toList(growable: false);
  }

  PlutoColumn _column(String title, String field, double width) => PlutoColumn(
    title: title,
    field: field,
    type: PlutoColumnType.text(),
    width: width,
    enableEditingMode: false,
    enableContextMenu: false,
    enableSorting: false,
  );

  void _onFrameTimings(List<FrameTiming> timings) {
    if (_recordingFrames) _capturedFrames.addAll(timings);
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (!_recordingFrames || event is! PointerScrollEvent) return;
    _wheelEvents++;
    _wheelDx += event.scrollDelta.dx;
    _wheelDy += event.scrollDelta.dy;
  }

  void _onPointerPanZoomUpdate(PointerPanZoomUpdateEvent event) {
    if (!_recordingFrames) return;
    _panZoomUpdates++;
    _panZoomDx += event.panDelta.dx;
    _panZoomDy += event.panDelta.dy;
  }

  void _startCapture() {
    _captureTimer?.cancel();
    _recordingFrames = false;
    setState(() {
      _capturing = true;
      _lastResult = 'Preparing the capture. Begin when the timer starts.';
    });
    _captureTimer = Timer(const Duration(milliseconds: 300), () {
      if (!mounted || !_capturing) return;
      _capturedFrames.clear();
      _wheelEvents = 0;
      _panZoomUpdates = 0;
      _wheelDx = 0;
      _wheelDy = 0;
      _panZoomDx = 0;
      _panZoomDy = 0;
      _recordingFrames = true;
      _captureTimer = Timer(_captureDuration, _finishCapture);
    });
  }

  void _finishCapture() {
    if (!_capturing) return;
    _recordingFrames = false;
    _capturing = false;
    final result = _summarize(_capturedFrames);
    final record = <String, Object?>{
      'rows': _rowCount,
      'cells': _cellSet,
      'input_label': _inputKind,
      'wheel_events': _wheelEvents,
      'wheel_delta_x': _wheelDx,
      'wheel_delta_y': _wheelDy,
      'pan_zoom_updates': _panZoomUpdates,
      'pan_zoom_delta_x': _panZoomDx,
      'pan_zoom_delta_y': _panZoomDy,
      'refresh_hz': _displayRefreshHz,
      'frame_count': result.frameCount,
      'avg_build_ms': result.avgBuildMs,
      'p99_build_ms': result.p99BuildMs,
      'avg_raster_ms': result.avgRasterMs,
      'p99_raster_ms': result.p99RasterMs,
      'avg_total_ms': result.avgTotalMs,
      'p99_total_ms': result.p99TotalMs,
      'janky_frames': result.jankyFrames,
      'jank_threshold_ms': 1000 / _displayRefreshHz,
    };
    final encoded = jsonEncode(record);
    debugPrint('PLUTO_BENCHMARK $encoded');
    setState(() {
      _lastResult = encoded;
    });
  }

  _FrameSummary _summarize(List<FrameTiming> timings) {
    double avg(Iterable<int> values) => values.isEmpty
        ? 0
        : values.reduce((a, b) => a + b) / values.length / 1000;
    double p99(Iterable<int> values) {
      final sorted = values.toList()..sort();
      if (sorted.isEmpty) return 0;
      final index = ((sorted.length * .99).ceil() - 1)
          .clamp(0, sorted.length - 1);
      return sorted[index] / 1000;
    }

    final build = timings.map((t) => t.buildDuration.inMicroseconds);
    final raster = timings.map((t) => t.rasterDuration.inMicroseconds);
    final total = timings.map((t) => t.totalSpan.inMicroseconds);
    const budgetUs = 1000000 / _displayRefreshHz;
    return _FrameSummary(
      frameCount: timings.length,
      avgBuildMs: avg(build),
      p99BuildMs: p99(build),
      avgRasterMs: avg(raster),
      p99RasterMs: p99(raster),
      avgTotalMs: avg(total),
      p99TotalMs: p99(total),
      jankyFrames: total.where((value) => value > budgetUs).length,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('PlutoGrid Profile Benchmark')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                DropdownButton<int>(
                  value: _rowCount,
                  items: _rowCounts
                      .map((n) => DropdownMenuItem(value: n, child: Text('$n rows')))
                      .toList(),
                  onChanged: _capturing
                      ? null
                      : (value) {
                          if (value == null) return;
                          setState(() {
                            _rowCount = value;
                            _replaceDataset(value);
                          });
                        },
                ),
                DropdownButton<String>(
                  value: _cellSet,
                  items: const [
                    DropdownMenuItem(
                      value: 'Current prototype',
                      child: Text('Current prototype cells'),
                    ),
                    DropdownMenuItem(
                      value: 'Simple baseline',
                      child: Text('Simple-cell baseline'),
                    ),
                  ],
                  onChanged: _capturing
                      ? null
                      : (value) => setState(() => _cellSet = value!),
                ),
                DropdownButton<String>(
                  value: _inputKind,
                  items: _inputKinds
                      .map((kind) => DropdownMenuItem(value: kind, child: Text(kind)))
                      .toList(),
                  onChanged: _capturing
                      ? null
                      : (value) => setState(() => _inputKind = value!),
                ),
                FilledButton(
                  onPressed: _capturing ? null : _startCapture,
                  child: Text(_capturing ? 'Capturing…' : 'Capture 10 seconds'),
                ),
                OutlinedButton(
                  onPressed: _capturing ? _finishCapture : null,
                  child: const Text('Stop capture'),
                ),
                const Text('Refresh: 60 Hz (verify current display mode)'),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: SelectableText(
              'Synthetic only • $_rowCount rows • $_cellSet • $_inputKind\n$_lastResult',
            ),
          ),
          const Divider(height: 8),
          Expanded(
            child: Listener(
              onPointerSignal: _onPointerSignal,
              onPointerPanZoomUpdate: _onPointerPanZoomUpdate,
              child: _cellSet == 'Current prototype'
                  ? WindowsPlutoOrderPrototype(
                    key: ValueKey('current-$_rowCount'),
                    orders: _orders,
                    readOnly: true,
                    onDetails: (_) {},
                    onDeliveryChanged: (_) {},
                    onEdit: (_) {},
                    onDelete: (_) {},
                  )
                : PlutoGrid(
                    key: ValueKey('simple-$_rowCount'),
                    columns: _simpleColumns,
                    rows: _simpleRows,
                    mode: PlutoGridMode.readOnly,
                    configuration: const PlutoGridConfiguration(
                      style: PlutoGridStyleConfig(
                        enableGridBorderShadow: false,
                      ),
                      columnSize: PlutoGridColumnSizeConfig(
                        autoSizeMode: PlutoAutoSizeMode.none,
                      ),
                    ),
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FrameSummary {
  const _FrameSummary({
    required this.frameCount,
    required this.avgBuildMs,
    required this.p99BuildMs,
    required this.avgRasterMs,
    required this.p99RasterMs,
    required this.avgTotalMs,
    required this.p99TotalMs,
    required this.jankyFrames,
  });

  final int frameCount;
  final double avgBuildMs;
  final double p99BuildMs;
  final double avgRasterMs;
  final double p99RasterMs;
  final double avgTotalMs;
  final double p99TotalMs;
  final int jankyFrames;
}
