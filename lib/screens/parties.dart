import 'package:flutter/material.dart';

import '../app_state.dart';
import '../db.dart';
import '../models.dart';
import '../widgets.dart';
import 'orders.dart';
import 'purchases.dart';

/// Shows a searchable list to choose a supplier. The first entry
/// (id == null) means "none". Returns null when dismissed.
Future<Party?> pickParty(BuildContext context, String kind) {
  return showModalBottomSheet<Party>(
    context: context,
    isScrollControlled: true,
    builder: (_) => FractionallySizedBox(heightFactor: 0.85, child: _PartyPicker(kind: kind)),
  );
}

class _PartyPicker extends StatefulWidget {
  const _PartyPicker({required this.kind});
  final String kind;

  @override
  State<_PartyPicker> createState() => _PartyPickerState();
}

class _PartyPickerState extends State<_PartyPicker> {
  final _q = TextEditingController();
  List<Party> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await Db.parties(widget.kind, q: _q.text.trim());
    if (mounted) setState(() => _items = items);
  }

  @override
  Widget build(BuildContext context) {
    final kind = widget.kind;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          Expanded(
            child: TextField(
              controller: _q,
              decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: tr('search')),
              onChanged: (_) => _load(),
            ),
          ),
          IconButton.filledTonal(
            icon: const Icon(Icons.person_add_alt_1_rounded),
            onPressed: () async {
              final p = await Navigator.push<Party>(
                  context, MaterialPageRoute(builder: (_) => PartyForm(party: Party(kind: kind, name: _q.text))));
              if (p != null && context.mounted) Navigator.pop(context, p);
            },
          ),
        ]),
      ),
      Expanded(
        child: ListView(children: [
          ListTile(
            leading: const Icon(Icons.person_off_rounded),
            title: Text(kind == 'C' ? tr('walk_in') : tr('no_customer')),
            onTap: () => Navigator.pop(context, Party(kind: kind, name: '')),
          ),
          for (final p in _items)
            ListTile(
              leading: const Icon(Icons.person_outline_rounded),
              title: Text(p.name),
              subtitle: Text([if ((p.phone ?? '').isNotEmpty) p.phone!].join('  ·  ')),
              trailing: p.balance.abs() < 0.005 ? null : Text(app.money(p.balance)),
              onTap: () => Navigator.pop(context, p),
            ),
        ]),
      ),
    ]);
  }
}

class PartiesScreen extends StatefulWidget {
  const PartiesScreen({super.key, required this.kind});
  final String kind;

  @override
  State<PartiesScreen> createState() => _PartiesScreenState();
}

class _PartiesScreenState extends State<PartiesScreen> {
  final _q = TextEditingController();
  List<Party> _items = [];

  bool get _customers => widget.kind == 'C';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await Db.parties(widget.kind, q: _q.text.trim());
    if (mounted) setState(() => _items = items);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final total = _items.fold<double>(0, (a, p) => a + p.balance);
    return Scaffold(
      appBar: BlueBar(title: Text(tr(widget.kind == 'S' ? 'suppliers' : 'clients'))),
      floatingActionButton: FloatingActionButton(
        onPressed: () async {
          await Navigator.push(
              context, MaterialPageRoute(builder: (_) => PartyForm(party: Party(kind: widget.kind, name: ''))));
          _load();
        },
        child: const Icon(Icons.person_add_alt_1_rounded),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: _q,
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: tr('search')),
            onChanged: (_) => _load(),
          ),
        ),
        if (total.abs() > 0.004)
          ListTile(
            dense: true,
            title: Text(tr(_customers ? 'receivable' : 'payable')),
            trailing: Text(app.money(total), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          ),
        Expanded(
          child: _items.isEmpty
              ? const Empty(icon: Icons.groups_rounded)
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 80),
                  itemCount: _items.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final p = _items[i];
                    return ListTile(
                      leading: CircleAvatar(child: Text(p.name.isEmpty ? '?' : p.name.characters.first)),
                      title: Text(p.name),
                      subtitle: Text(
                          [if ((p.phone ?? '').isNotEmpty) p.phone!].join('  ·  ')),
                      trailing: p.balance.abs() < 0.005
                          ? null
                          : Text(app.money(p.balance),
                              style: TextStyle(color: p.balance > 0 ? cs.error : Colors.green.shade700)),
                      onTap: () async {
                        await Navigator.push(context, MaterialPageRoute(builder: (_) => PartyScreen(id: p.id!)));
                        _load();
                      },
                    );
                  },
                ),
        ),
      ]),
    );
  }
}

class PartyForm extends StatefulWidget {
  const PartyForm({super.key, required this.party});
  final Party party;

  @override
  State<PartyForm> createState() => _PartyFormState();
}

