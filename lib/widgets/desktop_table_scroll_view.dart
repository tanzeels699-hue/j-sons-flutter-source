import 'package:flutter/material.dart';

import 'windows_app_scroll_behavior.dart';

class DesktopTableScrollView extends StatefulWidget {
  const DesktopTableScrollView({super.key, required this.child});

  final Widget child;

  @override
  State<DesktopTableScrollView> createState() => _DesktopTableScrollViewState();
}

class _DesktopTableScrollViewState extends State<DesktopTableScrollView> {
  final ScrollController _verticalController = ScrollController();
  final ScrollController _horizontalController = ScrollController();

  @override
  void dispose() {
    _verticalController.dispose();
    _horizontalController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (Theme.of(context).platform != TargetPlatform.windows) {
      return Scrollbar(
        controller: _verticalController,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: _verticalController,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: widget.child,
          ),
        ),
      );
    }

    return Focus(
      autofocus: true,
      skipTraversal: true,
      onKeyEvent: (_, event) =>
          handleWindowsPageScrollKey(_verticalController, event),
      child: ScrollConfiguration(
        behavior: MaterialScrollBehavior().copyWith(scrollbars: false),
        child: Scrollbar(
          key: const ValueKey('desktop-table-vertical-scrollbar'),
          controller: _verticalController,
          thumbVisibility: true,
          interactive: true,
          notificationPredicate: (notification) =>
              notification.metrics.axis == Axis.vertical,
          child: SingleChildScrollView(
            controller: _verticalController,
            child: Scrollbar(
              key: const ValueKey('desktop-table-horizontal-scrollbar'),
              controller: _horizontalController,
              thumbVisibility: true,
              interactive: true,
              notificationPredicate: (notification) =>
                  notification.metrics.axis == Axis.horizontal,
              child: SingleChildScrollView(
                controller: _horizontalController,
                scrollDirection: Axis.horizontal,
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
