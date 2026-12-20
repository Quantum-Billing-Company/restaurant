import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// Desktop "Save as": asks where to save [bytes] as [name] and returns the
/// chosen path, or null if the user cancelled. The file is written here too
/// when the picker didn't write it.
Future<String?> saveBytesAs(String name, Uint8List bytes) async {
  // file_picker returns a String path in older versions and a Uri in newer ones.
  final Object? picked = await FilePicker.saveFile(fileName: name, bytes: bytes);
  final path = switch (picked) {
    Uri u => u.toFilePath(),
    String s => s,
    _ => null,
  };
  if (path == null || path.isEmpty) return null;
  final f = File(path);
  if (!f.existsSync() || f.lengthSync() != bytes.length) await f.writeAsBytes(bytes);
  return path;
}