class _PartyFormState extends State<PartyForm> {
  final _form = GlobalKey<FormState>();
  late final p = widget.party;
  late final _name = TextEditingController(text: p.name);
  late final _phone = TextEditingController(text: p.phone ?? '');
  late final _email = TextEditingController(text: p.email ?? '');
  late final _address = TextEditingController(text: p.address ?? '');
  late final _note = TextEditingController(text: p.note ?? '');
  late final _vat = TextEditingController(text: p.vatNo ?? '');
  late final _cr = TextEditingController(text: p.crNo ?? '');
  late final _contact = TextEditingController(text: p.contact ?? '');

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    String? o(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    p
      ..vatNo = o(_vat)
      ..crNo = o(_cr)
      ..contact = o(_contact)
      ..name = _name.text.trim()
      ..phone = _phone.text.trim()
      ..email = _email.text.trim()
      ..address = _address.text.trim()
      ..note = _note.text.trim();
    p.id = await Db.saveParty(p);
    if (mounted) Navigator.pop(context, p);
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 12);
    final c = p.kind == 'C';
    return Scaffold(
      appBar: BlueBar(
          title: Text(p.id == null ? tr(c ? 'add_customer' : 'add_supplier') : p.name)),
      body: Form(
        key: _form,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          TextFormField(
            controller: _name,
            autofocus: p.id == null,
            decoration: InputDecoration(labelText: tr('name')),
            validator: (v) => (v ?? '').trim().isEmpty ? tr('required') : null,
          ),
          gap,
          TextFormField(controller: _contact, decoration: InputDecoration(labelText: tr('contact_person'))),
          gap,
          Row(children: [
            Expanded(child: TextFormField(controller: _cr, decoration: InputDecoration(labelText: tr('cr_no')))),
            const SizedBox(width: 8),
            Expanded(child: TextFormField(controller: _vat, decoration: InputDecoration(labelText: tr('vat_number')))),
          ]),
          gap,
          TextFormField(
              controller: _phone, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: tr('phone'))),
          gap,
          TextFormField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(labelText: tr('email'))),
          gap,
          TextFormField(controller: _address, decoration: InputDecoration(labelText: tr('address'))),
          gap,
          TextFormField(controller: _note, maxLines: 2, decoration: InputDecoration(labelText: tr('note'))),
          const SizedBox(height: 24),
          FilledButton.icon(onPressed: _save, icon: const Icon(Icons.check_rounded), label: Text(tr('save'))),
        ]),
      ),
    );
  }
}

/// A customer's or supplier's balance and statement.
class PartyScreen extends StatefulWidget {
  const PartyScreen({super.key, required this.id});
  final int id;

  @override
  State<PartyScreen> createState() => _PartyScreenState();
}

class _PartyScreenState extends State<PartyScreen> {
  Party? _p;
  List<Map<String, Object?>> _ledger = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await Db.party(widget.id);
    if (p == null) return;
    final l = await Db.partyLedger(p);
    if (mounted) {
      setState(() {
        _p = p;
        _ledger = l;
      });
    }
  }

  Future<void> _pay() async {
    final p = _p!;
    final amount = TextEditingController(text: p.balance > 0 ? app.number(p.balance) : '');
    final note = TextEditingController();
    final v = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(p.kind == 'C' ? 'receive_payment' : 'make_payment')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          NumField(controller: amount, label: tr('amount'), autofocus: true),
          const SizedBox(height: 12),
          TextField(controller: note, decoration: InputDecoration(labelText: tr('note'))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, parseNum(amount.text)), child: Text(tr('save'))),
        ],
      ),
    );
    if (v == null || v == 0) return;
    await Db.addPayment(p.id!, v, note.text.trim());
    _load();
  }

  Future<void> _delete() async {
    if (!await confirm(context, tr('confirm_delete'))) return;
    final ok = await Db.deleteParty(widget.id);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      toast(context, tr('cannot_delete_balance'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    final cs = Theme.of(context).colorScheme;
    if (p == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final c = p.kind == 'C';
    final bal = p.balance;
    return Scaffold(
      appBar: BlueBar(
        title: Text(p.name),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_rounded),
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => PartyForm(party: p)));
              _load();
            },
          ),
          IconButton(icon: const Icon(Icons.delete_outline_rounded), onPressed: _delete),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _pay,
        icon: const Icon(Icons.payments_rounded),
        label: Text(tr(c ? 'receive_payment' : 'make_payment')),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 96), children: [
        Card(
          color: bal.abs() < 0.005 ? null : (bal > 0 ? cs.errorContainer : Colors.green.shade100),
          child: ListTile(
            title: Text(bal.abs() < 0.005
                ? tr('settled')
                : (bal > 0 ? tr(c ? 'owes_you' : 'you_owe') : tr(c ? 'you_owe' : 'owes_you'))),
            trailing: Text(app.money(bal.abs()), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            subtitle: Text([p.phone, p.email, p.address].where((e) => (e ?? '').isNotEmpty).join(' • ')),
          ),
        ),
        const SizedBox(height: 8),
        Text(tr('statement'), style: Theme.of(context).textTheme.titleMedium),
        if (_ledger.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Empty()),
        for (final e in _ledger)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(e['type'] == 'payment' ? Icons.payments_rounded : Icons.receipt_long_rounded),
            title: Text(e['type'] == 'payment'
                ? '${tr('payment')}${(e['note'] as String? ?? '').isEmpty ? '' : ' - ${e['note']}'}'
                : '${tr(e['type'] as String)} #${e['id']}'),
            subtitle: Text(app.dateTime(DateTime.parse(e['date'] as String))),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(app.money((e['amount'] as num).toDouble())),
                if (e['type'] != 'payment' && ((e['amount'] as num) - (e['paid'] as num)).abs() > 0.004)
                  Text('${tr('due')}: ${app.money((e['amount'] as num) - (e['paid'] as num))}',
                      style: TextStyle(color: cs.error, fontSize: 12)),
              ],
            ),
            onTap: e['type'] != 'sale' && e['type'] != 'purchase'
                ? null
                : () async {
                    final id = e['id'] as int;
                    await Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => e['type'] == 'sale' ? OrderScreen(id: id) : PurchaseScreen(id: id)));
                    _load();
                  },
          ),
      ]),
    );
  }
}
