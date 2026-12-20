import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../app_state.dart';
import '../widgets.dart';

/// Whether the camera scanner works here. Windows has no camera support in
/// mobile_scanner, so its scan buttons are hidden; a USB scanner types into
/// the search or barcode field instead.
bool get hasCameraScan => kIsWeb || Platform.isAndroid || Platform.isIOS || Platform.isMacOS;

/// Opens the camera and returns the first barcode read, or null.
Future<String?> scanBarcode(BuildContext context) =>
    Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const ScannerScreen()));

class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key});

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  final _controller = MobileScannerController(detectionSpeed: DetectionSpeed.noDuplicates);
  bool _done = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: BlueBar(
        title: Text(tr('scan')),
        actions: [
          IconButton(icon: const Icon(Icons.flashlight_on_rounded), onPressed: () => _controller.toggleTorch()),
          IconButton(icon: const Icon(Icons.cameraswitch_rounded), onPressed: () => _controller.switchCamera()),
        ],
      ),
      body: Stack(children: [
        MobileScanner(
          controller: _controller,
          onDetect: (capture) {
            if (_done) return;
            for (final b in capture.barcodes) {
              final v = b.rawValue;
              if (v != null && v.isNotEmpty) {
                _done = true;
                Navigator.pop(context, v);
                return;
              }
            }
          },
        ),
        Center(
          child: Container(
            width: 260,
            height: 160,
            decoration: BoxDecoration(
              border: Border.all(color: Colors.white, width: 3),
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
      ]),
    );
  }
}
