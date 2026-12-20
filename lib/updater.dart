import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

/// Windows updates from the GitHub releases of the app. Android and iOS are
/// updated through their stores, so this only runs on Windows.
///
/// The release job attaches `quantum-restaurant-setup.exe` (Inno Setup) and
/// `quantum-restaurant-windows.zip` to every release. An installed app (its
/// folder has the uninstaller) runs the new setup silently; a copy unzipped by
/// hand gets the zip unpacked over its folder. Either way a small PowerShell
/// script waits for the app to close first and opens it again after. The
/// database is in %APPDATA%\QuantumRestaurant, which neither touches.
class Updater {
  Updater._();

  static const repo = 'Quantum-Billing-Company/restaurant';
  static const releasesPage = 'https://github.com/$repo/releases/latest';
  static const _api = 'https://api.github.com/repos/$repo/releases/latest';
  static const zipName = 'quantum-restaurant-windows.zip';
  static const setupName = 'quantum-restaurant-setup.exe';

  static bool get supported => Platform.isWindows;

  /// True when [latest] (such as `v1.2.0`) is a later version than [current]
  /// (such as `1.1.3`). Build numbers after `+` and labels after `-` are ignored.
  static bool isNewer(String latest, String current) {
    List<int> parts(String v) {
      final core = v.trim().replaceFirst(RegExp('^[vV]'), '').split(RegExp('[+-]')).first;
      return [for (final s in core.split('.')) int.tryParse(s) ?? 0];
    }

    final a = parts(latest), b = parts(current);
    for (var i = 0; i < 3; i++) {
      final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
      if (x != y) return x > y;
    }
    return false;
  }

  /// The Windows downloads in a GitHub `releases/latest` answer, or null when
  /// the release has neither yet (its build may still be running).
  static Release? parse(Map<String, dynamic> json) {
    final tag = json['tag_name'] as String?;
    if (tag == null || json['draft'] == true || json['prerelease'] == true) return null;
    String? zip, setup;
    var size = 0, setupSize = 0;
    for (final a in (json['assets'] as List? ?? const [])) {
      if (a is! Map || a['browser_download_url'] is! String) continue;
      if (a['name'] == zipName) {
        zip = a['browser_download_url'] as String;
        size = (a['size'] as num?)?.toInt() ?? 0;
      } else if (a['name'] == setupName) {
        setup = a['browser_download_url'] as String;
        setupSize = (a['size'] as num?)?.toInt() ?? 0;
      }
    }
    if (zip == null && setup == null) return null;
    return Release(
      version: tag.replaceFirst(RegExp('^[vV]'), ''),
      zipUrl: zip,
      setupUrl: setup,
      notes: (json['body'] as String? ?? '').trim(),
      size: size,
      setupSize: setupSize,
    );
  }

  /// Whether the app in [dir] was installed by the setup (it left its uninstaller there).
  static bool installedIn(String dir) => File(p.join(dir, 'unins000.exe')).existsSync();

  /// The file to download for the app in [dir], or null when the release has none for it.
  static (String url, String name, int size)? pick(Release r, String dir) {
    if (installedIn(dir)) return r.setupUrl == null ? null : (r.setupUrl!, setupName, r.setupSize);
    return r.zipUrl == null ? null : (r.zipUrl!, zipName, r.size);
  }

  /// The newest release when it is later than [current], otherwise null.
  /// Throws when GitHub can't be reached.
  static Future<Release?> check(String current, {http.Client? client, String? appDir}) async {
    final c = client ?? http.Client();
    try {
      final r = await c.get(Uri.parse(_api), headers: {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'quantum-restaurant'
      }).timeout(const Duration(seconds: 15));
      if (r.statusCode == 404) return null; // no release published yet
      if (r.statusCode != 200) throw HttpException('GitHub answered ${r.statusCode}');
      final rel = parse(jsonDecode(r.body) as Map<String, dynamic>);
      final dir = appDir ?? p.dirname(Platform.resolvedExecutable);
      return rel != null && isNewer(rel.version, current) && pick(rel, dir) != null ? rel : null;
    } finally {
      if (client == null) c.close();
    }
  }

  /// Whether the app's folder can be written, so the zip can be unpacked over it.
  static bool canWrite(String dir) {
    try {
      final f = File(p.join(dir, '.update-test'));
      f.writeAsStringSync('x');
      f.deleteSync();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The PowerShell script that waits for the app to close, then either runs
  /// the setup silently (it reopens the app) or unpacks the zip over the
  /// app's folder and reopens it.
  static String script() => r'''
param([int]$AppPid, [string]$Package, [string]$Dir, [string]$Exe, [string]$WorkDir)
$ErrorActionPreference = 'Stop'
try { Wait-Process -Id $AppPid -Timeout 60 -ErrorAction SilentlyContinue } catch {}
Start-Sleep -Seconds 1
if ($Package.ToLower().EndsWith('.exe')) {
  Start-Process -FilePath $Package -ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/CLOSEAPPLICATIONS','/RELAUNCH' -Wait
  Remove-Item -LiteralPath $Package -Force -ErrorAction SilentlyContinue
  exit
}
$tmp = Join-Path $env:TEMP ('quantum-restaurant-update-' + [guid]::NewGuid())
try {
  Expand-Archive -LiteralPath $Package -DestinationPath $tmp -Force
  Copy-Item -Path (Join-Path $tmp '*') -Destination $Dir -Recurse -Force
} finally {
  Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $Package -Force -ErrorAction SilentlyContinue
}
Start-Process -FilePath $Exe -WorkingDirectory $WorkDir
''';

  /// Downloads the right file of [r], starts the script and returns; the
  /// caller then closes the app. [progress] gets 0 to 1 when the size is known.
  static Future<void> install(Release r, {void Function(double)? progress}) async {
    final exe = Platform.resolvedExecutable;
    final dir = p.dirname(exe);
    final file = pick(r, dir);
    if (file == null) throw const FileSystemException('This release has no file for this install');
    final tmp = await Directory.systemTemp.createTemp('quantum-restaurant-');
    final out = File(p.join(tmp.path, file.$2));
    final client = http.Client();
    try {
      final res = await client.send(http.Request('GET', Uri.parse(file.$1)));
      if (res.statusCode != 200) throw HttpException('Download failed (${res.statusCode})');
      final total = res.contentLength ?? file.$3;
      var got = 0;
      final sink = out.openWrite();
      await for (final chunk in res.stream) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) progress?.call(got / total);
      }
      await sink.close();
    } finally {
      client.close();
    }
    final ps1 = File(p.join(tmp.path, 'update.ps1'))..writeAsStringSync(script());
    await Process.start(
      'powershell.exe',
      [
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ps1.path, //
        '-AppPid', '$pid', '-Package', out.path, '-Dir', dir, '-Exe', exe, '-WorkDir', Directory.current.path,
      ],
      mode: ProcessStartMode.detached,
    );
  }
}

class Release {
  const Release(
      {required this.version, this.zipUrl, this.setupUrl, this.notes = '', this.size = 0, this.setupSize = 0});
  final String version;
  final String? zipUrl;
  final String? setupUrl;
  final String notes;
  final int size;
  final int setupSize;
}
