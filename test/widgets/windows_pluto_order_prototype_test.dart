import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/screens/windows_pluto_order_prototype.dart';
import 'package:pluto_grid/pluto_grid.dart';

void main() {
  testWidgets(
    'prototype shows order data and sends the untouched source map to details',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1400, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final order = <String, dynamic>{
        'id': 17,
        'firebaseId': 'firebase-order-17',
        'vendorName': 'Northwind Tailors',
        'orderNumber': 'ORD-17',
        'productName': 'Uniform',
        'quantity': 3,
        'price': 120,
        'paidAmount': 200,
        'totalAmount': 360,
        'pendingAmount': 160,
        'deliveryDate': '2026-12-20',
        'trialDate': '2026-12-18',
        'orderDate': '2026-12-01',
        'imagePath': r'C:\orders\uniform.jpg',
        'localImageServerId': 'image-17',
        'localImageServerExtension': '.jpg',
        'delivered': 1,
        'deliveredAt': 1796083200000,
        'deliveryLatitude': 12.34,
        'deliveryLongitude': 56.78,
        'syncStatus': 'synced',
      };
      Map<String, dynamic>? detailsOrder;

      await tester.pumpWidget(
        MaterialApp(
          home: WindowsPlutoOrderPrototype(
            orders: [order],
            onDetails: (value) => detailsOrder = value,
            onDeliveryChanged: (_) {},
            onEdit: (_) {},
            onDelete: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PlutoGrid), findsOneWidget);
      expect(find.text('ORD-17'), findsOneWidget);
      expect(find.text('Northwind Tailors'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('payment-status-Pending')),
        findsOneWidget,
      );
      expect(find.byTooltip('Details'), findsOneWidget);

      await tester.tap(find.byTooltip('Details'));
      expect(detailsOrder, isNotNull);
      expect(detailsOrder, equals(order));
      expect(detailsOrder!['localImageServerId'], 'image-17');
      expect(detailsOrder!['deliveredAt'], 1796083200000);
      expect(detailsOrder!['deliveryLatitude'], 12.34);
      expect(detailsOrder!['syncStatus'], 'synced');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('missing and null order values render without crashing', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: WindowsPlutoOrderPrototype(
          orders: [
            <String, dynamic>{'vendorName': null, 'pendingAmount': null},
          ],
          onDetails: (_) {},
          onDeliveryChanged: (_) {},
          onEdit: (_) {},
          onDelete: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PlutoGrid), findsOneWidget);
    expect(find.text('Unknown'), findsOneWidget);
    expect(find.byKey(const ValueKey('payment-status-Paid')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search and payment filters compose together', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final orders = [
      _order(vendor: 'Northwind', number: 'NW-1', pending: 10),
      _order(vendor: 'Northwind', number: 'NW-2', pending: 0),
      _order(vendor: 'Southwind', number: 'SW-1', pending: 10),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: WindowsPlutoOrderPrototype(
          orders: orders,
          onDetails: (_) {},
          onDeliveryChanged: (_) {},
          onEdit: (_) {},
          onDelete: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('prototype-search')),
      'North',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('prototype-payment-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pending').last);
    await tester.pumpAndSettle();

    expect(find.text('NW-1'), findsOneWidget);
    expect(find.text('NW-2'), findsNothing);
    expect(find.text('SW-1'), findsNothing);
    expect(find.text('1 orders'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Map<String, dynamic> _order({
  required String vendor,
  required String number,
  required num pending,
}) => {
  'vendorName': vendor,
  'orderNumber': number,
  'productName': 'Sample product',
  'quantity': 1,
  'price': 10,
  'paidAmount': 10 - pending,
  'totalAmount': 10,
  'pendingAmount': pending,
  'deliveryDate': '',
  'trialDate': '',
  'orderDate': '2026-12-01',
  'imagePath': '',
  'createdAt': 0,
  'updatedAt': 0,
};
