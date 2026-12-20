import 'dart:io';

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_state.dart';
import 'updater.dart';
import 'widgets.dart';

/// Lets the start-up update check show its dialog over whatever screen is open.
final navKey = GlobalKey<NavigatorState>();

/// The installed version, such as 1.7.0.
Future<String> appVersion() async {
  try {
    return (await PackageInfo.fromPlatform()).version;
  } catch (_) {
    return '';
  }
}

/// Looks for a newer Windows release. With [quiet] (the start-up check) it
/// says nothing when there is no update, GitHub can't be reached, or the user
/// skipped that version.
Future<void> checkForUpdates(BuildContext context, {bool quiet = false}) async {
  if (!Updater.supported) return;
  final current = await appVersion();
  Release? r;
  try {
    r = await Updater.check(current);
  } catch (_) {
    if (!quiet && context.mounted) toast(context, tr('update_offline'));
    return;
  }
  if (!context.mounted) return;
  if (r == null) {
    if (!quiet) toast(context, tr('up_to_date'));
    return;
  }
  if (quiet && app.get('skip_update') == r.version) return;
  final rel = r;
  final go = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(tr('update_available').replaceAll('{v}', rel.version)),
      content: Text(tr('update_hint')),
      actions: [
        if (quiet) TextButton(onPressed: () => Navigator.pop(c, 'skip'), child: Text(tr('update_skip'))),
        TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('update_later'))),
        FilledButton(onPressed: () => Navigator.pop(c, 'go'), child: Text(tr('update_now'))),
      ],
    ),
  );
  if (go == 'skip') await app.set('skip_update', rel.version);
  if (go != 'go' || !context.mounted) return;
  if (!Updater.canWrite(File(Platform.resolvedExecutable).parent.path)) {
    toast(context, tr('update_no_write'));
    await launchUrl(Uri.parse(Updater.releasesPage), mode: LaunchMode.externalApplication);
    return;
  }
  final progress = ValueNotifier<double?>(null);
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (c) => AlertDialog(
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(tr('updating')),
        const SizedBox(height: 16),
        ValueListenableBuilder<double?>(
          valueListenable: progress,
          builder: (_, v, __) => LinearProgressIndicator(value: v),
        ),
      ]),
    ),
  );
  try {
    await Updater.install(rel, progress: (v) => progress.value = v);
    exit(0);
  } catch (_) {
    if (!context.mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
    toast(context, tr('update_failed'));
  }
}

/// The quiet check a few seconds after a Windows start.
void startupUpdateCheck() {
  if (!Updater.supported) return;
  Future.delayed(const Duration(seconds: 4), () {
    final c = navKey.currentContext;
    if (c != null && c.mounted) checkForUpdates(c, quiet: true);
  });
}
