import 'package:flutter/material.dart';

import '../app_state.dart';
import '../db.dart';
import '../models.dart';
import '../samples.dart';
import '../strings.dart';
import '../widgets.dart';
import 'home.dart';
import 'server.dart';
import 'settings.dart' show countries;

/// First run: the shop, who runs it (or that there are several staff) and a
/// sample price list. A till or phone of a shop that already has the app on
/// its PC connects to the shop server instead.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _name = TextEditingController();
  final _me = TextEditingController();
  final _currency = TextEditingController(text: app.currency);
  String _country = app.lang == 'ar' ? 'SA' : '';
  bool _multi = false;
  bool _sample = true;
  bool _busy = false;

  Future<void> _start() async {
    if (_busy) return;
    if (_me.text.trim().isEmpty) {
      toast(context, tr('your_name_needed'));
      return;
    }
    setState(() => _busy = true);
    await app.set('store_name', _name.text.trim());
    await app.set('currency', _currency.text.trim().isEmpty ? app.currency : _currency.text.trim());
    await app.set('country', _country);
    await app.set('multi_staff', _multi ? '1' : '0');
    // Saudi restaurants' prices usually include the 15% VAT.
    if (_country == 'SA' && app.taxMode == TaxMode.none) {
      await app.set('tax_mode', 'inclusive');
      await app.set('tax_rate', '15');
    }
    final me = Staff(name: _me.text.trim(), role: 'manager');
    await Db.saveStaff(me);
    await app.set('main_staff_id', '${me.id}');
    if (_sample) await addSampleMenu();
    await app.set('onboarded', '1');
    if (!mounted) return;
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const HomeScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    const gap = SizedBox(height: 12);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(padding: const EdgeInsets.all(24), children: [
              const SizedBox(height: 16),
              const Center(child: IconBadge(Icons.restaurant_rounded, Color(0xFF1B7F4B), size: 96)),
              const SizedBox(height: 12),
              Text(tr('welcome'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium),
              Text(tr('tagline'), textAlign: TextAlign.center, style: TextStyle(color: cs.primary)),
              const SizedBox(height: 8),
              Text(tr('welcome_text'), textAlign: TextAlign.center),
              const SizedBox(height: 24),
              DropdownButtonFormField<String>(
                initialValue: app.lang,
                decoration: InputDecoration(labelText: tr('language'), prefixIcon: const Icon(Icons.language_rounded)),
                items: [for (final e in S.names.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                onChanged: (v) async {
                  if (v == null) return;
                  await app.set('lang', v);
                  _currency.text = app.currency;
                  setState(() {});
                },
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _name,
                decoration: InputDecoration(labelText: tr('store_name'), prefixIcon: const Icon(Icons.business_rounded)),
              ),
              gap,
              TextField(
                controller: _me,
                decoration: InputDecoration(labelText: tr('your_name'), prefixIcon: const Icon(Icons.badge_rounded)),
              ),
              gap,
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: false, label: Text(tr('one_person')), icon: const Icon(Icons.person_rounded)),
                  ButtonSegment(value: true, label: Text(tr('several_staff')), icon: const Icon(Icons.groups_rounded)),
                ],
                selected: {_multi},
                onSelectionChanged: (s) => setState(() => _multi = s.first),
              ),
              if (_multi)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(tr('several_staff_hint'), style: TextStyle(fontSize: 12, color: cs.outline)),
                ),
              gap,
              Row(children: [
                Expanded(
                  flex: 3,
                  child: DropdownButtonFormField<String>(
                    initialValue: _country,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: tr('country'), prefixIcon: const Icon(Icons.flag_rounded)),
                    items: [
                      for (final c in countries.keys)
                        DropdownMenuItem(value: c, child: Text('${countries[c]}  ${tr('country_$c')}')),
                    ],
                    onChanged: (v) => setState(() => _country = v ?? ''),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(flex: 2, child: TextField(controller: _currency, decoration: InputDecoration(labelText: tr('currency')))),
              ]),
              const SizedBox(height: 4),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _sample,
                title: Text(tr('sample_data')),
                onChanged: (v) => setState(() => _sample = v),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy ? null : _start,
                child: Padding(padding: const EdgeInsets.all(12), child: Text(tr('start'))),
              ),
              const SizedBox(height: 12),
              // A till or phone joining a shop whose PC already runs the app.
              OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ServerScreen())),
                icon: const Icon(Icons.router_rounded),
                label: Text(tr('connect_server')),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
