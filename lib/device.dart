import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Settings that belong to this device rather than to the shop: whether it
/// uses the restaurant's server, the server's address, and its own printer. They
/// are kept in a small file next to the app's data, never in the database,
/// so a phone connected to the restaurant's PC keeps its own printer and paper.
class Device {
  Device._();
  static Map<String, String> _v = {};
  static File? _file;

  /// Where the file is kept; set in tests and on Windows.
  static String? overrideDir;

  /// Keys stored here rather than in the shop's settings.
  static const keys = {
    'paper', 'auto_print', 'sound', 'lang', 'print_copies', 'print_here', //
    'printer_kind', 'printer_host', 'printer_port', 'printer_name', //
    'kitchen_kind', 'kitchen_host', 'kitchen_port', 'kitchen_name', 'kitchen_paper', 'print_tickets',
  };

  static Future<void> load() async {
    try {
      final dir = overrideDir ?? (await getApplicationSupportDirectory()).path;
      Directory(dir).createSync(recursive: true);
      _file = File(p.join(dir, 'device.json'));
      if (_file!.existsSync()) {
        _v = {
          for (final e in (jsonDecode(_file!.readAsStringSync()) as Map<String, dynamic>).entries) e.key: '${e.value}'
        };
      }
    } catch (e) {
      debugPrint('device settings: $e');
    }
  }

  static String get(String key, [String fallback = '']) => _v[key] ?? fallback;
  static bool has(String key) => _v.containsKey(key);

  static Future<void> set(String key, String value) async {
    _v[key] = value;
    try {
      await _file?.writeAsString(jsonEncode(_v));
    } catch (e) {
      debugPrint('device settings: $e');
    }
  }

  static Future<void> remove(String key) async {
    _v.remove(key);
    try {
      await _file?.writeAsString(jsonEncode(_v));
    } catch (_) {}
  }

  /// This device works on the shop server's data (a till or a phone in the shop).
  static bool get isClient => get('mode') == 'client' && serverUrl.isNotEmpty;

  /// e.g. http://192.168.1.20:8787
  static String get serverUrl => get('server_url');
  static String get serverToken => get('server_token');

  /// This device serves its data to the shop's other devices (a desktop).
  static bool get serving => get('serve') == '1';
  static int get port => int.tryParse(get('server_port')) ?? defaultPort;

  static const defaultPort = 8787;

  /// Whether this platform can run the restaurant server: a PC, or an
  /// Android tablet that stays on at the counter.
  static bool get canServe =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS || Platform.isAndroid);

  /// A device connected to the server prints on the server's printers
  /// (the till and the kitchen), unless it has printers of its own.
  static bool get printsOnServer => isClient && get('print_here') != '1';
}
