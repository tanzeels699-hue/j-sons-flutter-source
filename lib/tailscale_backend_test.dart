import 'package:flutter/material.dart';
import 'services/tailscale_native_service.dart';

void main() {
  runApp(const TailscaleBackendTest());
}

class TailscaleBackendTest extends StatelessWidget {
  const TailscaleBackendTest({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      home: TailscaleBackendTestScreen(),
    );
  }
}

class TailscaleBackendTestScreen extends StatefulWidget {
  const TailscaleBackendTestScreen({super.key});

  @override
  State<TailscaleBackendTestScreen> createState() =>
      _TailscaleBackendTestScreenState();
}

class _TailscaleBackendTestScreenState
    extends State<TailscaleBackendTestScreen> {
  final TailscaleNativeService _service = TailscaleNativeService();
  String _result = 'Ready';

  Future<void> _check() async {
    try {
      final status = await _service.getStatus();
      _show('Installed: ${status.installed}\nStatus: ${status.connectionStatus}');
    } catch (e) {
      _show('CHECK ERROR: $e');
    }
  }

  Future<void> _open() async {
    try {
      final success = await _service.openTailscale();
      _show('Open Tailscale result: $success');
    } catch (e) {
      _show('OPEN ERROR: $e');
    }
  }

  Future<void> _connect() async {
    try {
      final success = await _service.requestConnect();
      _show('Connect request result: $success');
    } catch (e) {
      _show('CONNECT ERROR: $e');
    }
  }

  void _show(String value) {
    if (!mounted) return;
    setState(() => _result = value);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Backend Test Only')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ElevatedButton(
              onPressed: _check,
              child: const Text('Check Installation'),
            ),
            ElevatedButton(
              onPressed: _open,
              child: const Text('Open Tailscale'),
            ),
            ElevatedButton(
              onPressed: _connect,
              child: const Text('Request Connection'),
            ),
            const SizedBox(height: 20),
            Text(_result),
          ],
        ),
      ),
    );
  }
}
