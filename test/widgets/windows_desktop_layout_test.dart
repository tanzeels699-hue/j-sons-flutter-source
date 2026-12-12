import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/main.dart'
    show DashboardScreen, EditOrderScreen, GlassMenuCard;
import 'package:flutter_application_1/widgets/desktop_table_scroll_view.dart';
import 'package:flutter_application_1/widgets/windows_app_scroll_behavior.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('wide tables support wheel and trackpad scrolling', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 500);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.windows),
        home: Scaffold(
          body: DesktopTableScrollView(
            child: DataTable(
              columns: List.generate(
                12,
                (index) => DataColumn(label: Text('Column $index')),
              ),
              rows: List.generate(
                40,
                (row) => DataRow(
                  cells: List.generate(
                    12,
                    (column) => DataCell(Text('Cell $row-$column')),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final scrollables = tester.stateList<ScrollableState>(
      find.byType(Scrollable),
    );
    final vertical = scrollables.singleWhere(
      (state) => state.position.axisDirection == AxisDirection.down,
    );
    final horizontal = scrollables.singleWhere(
      (state) => state.position.axisDirection == AxisDirection.right,
    );
    final verticalScrollbar = tester.widget<Scrollbar>(
      find.byKey(const ValueKey('desktop-table-vertical-scrollbar')),
    );
    final horizontalScrollbar = tester.widget<Scrollbar>(
      find.byKey(const ValueKey('desktop-table-horizontal-scrollbar')),
    );

    expect(verticalScrollbar.interactive, isTrue);
    expect(verticalScrollbar.thumbVisibility, isTrue);
    expect(horizontalScrollbar.interactive, isTrue);
    expect(horizontalScrollbar.thumbVisibility, isTrue);

    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    tester.binding.handlePointerEvent(mouse.hover(const Offset(400, 200)));
    tester.binding.handlePointerEvent(mouse.scroll(const Offset(0, 180)));
    await tester.pump();
    expect(vertical.position.pixels, greaterThan(0));

    final horizontalMouse = TestPointer(2, PointerDeviceKind.mouse);
    tester.binding.handlePointerEvent(
      horizontalMouse.hover(const Offset(400, 250)),
    );
    tester.binding.handlePointerEvent(
      horizontalMouse.scroll(const Offset(180, 0)),
    );
    await tester.pump();
    expect(horizontal.position.pixels, greaterThan(0));

    final verticalScrollbarRect = tester.getRect(
      find.byKey(const ValueKey('desktop-table-vertical-scrollbar')),
    );
    final beforeScrollbarDrag = vertical.position.pixels;
    await tester.dragFrom(
      Offset(verticalScrollbarRect.right - 2, verticalScrollbarRect.top + 100),
      const Offset(0, 120),
    );
    await tester.pumpAndSettle();
    expect(vertical.position.pixels, isNot(beforeScrollbarDrag));

    final beforeTrackpad = vertical.position.pixels;
    await tester.trackpadFling(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -180),
      1200,
      initialOffsetDelay: Duration.zero,
    );
    await tester.pumpAndSettle();
    expect(vertical.position.pixels, greaterThan(beforeTrackpad));
    expect(tester.takeException(), isNull);

    final beforePageDown = vertical.position.pixels;
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(vertical.position.pixels, greaterThan(beforePageDown));

    final beforePageUp = vertical.position.pixels;
    await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
    await tester.pumpAndSettle();
    expect(vertical.position.pixels, lessThan(beforePageUp));
  });

  testWidgets(
    'Windows app keeps scrollbars visible and supports trackpad and page keys',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 500);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.windows),
          scrollBehavior: const WindowsAppScrollBehavior(),
          home: Scaffold(
            body: ListView(
              controller: controller,
              children: [
                const SizedBox(height: 100, child: TextField()),
                ...List.generate(
                  30,
                  (index) => SizedBox(
                    height: 100,
                    child: Text('Save Order section $index'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      final scrollbar = tester.widget<Scrollbar>(find.byType(Scrollbar));
      expect(scrollbar.thumbVisibility, isTrue);
      expect(scrollbar.interactive, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(0));

      final beforeTrackpad = controller.offset;
      await tester.trackpadFling(
        find.byType(ListView),
        const Offset(0, -180),
        1200,
        initialOffsetDelay: Duration.zero,
      );
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(beforeTrackpad));

      final beforePageUp = controller.offset;
      await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
      await tester.pumpAndSettle();
      expect(controller.offset, lessThan(beforePageUp));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('app scroll behavior preserves Android scrollbar behavior', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        scrollBehavior: const WindowsAppScrollBehavior(),
        home: Scaffold(
          body: ListView(
            children: List.generate(
              20,
              (index) => SizedBox(height: 80, child: Text('Row $index')),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(Scrollbar), findsNothing);
  });

  testWidgets('non-Windows table keeps the existing vertical scrollbar', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        home: Scaffold(
          body: DesktopTableScrollView(
            child: DataTable(
              columns: const [DataColumn(label: Text('Order'))],
              rows: const [
                DataRow(cells: [DataCell(Text('ORD-1'))]),
                DataRow(cells: [DataCell(Text('ORD-2'))]),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.byType(Scrollbar), findsOneWidget);
    expect(
      find.byKey(const ValueKey('desktop-table-horizontal-scrollbar')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('dashboard remains scrollable at common window sizes', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final size in [
      const Size(360, 640),
      const Size(800, 600),
      const Size(1280, 720),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.windows),
          home: const DashboardScreen(),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Viewport: $size');

      await tester.scrollUntilVisible(
        find.text('Configure Image Server'),
        240,
        scrollable: find
            .descendant(
              of: find.byType(DashboardScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('Configure Image Server'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('dashboard menu cards respond to keyboard activation', (
    tester,
  ) async {
    var activationCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.windows),
        home: Scaffold(
          body: GlassMenuCard(
            icon: Icons.receipt_long,
            title: 'Order Database',
            accentColor: Colors.blue,
            onTap: () => activationCount++,
          ),
        ),
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(activationCount, 1);
  });

  testWidgets('edit order form fits and scrolls at common window sizes', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const order = <String, dynamic>{
      'vendorName': 'Northwind Supplies',
      'orderNumber': 'ORD-1024',
      'productName': 'Sample product',
      'quantity': 4,
      'price': 25.0,
      'paidAmount': 50.0,
      'totalAmount': 100.0,
      'pendingAmount': 50.0,
    };

    for (final size in [
      const Size(360, 640),
      const Size(800, 600),
      const Size(1280, 720),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.windows),
          home: const EditOrderScreen(order: order),
        ),
      );
      await tester.pumpAndSettle();
      final renderException = tester.takeException();
      expect(renderException, isNull, reason: 'Viewport: $size');

      await tester.scrollUntilVisible(
        find.text('Update Order'),
        240,
        scrollable: find
            .descendant(
              of: find.byType(EditOrderScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('Update Order'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
}
