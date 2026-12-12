import 'package:flutter/material.dart';

abstract final class AppColors {
  static const Color primary = Color(0xFF17324D);
  static const Color secondary = Color(0xFF0F766E);
  static const Color accentBlue = Color(0xFF2563EB);
  static const Color accentPurple = Color(0xFF7C3AED);
  static const Color accentOrange = Color(0xFFEA580C);
  static const Color accentPink = Color(0xFFDB2777);
  static const Color accentIndigo = Color(0xFF4F46E5);
  static const Color accentCyan = Color(0xFF0891B2);
  static const Color background = Color(0xFFF4F7FA);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color textPrimary = Color(0xFF172B3A);
  static const Color textSecondary = Color(0xFF5B6B7A);
  static const Color success = Color(0xFF2E7D32);
  static const Color warning = Color(0xFFF9A825);
  static const Color error = Color(0xFFB3261E);
  static const Color divider = Color(0xFFE0E6EC);
  static const Color onPrimary = Color(0xFFFFFFFF);
  static const Color onSecondary = Color(0xFFFFFFFF);
  static const List<Color> accentPalette = [
    primary,
    secondary,
    accentBlue,
    accentPurple,
    accentOrange,
    accentPink,
    accentIndigo,
    accentCyan,
  ];
}

abstract final class AppSpacing {
  static const double xSmall = 4;
  static const double small = 8;
  static const double medium = 12;
  static const double large = 16;
  static const double xLarge = 24;
  static const double xxLarge = 32;
  static const double screenPadding = 16;
}

abstract final class AppRadii {
  static const double small = 8;
  static const double medium = 12;
  static const double large = 16;
  static const double pill = 999;
}

abstract final class AppElevation {
  static const double card = 1;
  static const double dialog = 6;
  static const double snackbar = 4;
}
