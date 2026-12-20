import 'dart:io';

import 'package:path/path.dart' as p;

/// Where the Windows app keeps its database: `%APPDATA%\QuantumRestaurant`.
///
/// sqflite's FFI default is a folder under wherever the app was started from
/// (`.dart_tool\sqflite_common_ffi\databases`), which breaks when the app is
/// installed or started from a shortcut that starts elsewhere. A copy built by
/// hand that used that default has its file copied over once on the first
/// start. An existing file in the new folder is never overwritten.
///
/// The installer (installer/quantum-restaurant.iss) knows this folder too: it
/// never ships, replaces or deletes anything in it.
class WindowsData {
  WindowsData._();

  static const folder = 'QuantumRestaurant';
  static const dbName = 'quantum_restaurant.db';
  static const _parts = ['', '-wal', '-shm', '-journal'];

  /// The data folder for these environment variables.
  static String dir(Map<String, String> env) =>
      p.join(env['APPDATA'] ?? env['LOCALAPPDATA'] ?? env['USERPROFILE'] ?? Directory.current.path, folder);

  /// The folders an early build may have used: the working folder and the app's own folder.
  static List<String> oldDirs({String? cwd, String? exe}) => {
        for (final base in [cwd ?? Directory.current.path, p.dirname(exe ?? Platform.resolvedExecutable)])
          p.join(base, '.dart_tool', 'sqflite_common_ffi', 'databases'),
      }.toList();

  /// Makes sure [newDir] exists, copies an old database into it if it has none,
  /// and returns the database path. Old files are left where they were.
  static String prepare(String newDir, List<String> oldDirs) {
    Directory(newDir).createSync(recursive: true);
    final target = p.join(newDir, dbName);
    if (File(target).existsSync()) return target;
    for (final old in oldDirs) {
      final src = File(p.join(old, dbName));
      if (!src.existsSync() || p.equals(p.normalize(old), p.normalize(newDir))) continue;
      for (final s in _parts) {
        final f = File('${src.path}$s');
        if (f.existsSync()) f.copySync('$target$s');
      }
      break;
    }
    return target;
  }
}
