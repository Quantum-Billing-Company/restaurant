import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:restaurant_manager/windows_data.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('wd'));
  tearDown(() => root.deleteSync(recursive: true));

  String mk(String dir, String name, String body) {
    final f = File(p.join(root.path, dir, name))..createSync(recursive: true);
    f.writeAsStringSync(body);
    return f.parent.path;
  }

  test('data folder is under APPDATA', () {
    expect(WindowsData.dir({'APPDATA': r'C:\Users\a\AppData\Roaming'}), endsWith('QuantumRestaurant'));
    expect(WindowsData.dir({'APPDATA': '/x'}), p.join('/x', 'QuantumRestaurant'));
  });

  test('copies the old database once, with its WAL file', () {
    final old = mk('app/.dart_tool/sqflite_common_ffi/databases', WindowsData.dbName, 'old');
    mk('app/.dart_tool/sqflite_common_ffi/databases', '${WindowsData.dbName}-wal', 'wal');
    final newDir = p.join(root.path, 'appdata');
    final db = WindowsData.prepare(newDir, [old]);
    expect(File(db).readAsStringSync(), 'old');
    expect(File('$db-wal').readAsStringSync(), 'wal');
    expect(File(p.join(old, WindowsData.dbName)).existsSync(), isTrue, reason: 'the old file is left in place');
  });

  test('never overwrites data already in the new folder', () {
    final old = mk('old', WindowsData.dbName, 'old');
    final newDir = mk('appdata', WindowsData.dbName, 'current');
    expect(File(WindowsData.prepare(newDir, [old])).readAsStringSync(), 'current');
  });

  test('starts empty when there is no old data', () {
    final newDir = p.join(root.path, 'fresh');
    final db = WindowsData.prepare(newDir, [p.join(root.path, 'nothing')]);
    expect(Directory(newDir).existsSync(), isTrue);
    expect(File(db).existsSync(), isFalse);
  });
}
