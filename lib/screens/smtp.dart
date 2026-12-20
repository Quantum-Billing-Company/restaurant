import 'package:flutter/material.dart';

import '../app_state.dart';
import '../send.dart';
import '../widgets.dart';

/// Settings for sending invoices by email directly (no mail app needed).
class SmtpScreen extends StatefulWidget {
  const SmtpScreen({super.key});

  @override
  State<SmtpScreen> createState() => _SmtpScreenState();
}

class _SmtpScreenState extends State<SmtpScreen> {
  final _host = TextEditingController(text: app.get('smtp_host'));
  final _port = TextEditingController(text: app.get('smtp_port', '465'));
  final _user = TextEditingController(text: app.get('smtp_user'));
  final _pass = TextEditingController();
  final _from = TextEditingController(text: app.get('smtp_from_name', app.storeName));
  String _security = app.get('smtp_security', 'ssl');
  bool _show = false;
  bool _busy = false;

  static const presets = {
    'Gmail': ('smtp.gmail.com', '465', 'ssl'),
    'Outlook': ('smtp-mail.outlook.com', '587', 'starttls'),
    'Yahoo': ('smtp.mail.yahoo.com', '465', 'ssl'),
    'Zoho': ('smtp.zoho.com', '465', 'ssl'),
  };

  @override
  void initState() {
    super.initState();
    smtpPassword().then((v) => _pass.text = v ?? '');
  }

  Future<void> _save() async {
    await app.set('smtp_host', _host.text.trim());
    await app.set('smtp_port', _port.text.trim());
    await app.set('smtp_user', _user.text.trim());
    await app.set('smtp_from_name', _from.text.trim());
    await app.set('smtp_security', _security);
    await setSmtpPassword(_pass.text);
  }

  Future<void> _test() async {
    await _save();
    setState(() => _busy = true);
    try {
      await smtpSend(to: _user.text.trim(), subject: tr('app'), body: tr('smtp_test_body'));
      if (mounted) toast(context, tr('sent'));
    } catch (e) {
      if (mounted) toast(context, '${tr('send_failed')}: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 12, width: 12);
    return Scaffold(
      appBar: BlueBar(title: Text(tr('email_smtp'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Wrap(spacing: 8, children: [
          for (final e in presets.entries)
            ActionChip(
              label: Text(e.key),
              onPressed: () => setState(() {
                _host.text = e.value.$1;
                _port.text = e.value.$2;
                _security = e.value.$3;
              }),
            ),
        ]),
        gap,
        Text(tr('smtp_gmail_hint'), style: Theme.of(context).textTheme.bodySmall),
        gap,
        TextField(controller: _host, decoration: InputDecoration(labelText: tr('smtp_host'))),
        gap,
        Row(children: [
          Expanded(
            child: TextField(
              controller: _port,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: tr('smtp_port')),
            ),
          ),
          gap,
          Expanded(
            flex: 2,
            child: DropdownButtonFormField<String>(
              initialValue: _security,
              decoration: InputDecoration(labelText: tr('smtp_security')),
              items: const [
                DropdownMenuItem(value: 'ssl', child: Text('SSL/TLS')),
                DropdownMenuItem(value: 'starttls', child: Text('STARTTLS')),
                DropdownMenuItem(value: 'none', child: Text('None')),
              ],
              onChanged: (v) => setState(() => _security = v ?? 'ssl'),
            ),
          ),
        ]),
        gap,
        TextField(
          controller: _user,
          keyboardType: TextInputType.emailAddress,
          decoration: InputDecoration(labelText: tr('email')),
        ),
        gap,
        TextField(
          controller: _pass,
          obscureText: !_show,
          decoration: InputDecoration(
            labelText: tr('smtp_password'),
            suffixIcon: IconButton(
              icon: Icon(_show ? Icons.visibility_off_rounded : Icons.visibility_rounded),
              onPressed: () => setState(() => _show = !_show),
            ),
          ),
        ),
        gap,
        TextField(controller: _from, decoration: InputDecoration(labelText: tr('smtp_from_name'))),
        const SizedBox(height: 24),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _test,
              icon: _busy
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.outgoing_mail),
              label: Text(tr('smtp_test')),
            ),
          ),
          gap,
          Expanded(
            child: FilledButton.icon(
              onPressed: () async {
                await _save();
                if (context.mounted) Navigator.pop(context);
              },
              icon: const Icon(Icons.check_rounded),
              label: Text(tr('save')),
            ),
          ),
        ]),
      ]),
    );
  }
}
