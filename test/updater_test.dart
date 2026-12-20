import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:restaurant_manager/updater.dart';

Map<String, dynamic> _release(String tag, {List<String> files = const [Updater.zipName], bool draft = false}) => {
      'tag_name': tag,
      'draft': draft,
      'prerelease': false,
      'body': 'Notes',
      'assets': [
        for (final f in files)
          {'name': f, 'size': 1234, 'browser_download_url': 'https://github.com/x/releases/download/$tag/$f'}
      ],
    };

void main() {
  test('compares versions by number', () {
    expect(Updater.isNewer('v1.0.1', '1.0.0'), isTrue);
    expect(Updater.isNewer('v1.10.0', '1.9.9'), isTrue);
    expect(Updater.isNewer('2.0', '1.9.9+40'), isTrue);
    expect(Updater.isNewer('v1.0.0', '1.0.0'), isFalse);
    expect(Updater.isNewer('v1.0.0', '1.0.1'), isFalse);
    expect(Updater.isNewer('V1.2.0-beta', '1.1.0'), isTrue);
  });

  test('takes the Windows files from a release', () {
    final r = Updater.parse(_release('v1.2.0', files: ['quantum-restaurant.apk', Updater.zipName, Updater.setupName]))!;
    expect(r.version, '1.2.0');
    expect(r.zipUrl, endsWith('/v1.2.0/${Updater.zipName}'));
    expect(r.setupUrl, endsWith('/v1.2.0/${Updater.setupName}'));
    expect(r.size, 1234);
    // Before its build has attached the files, and drafts, are not offered.
    expect(Updater.parse(_release('v1.2.0', files: ['quantum-restaurant.apk'])), isNull);
    expect(Updater.parse(_release('v1.2.0', draft: true)), isNull);
  });

  test('an installed app gets the setup, an unzipped one the zip', () {
    final dir = Directory.systemTemp.createTempSync('app');
    addTearDown(() => dir.deleteSync(recursive: true));
    final both = Updater.parse(_release('v2.0.0', files: [Updater.zipName, Updater.setupName]))!;
    final zipOnly = Updater.parse(_release('v2.0.0'))!;
    expect(Updater.pick(both, dir.path)!.$2, Updater.zipName);
    File('${dir.path}/unins000.exe').writeAsStringSync('');
    expect(Updater.pick(both, dir.path)!.$2, Updater.setupName);
    expect(Updater.pick(zipOnly, dir.path), isNull, reason: 'an installed app is never unzipped over');
  });

  test('offers only a newer release', () async {
    http.Client client(int code, Object body) => MockClient((req) async {
          expect(req.url.toString(), contains('Quantum-Billing-Company/restaurant/releases/latest'));
          return http.Response(jsonEncode(body), code);
        });
    expect((await Updater.check('1.0.0', client: client(200, _release('v1.1.0'))))?.version, '1.1.0');
    expect(await Updater.check('1.1.0', client: client(200, _release('v1.1.0'))), isNull);
    expect(await Updater.check('1.0.0', client: client(404, {'message': 'Not Found'})), isNull);
    expect(() => Updater.check('1.0.0', client: client(500, {})), throwsA(anything));
  });

  test('the update script waits, unpacks over the app folder and reopens it', () {
    final s = Updater.script();
    expect(s, contains('Wait-Process -Id \$AppPid'));
    expect(s, contains("'/VERYSILENT'"));
    expect(s, contains("'/RELAUNCH'"));
    expect(s, contains('Expand-Archive'));
    expect(s, contains('Copy-Item'));
    expect(s, contains('Start-Process -FilePath \$Exe -WorkingDirectory \$WorkDir'));
  });
}
