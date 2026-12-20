import 'package:audioplayers/audioplayers.dart';

import 'app_state.dart';

/// Short feedback sounds: one when an item goes into the cart, a scanner
/// beep when a barcode finds a product. Both follow the Sounds setting.
class Sounds {
  Sounds._();
  // Made on first use, so nothing starts when sounds are off.
  static AudioPlayer? _add;
  static AudioPlayer? _scan;

  static Future<void> _play(AudioPlayer p, String file) async {
    if (!app.soundOn) return;
    try {
      await p.stop();
      await p.play(AssetSource('sounds/$file'));
    } catch (_) {
      // A missing audio device must never break a sale.
    }
  }

  static void add() {
    if (app.soundOn) _play(_add ??= AudioPlayer(), 'add.wav');
  }

  static void scan() {
    if (app.soundOn) _play(_scan ??= AudioPlayer(), 'scan.wav');
  }
}
