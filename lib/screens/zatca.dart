import 'package:flutter/material.dart';

import '../app_state.dart';
import '../db.dart';
import '../widgets.dart';
import '../zatca/api.dart';
import '../zatca/service.dart';

/// Settings › ZATCA e-invoicing (Phase 2): seller details, connecting this
/// device to the Fatoora portal, and reporting invoices.
class ZatcaScreen extends StatefulWidget {
  const ZatcaScreen({super.key});

  @override
  State<ZatcaScreen> createState() => _ZatcaScreenState();
}

class _ZatcaScreenState extends State<ZatcaScreen> {
  static const _fields = [
    ('zatca_name', 'zatca_reg_name'),
    ('zatca_crn', 'zatca_crn'),
    ('zatca_street', 'zatca_street'),
    ('zatca_building', 'zatca_building'),
    ('zatca_district', 'zatca_district'),
    ('zatca_city', 'zatca_city'),
    ('zatca_postal', 'zatca_postal'),
    ('zatca_branch', 'zatca_branch'),
    ('zatca_category', 'zatca_category'),
  ];
  late final _c = {
    for (final f in _fields)
      f.$1: TextEditingController(
          text: app.get(f.$1, switch (f.$1) {
        'zatca_name' => app.storeName,
        'zatca_branch' => 'Main branch',
        'zatca_category' => 'Healthcare',
        _ => '',
      }))
  };
  final _otp = TextEditingController();
  String _env = app.zatcaEnv.isEmpty ? 'simulation' : app.zatcaEnv;
  bool _busy = false;
  final _log = <String>[];
  int _pending = 0;

  @override
  void initState() {
    super.initState();
    Zatca.changes.addListener(_count);
    _count();
  }

  @override
  void dispose() {
    Zatca.changes.removeListener(_count);
    super.dispose();
  }

  Future<void> _count() async {
    final p = await Db.zatcaPending();
    if (mounted) setState(() => _pending = p.length);
  }

  String? _check() {
    final vat = app.taxNumber;
    if (!RegExp(r'^3\d{13}3$').hasMatch(vat)) return tr('zatca_bad_vat');
    if (app.taxMode == TaxMode.none || app.taxRate <= 0) return tr('zatca_need_tax');
    if (!RegExp(r'^\d{10}$').hasMatch(_c['zatca_crn']!.text.trim())) return tr('zatca_bad_crn');
    if (!RegExp(r'^\d{4}$').hasMatch(_c['zatca_building']!.text.trim())) return tr('zatca_bad_building');
    if (!RegExp(r'^\d{5}$').hasMatch(_c['zatca_postal']!.text.trim())) return tr('zatca_bad_postal');
    for (final f in _fields) {
      if (_c[f.$1]!.text.trim().isEmpty) return '${tr(f.$2)}: ${tr('required')}';
    }
    if (_otp.text.trim().isEmpty) return '${tr('zatca_otp')}: ${tr('required')}';
    return null;
  }

  Future<void> _saveFields() async {
    for (final f in _fields) {
      await app.set(f.$1, _c[f.$1]!.text.trim());
    }
  }

  Future<void> _connect() async {
    await _saveFields();
    final err = _check();
    if (err != null) {
      toast(context, err);
      return;
    }
    if (_env == 'production' && !await confirm(context, tr('zatca_prod_confirm'))) return;
    setState(() {
      _busy = true;
      _log.clear();
    });
    try {
      await Zatca.connect(_env, _otp.text.trim(), log: (s) => setState(() => _log.add(s)));
      _otp.clear();
      if (mounted) toast(context, tr('zatca_connected'));
    } catch (e) {
      setState(() => _log.add('$e'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendPending() async {
    setState(() => _busy = true);
    final n = await Zatca.sendPending();
    if (!mounted) return;
    setState(() => _busy = false);
    toast(context, '${tr('zatca_reported')}: $n');
    _count();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final on = app.zatcaPhase2;
    return Scaffold(
      appBar: BlueBar(title: Text(tr('zatca_phase2'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          color: on ? Colors.green.shade50 : cs.surfaceContainerHighest,
          child: ListTile(
            leading: Icon(on ? Icons.verified_rounded : Icons.link_off_rounded,
                color: on ? Colors.green.shade700 : cs.outline),
            title: Text(on ? tr('zatca_connected') : tr('zatca_not_connected')),
            subtitle: Text(on ? '${tr('zatca_env')}: ${tr('zatca_env_${app.zatcaEnv}')}' : tr('zatca_how')),
          ),
        ),
        if (on) ...[
          SwitchListTile(
            title: Text(tr('zatca_auto')),
            subtitle: Text(tr('zatca_auto_hint')),
            value: app.zatcaAutoSend,
            onChanged: (v) async {
              await app.set('zatca_auto', v ? '1' : '0');
              setState(() {});
            },
          ),
          ListTile(
            leading: const Icon(Icons.cloud_upload_rounded),
            title: Text('${tr('zatca_send_pending')} ($_pending)'),
            enabled: !_busy && _pending > 0,
            onTap: _sendPending,
          ),
          ListTile(
            leading: Icon(Icons.link_off_rounded, color: cs.error),
            title: Text(tr('zatca_disconnect')),
            enabled: !_busy,
            onTap: () async {
              if (!await confirm(context, tr('zatca_disconnect'))) return;
              await Zatca.disconnect();
              setState(() {});
            },
          ),
          const Divider(height: 32),
        ],
        Text(tr('zatca_seller'), style: TextStyle(color: cs.primary, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        Text('${tr('vat_number')}: ${app.taxNumber.isEmpty ? '-' : app.taxNumber}'),
        const SizedBox(height: 8),
        for (final f in _fields)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TextField(
              controller: _c[f.$1],
              keyboardType: const {'zatca_crn', 'zatca_building', 'zatca_postal'}.contains(f.$1)
                  ? TextInputType.number
                  : TextInputType.text,
              decoration: InputDecoration(labelText: tr(f.$2)),
              onChanged: (v) => app.set(f.$1, v.trim()),
            ),
          ),
        const SizedBox(height: 8),
        Text(on ? tr('zatca_reconnect') : tr('zatca_connect'),
            style: TextStyle(color: cs.primary, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          segments: [for (final e in zatcaEnvs) ButtonSegment(value: e, label: Text(tr('zatca_env_$e')))],
          selected: {_env},
          showSelectedIcon: false,
          onSelectionChanged: (s) => setState(() => _env = s.first),
        ),
        const SizedBox(height: 4),
        Text(tr('zatca_env_hint_$_env'), style: TextStyle(fontSize: 12, color: cs.outline)),
        const SizedBox(height: 8),
        TextField(
          controller: _otp,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: tr('zatca_otp'), helperText: tr('zatca_otp_hint')),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _busy ? null : _connect,
          icon: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.link_rounded),
          label: Text(tr('zatca_connect')),
        ),
        if (_log.isNotEmpty)
          Card(
            margin: const EdgeInsets.only(top: 12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: SelectableText(_log.join('\n'), style: const TextStyle(fontSize: 12)),
            ),
          ),
      ]),
    );
  }
}
