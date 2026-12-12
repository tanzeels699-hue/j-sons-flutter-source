import 'package:flutter/material.dart';

import '../utils/constants.dart';

enum StatusIndicatorType { success, warning, error, info }

class StatusIndicator extends StatelessWidget {
  const StatusIndicator({
    required this.label,
    required this.type,
    super.key,
  });

  final String label;
  final StatusIndicatorType type;

  Color get _color => switch (type) {
    StatusIndicatorType.success => AppColors.success,
    StatusIndicatorType.warning => AppColors.warning,
    StatusIndicatorType.error => AppColors.error,
    StatusIndicatorType.info => AppColors.secondary,
  };

  IconData get _icon => switch (type) {
    StatusIndicatorType.success => Icons.check_circle_outline,
    StatusIndicatorType.warning => Icons.warning_amber_rounded,
    StatusIndicatorType.error => Icons.error_outline,
    StatusIndicatorType.info => Icons.info_outline,
  };

  @override
  Widget build(BuildContext context) {
    final color = _color;

    return Semantics(
      label: label,
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.medium,
            vertical: AppSpacing.small,
          ),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(AppRadii.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_icon, size: 16, color: color),
              const SizedBox(width: AppSpacing.small),
              Flexible(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
