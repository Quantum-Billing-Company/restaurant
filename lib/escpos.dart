import 'dart:io';
import 'dart:typed_data';

import 'package:printing/printing.dart';

/// Direct printing to an ESC/POS thermal receipt printer on the network
/// (raw TCP, usually port 9100), as POS systems do: no print dialog, and the
/// cash drawer can open. The receipt PDF is rasterised to the printer's
/// width in dots (576 for 80 mm paper, 384 for 58 mm) so Arabic text, the
/// logo and the QR code print exactly as on screen.
class EscPos {
  EscPos._();

  static const _init = [0x1B, 0x40]; // ESC @
  static const _cut = [0x1D, 0x56, 0x42, 0x00]; // GS V B 0: feed and cut
  static const _drawer = [0x1B, 0x70, 0x00, 0x19, 0xFA]; // ESC p 0: pulse pin 2

  /// Prints every page of [pdf]; each page is cut after it.
  static Future<void> printPdf(Uint8List pdf,
      {required String host, int port = 9100, int dots = 576, bool openDrawer = false}) async {
    final out = BytesBuilder()..add(_init);
    await for (final page in Printing.raster(pdf, dpi: 203)) {
      final img = await page.toImage();
      final bytes = await img.toByteData();
      if (bytes == null) continue;
      out.add(raster(bytes.buffer.asUint8List(), page.width, page.height, dots));
      out.add(_cut);
    }
    if (openDrawer) out.add(_drawer);
    await send(host, port, out.toBytes());
  }

  /// A test page: a line of text and a cut.
  static Future<void> test(String host, int port) =>
      send(host, port, Uint8List.fromList([..._init, ...'Quantum Restaurant\n\n\n'.codeUnits, ..._cut]));

  static Future<void> send(String host, int port, Uint8List data) async {
    final s = await Socket.connect(host, port, timeout: const Duration(seconds: 5));
    try {
      s.add(data);
      await s.flush();
    } finally {
      await s.close();
    }
  }

  /// GS v 0 raster image commands for an RGBA image, scaled to [dots] wide
  /// and turned black and white. Sent in bands of 256 rows, which every
  /// printer accepts.
  static Uint8List raster(Uint8List rgba, int width, int height, int dots) {
    final scale = width / dots;
    final rows = (height / scale).floor();
    final bytesPerRow = (dots + 7) ~/ 8;
    final out = BytesBuilder();
    for (var band = 0; band < rows; band += 256) {
      final h = (rows - band).clamp(0, 256);
      out.add([0x1D, 0x76, 0x30, 0x00, bytesPerRow & 0xFF, bytesPerRow >> 8, h & 0xFF, h >> 8]);
      final data = Uint8List(bytesPerRow * h);
      for (var y = 0; y < h; y++) {
        final sy = ((band + y) * scale).floor().clamp(0, height - 1);
        for (var x = 0; x < dots; x++) {
          final sx = (x * scale).floor().clamp(0, width - 1);
          final i = (sy * width + sx) * 4;
          final a = rgba[i + 3];
          // Luminance on white paper; transparent counts as white.
          final lum = (0.299 * rgba[i] + 0.587 * rgba[i + 1] + 0.114 * rgba[i + 2]) * a / 255 + (255 - a);
          if (lum < 140) data[y * bytesPerRow + (x >> 3)] |= 0x80 >> (x & 7);
        }
      }
      out.add(data);
    }
    return out.toBytes();
  }
}
