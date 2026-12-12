import 'package:flutter/material.dart';

import 'screens/windows_pluto_grid_benchmark.dart';

void main() {
  runApp(const PlutoGridBenchmarkApp());
}

class PlutoGridBenchmarkApp extends StatelessWidget {
  const PlutoGridBenchmarkApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PlutoGrid Performance Benchmark',
      theme: ThemeData(colorSchemeSeed: const Color(0xFF315C85)),
      home: const WindowsPlutoGridBenchmarkScreen(),
    );
  }
}
