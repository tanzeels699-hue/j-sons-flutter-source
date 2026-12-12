import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class WindowsAppScrollBehavior extends MaterialScrollBehavior {
  const WindowsAppScrollBehavior();

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    final isVertical =
        details.direction == AxisDirection.down ||
        details.direction == AxisDirection.up;
    if (getPlatform(context) == TargetPlatform.windows && isVertical) {
      return Focus(
        autofocus: true,
        skipTraversal: true,
        onKeyEvent: (_, event) =>
            handleWindowsPageScrollKey(details.controller, event),
        child: Scrollbar(
          controller: details.controller,
          thumbVisibility: true,
          interactive: true,
          child: child,
        ),
      );
    }

    return super.buildScrollbar(context, child, details);
  }
}

KeyEventResult handleWindowsPageScrollKey(
  ScrollController? controller,
  KeyEvent event,
) {
  if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
    return KeyEventResult.ignored;
  }

  final direction = switch (event.logicalKey) {
    LogicalKeyboardKey.pageDown => 1.0,
    LogicalKeyboardKey.pageUp => -1.0,
    _ => null,
  };
  if (direction == null || controller == null || !controller.hasClients) {
    return KeyEventResult.ignored;
  }

  final position = controller.position;
  final target =
      (position.pixels + direction * position.viewportDimension * 0.8)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
  if (target != position.pixels) {
    unawaited(
      controller.animateTo(
        target,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      ),
    );
  }
  return KeyEventResult.handled;
}
