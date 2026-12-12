import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/models/audit_history_record.dart';
import 'package:flutter_application_1/screens/audit_history_screen.dart';
import 'package:pluto_grid/pluto_grid.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('shows loading and empty history states', (tester) async {
    final controller = StreamController<List<AuditHistoryRecord>>.broadcast();
    addTearDown(controller.close);
    await _pumpScreen(
      tester,
      platform: TargetPlatform.android,
      stream: controller.stream,
      size: const Size(390, 844),
    );

    expect(find.text('Loading audit history...'), findsOneWidget);
    controller.add(const []);
    await tester.pumpAndSettle();
    expect(find.text('No history found'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows a friendly error state and refresh action', (tester) async {
    await _pumpScreen(
      tester,
      platform: TargetPlatform.android,
      stream: Stream<List<AuditHistoryRecord>>.error(StateError('private detail')),
      size: const Size(390, 844),
    );
    await tester.pumpAndSettle();

    expect(find.text('Unable to load audit history'), findsOneWidget);
    expect(find.text('Check your connection and try refreshing.'), findsOneWidget);
    expect(find.text('private detail'), findsNothing);
    expect(find.byTooltip('Refresh audit history'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Windows uses PlutoGrid and combines local search/action filters', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1700, 1000);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pumpScreen(
      tester,
      platform: TargetPlatform.windows,
      stream: Stream.value(_records),
      size: const Size(1700, 1000),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PlutoGrid), findsOneWidget);
    expect(find.text('3 records'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('audit-search')), 'North');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('audit-action-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CREATE').last);
    await tester.pumpAndSettle();

    expect(find.text('Showing 1 of 3 records'), findsOneWidget);
    expect(find.text('NW-1'), findsOneWidget);
    expect(find.text('NW-2'), findsNothing);
    expect(find.text('SW-3'), findsNothing);

    await tester.tap(find.text('NW-1'));
    await tester.pumpAndSettle();
    final viewSelected = find.widgetWithText(OutlinedButton, 'View selected');
    expect(tester.widget<OutlinedButton>(viewSelected).onPressed, isNotNull);
    await tester.tap(viewSelected);
    await tester.pumpAndSettle();
    expect(find.text('Firebase order ID'), findsOneWidget);
    expect(find.text('firebase-NW-1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Android keeps responsive cards with expandable details', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pumpScreen(
      tester,
      platform: TargetPlatform.android,
      stream: Stream.value(_records),
      size: const Size(390, 844),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('audit-android-cards')), findsOneWidget);
    expect(find.byType(PlutoGrid), findsNothing);
    expect(find.text('3 records'), findsOneWidget);
    expect(find.text('Order NW-1'), findsOneWidget);
    await tester.tap(find.text('Order NW-1'));
    await tester.pumpAndSettle();
    expect(find.text('Record ID'), findsOneWidget);
    expect(find.text('Firebase order ID'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Android tablet width still uses cards, not the Windows grid', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pumpScreen(
      tester,
      platform: TargetPlatform.android,
      stream: Stream.value(_records),
      size: const Size(1200, 900),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('audit-android-cards')), findsOneWidget);
    expect(find.byType(PlutoGrid), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty filter results can be cleared', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pumpScreen(
      tester,
      platform: TargetPlatform.android,
      stream: Stream.value(_records),
      size: const Size(390, 844),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('audit-search')), 'missing');
    await tester.pumpAndSettle();

    expect(find.text('No matching records'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('audit-clear-filters')));
    await tester.pumpAndSettle();
    expect(find.text('3 records'), findsOneWidget);
    expect(find.text('No matching records'), findsNothing);
  });
}

Future<void> _pumpScreen(
  WidgetTester tester, {
  required TargetPlatform platform,
  required Stream<List<AuditHistoryRecord>> stream,
  required Size size,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: platform),
      home: AuditHistoryScreen(recordsStream: stream),
    ),
  );
  await tester.pump();
}

final _records = [
  _record(
    id: 'create-nw-1',
    action: 'CREATE',
    order: 'NW-1',
    vendor: 'Northwind Tailors',
    product: 'Uniform',
    date: DateTime(2025, 4, 7, 9),
  ),
  _record(
    id: 'update-nw-2',
    action: 'UPDATE',
    order: 'NW-2',
    vendor: 'Northwind Tailors',
    product: 'Jacket',
    date: DateTime(2025, 4, 7, 16),
  ),
  _record(
    id: 'delete-sw-3',
    action: 'DELETE',
    order: 'SW-3',
    vendor: 'Southwind Tailors',
    product: 'Trousers',
    date: DateTime(2025, 4, 8, 10),
  ),
];

AuditHistoryRecord _record({
  required String id,
  required String action,
  required String order,
  required String vendor,
  required String product,
  required DateTime date,
}) => AuditHistoryRecord.fromFirestore(
  documentId: id,
  document: {
    'action': action,
    'firebaseId': 'firebase-$order',
    'timestamp': date.millisecondsSinceEpoch,
    'data': {
      'orderNumber': order,
      'vendorName': vendor,
      'productName': product,
      'quantity': 2,
      'totalAmount': 240,
      'paidAmount': 100,
      'pendingAmount': 140,
    },
  },
);
