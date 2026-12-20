import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../app_state.dart';
import '../update_check.dart' show navKey;

/// Shows a paper before it is printed or shared: every page, zoomable, with
/// Print and Share in the toolbar. Used for every printout in the app.
class PdfPreviewScreen extends StatelessWidget {
  const PdfPreviewScreen({super.key, required this.bytes, required this.name, required this.title, this.format});

  final Uint8List bytes;

  /// File name without .pdf, used when printing or sharing.
  final String name;
  final String title;
  final PdfPageFormat? format;

  @override
  Widget build(BuildContext context) {
    final f = format ?? PdfPageFormat.a4;
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        backgroundColor: Theme.of(context).colorScheme.primary,
        foregroundColor: Colors.white,
      ),
      body: PdfPreview(
        build: (_) async => bytes,
        initialPageFormat: f,
        pageFormats: {'': f},
        pdfFileName: '$name.pdf',
        canChangePageFormat: false,
        canChangeOrientation: false,
        canDebug: false,
        allowPrinting: true,
        allowSharing: true,
        maxPageWidth: f.width > 400 ? 820 : 420,
      ),
    );
  }
}

/// Opens [bytes] in the preview screen.
Future<void> previewPdf(Uint8List bytes, String name, {String? title, PdfPageFormat? format}) async {
  final nav = navKey.currentState;
  if (nav == null) {
    await Printing.layoutPdf(onLayout: (_) async => bytes, name: name, format: format ?? PdfPageFormat.a4);
    return;
  }
  await nav.push(MaterialPageRoute(
    builder: (_) => PdfPreviewScreen(bytes: bytes, name: name, title: title ?? tr('preview'), format: format),
  ));
}
