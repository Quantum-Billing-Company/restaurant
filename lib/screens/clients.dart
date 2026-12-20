import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../booking.dart';
import '../db.dart';
import '../restaurant.dart';
import '../models.dart';
import '../print_docs.dart';
import '../send.dart';
import '../widgets.dart';
import 'appointments.dart';
import 'orders.dart';
import 'sell.dart';

/// A short line about a customer: number, contact person and phone.
String clientLine(Party p) => [
      if ((p.code ?? '').isNotEmpty) '#${p.code}',
      if ((p.contact ?? '').isNotEmpty) p.contact!,
      if ((p.phone ?? '').isNotEmpty) p.phone!,
    ].join('  ·  ');

/// A searchable list to choose a client, with a button to add a new one.
/// Returns null when dismissed.
Future<Party?> pickClient(BuildContext context, {bool allowNone = false}) {
  return showModalBottomSheet<Party>(
    context: context,
    isScrollControlled: true,
    builder: (_) => FractionallySizedBox(heightFactor: 0.88, child: _ClientPicker(allowNone: allowNone)),
  );
}

class _ClientPicker extends StatefulWidget {
  const _ClientPicker({required this.allowNone});
  final bool allowNone;

  @override
  State<_ClientPicker> createState() => _ClientPickerState();
}

class _ClientPickerState extends State<_ClientPicker> {
  final _q = TextEditingController();
  List<Party> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await Db.parties('C', q: _q.text.trim(), limit: 200);
    if (mounted) setState(() => _items = items);
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          Expanded(
            child: TextField(
              controller: _q,
              autofocus: true,
              decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: tr('search_client')),
              onChanged: (_) => _load(),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filledTonal(
            tooltip: tr('new_client'),
            icon: const Icon(Icons.person_add_alt_1_rounded),
            onPressed: () async {
              final q = _q.text.trim();
              final digits = RegExp(r'^[0-9+ ]{6,}$').hasMatch(q);
              final p = await Navigator.push<Party>(
                  context,
                  MaterialPageRoute(
                      builder: (_) => ClientForm(client: Party(kind: 'C', name: digits ? '' : q, phone: digits ? q : null))));
              if (p != null && context.mounted) Navigator.pop(context, p);
            },
          ),
        ]),
      ),
      Expanded(
        child: ListView(children: [
          if (widget.allowNone)
            ListTile(
              leading: const Icon(Icons.person_off_rounded),
              title: Text(tr('walk_in')),
              onTap: () => Navigator.pop(context, Party(kind: 'C', name: '')),
            ),
          for (final p in _items)
            ListTile(
              leading: CircleAvatar(child: Text(p.name.isEmpty ? '?' : p.name.characters.first)),
              title: Text(p.name),
              subtitle: Text(clientLine(p)),
              trailing: p.balance.abs() < 0.005
                  ? null
                  : Text(app.money(p.balance.abs()),
                      style: TextStyle(color: p.balance > 0 ? Theme.of(context).colorScheme.error : Colors.green.shade700)),
              onTap: () => Navigator.pop(context, p),
            ),
          if (_items.isEmpty)
            Padding(
                padding: const EdgeInsets.all(24),
                child: Empty(icon: Icons.person_search_rounded, message: tr('no_clients'))),
        ]),
      ),
    ]);
  }
}

class ClientsScreen extends StatefulWidget {
  const ClientsScreen({super.key});

  @override
  State<ClientsScreen> createState() => _ClientsScreenState();
}

class _ClientsScreenState extends State<ClientsScreen> {
  final _q = TextEditingController();
  List<Party>? _items;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await Db.parties('C', q: _q.text.trim());
    if (mounted) setState(() => _items = items);
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final cs = Theme.of(context).colorScheme;
    final total = (items ?? const <Party>[]).fold<double>(0, (a, p) => a + (p.balance > 0 ? p.balance : 0));
    return Scaffold(
      appBar: BlueBar(title: Text(tr('clients'))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final p = await Navigator.push<Party>(
              context, MaterialPageRoute(builder: (_) => ClientForm(client: Party(kind: 'C', name: ''))));
          if (p != null && context.mounted) {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => ClientScreen(id: p.id!)));
          }
          _load();
        },
        icon: const Icon(Icons.person_add_alt_1_rounded),
        label: Text(tr('new_client')),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: _q,
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: tr('search_client')),
            onChanged: (_) => _load(),
          ),
        ),
        if (total.abs() > 0.004)
          ListTile(
            dense: true,
            title: Text(tr('receivable')),
            trailing: Text(app.money(total), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          ),
        Expanded(
          child: items == null
              ? const Center(child: CircularProgressIndicator())
              : items.isEmpty
                  ? Empty(icon: Icons.groups_rounded, message: tr('no_clients'))
                  : ListView.separated(
                      padding: const EdgeInsets.only(bottom: 96),
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final p = items[i];
                        return ListTile(
                          leading: CircleAvatar(child: Text(p.name.isEmpty ? '?' : p.name.characters.first)),
                          title: Text(p.name),
                          subtitle: Text(clientLine(p)),
                          trailing: p.balance.abs() < 0.005
                              ? null
                              : Text(app.money(p.balance.abs()),
                                  style: TextStyle(color: p.balance > 0 ? cs.error : Colors.green.shade700)),
                          onTap: () async {
                            await Navigator.push(context, MaterialPageRoute(builder: (_) => ClientScreen(id: p.id!)));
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

/// Add or edit a customer. Returns the saved customer.
class ClientForm extends StatefulWidget {
  const ClientForm({super.key, required this.client});
  final Party client;

  @override
  State<ClientForm> createState() => _ClientFormState();
}

class _ClientFormState extends State<ClientForm> {
  final _form = GlobalKey<FormState>();
  late final p = widget.client;
  late final _name = TextEditingController(text: p.name);
  late final _phone = TextEditingController(text: p.phone ?? '');
  late final _email = TextEditingController(text: p.email ?? '');
  late final _address = TextEditingController(text: p.address ?? '');
  late final _note = TextEditingController(text: p.note ?? '');
  late final _code = TextEditingController(text: p.code ?? '');
  late final _cr = TextEditingController(text: p.crNo ?? '');
  late final _vat = TextEditingController(text: p.vatNo ?? '');
  late final _contact = TextEditingController(text: p.contact ?? '');
  late final _discount = TextEditingController(text: numText(p.discountPct));
  late bool _business = p.isBusiness;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (p.id == null && _code.text.isEmpty) {
      Db.nextClientNo().then((n) {
        if (mounted && _code.text.isEmpty) setState(() => _code.text = n);
      });
    }
  }

  String? _opt(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  Future<void> _save() async {
    if (!_form.currentState!.validate() || _saving) return;
    // Customers are found by phone at the counter: one customer per number.
    if (_phone.text.trim().isNotEmpty) {
      final other = await Db.customerByPhone(_phone.text, except: p.id);
      if (!mounted) return;
      if (other != null && await confirm(context, tr('phone_exists').replaceAll('{name}', other.name))) {
        if (mounted) Navigator.pop(context, other);
        return;
      }
    }
    if (!mounted) return;
    setState(() => _saving = true);
    p
      ..name = _name.text.trim()
      ..phone = _opt(_phone)
      ..email = _opt(_email)
      ..address = _opt(_address)
      ..note = _opt(_note)
      ..code = _opt(_code)
      ..crNo = _business ? _opt(_cr) : null
      ..vatNo = _business ? _opt(_vat) : null
      ..contact = _business ? _opt(_contact) : null
      ..discountPct = (parseNum(_discount.text) ?? 0).clamp(0, 100).toDouble();
    await Db.saveParty(p);
    if (mounted) Navigator.pop(context, p);
  }

  Widget _head(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
        child: Text(t, style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.bold)),
      );

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 12);
    return Scaffold(
      appBar: BlueBar(
        title: Text(p.id == null ? tr('new_client') : p.name),
        actions: [IconButton(onPressed: _saving ? null : _save, icon: const Icon(Icons.check_rounded))],
      ),
      body: Form(
        key: _form,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text(tr('individual')), icon: const Icon(Icons.person_rounded)),
              ButtonSegment(value: true, label: Text(tr('company')), icon: const Icon(Icons.business_rounded)),
            ],
            selected: {_business},
            onSelectionChanged: (s) => setState(() => _business = s.first),
          ),
          gap,
          TextFormField(
            controller: _phone,
            autofocus: p.id == null && (p.phone ?? '').isEmpty && p.name.isEmpty,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(labelText: tr('phone'), prefixIcon: const Icon(Icons.phone_rounded)),
          ),
          gap,
          Row(children: [
            Expanded(
              child: TextFormField(
                controller: _name,
                autofocus: p.id == null && (p.phone ?? '').isNotEmpty,
                decoration: InputDecoration(
                    labelText: tr('client_name'),
                    prefixIcon: Icon(_business ? Icons.business_rounded : Icons.person_rounded)),
                validator: (v) => (v ?? '').trim().isEmpty ? tr('required') : null,
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 110,
              child: TextFormField(controller: _code, decoration: InputDecoration(labelText: tr('client_no'))),
            ),
          ]),
          gap,
          TextFormField(
            controller: _address,
            maxLines: 2,
            decoration: InputDecoration(labelText: tr('address'), prefixIcon: const Icon(Icons.place_rounded)),
          ),
          gap,
          TextFormField(
            controller: _note,
            maxLines: 2,
            decoration: InputDecoration(
                labelText: tr('preferences'), hintText: tr('preferences_hint'), prefixIcon: const Icon(Icons.tune_rounded)),
          ),
          if (_business) ...[
            _head(tr('company')),
            TextFormField(
              controller: _contact,
              decoration:
                  InputDecoration(labelText: tr('contact_person'), prefixIcon: const Icon(Icons.badge_outlined)),
            ),
            gap,
            Row(children: [
              Expanded(
                child: TextFormField(
                  controller: _cr,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: tr('cr_no')),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  controller: _vat,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: tr('vat_number')),
                  validator: (v) {
                    final t = (v ?? '').trim();
                    if (t.isNotEmpty && app.country == 'SA' && !validSaudiVat(t)) return tr('zatca_bad_vat');
                    return null;
                  },
                ),
              ),
            ]),
          ],
          _head(tr('contact')),
          TextFormField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(labelText: tr('email'), prefixIcon: const Icon(Icons.alternate_email_rounded)),
          ),
          gap,
          NumField(controller: _discount, label: tr('discount_pct')),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: _saving ? null : _save,
            style: FilledButton.styleFrom(padding: const EdgeInsets.all(16)),
            icon: const Icon(Icons.check_rounded),
            label: Text(tr('save')),
          ),
        ]),
      ),
    );
  }
}

/// Prepaid credit: the customer pays an amount, with an optional bonus on
/// top. Returns true when it was added.
Future<bool> topUpCredit(BuildContext context, Party p) async {
  final amount = TextEditingController();
  final bonus = TextEditingController();
  var method = 'cash';
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) => AlertDialog(
        title: Text(tr('top_up')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          NumField(controller: amount, label: tr('top_up_amount'), autofocus: true),
          const SizedBox(height: 12),
          NumField(controller: bonus, label: tr('top_up_bonus')),
          const SizedBox(height: 12),
          Wrap(spacing: 6, children: [
            for (final m in ['cash', 'card', 'transfer'])
              ChoiceChip(label: Text(tr(m)), selected: method == m, onSelected: (_) => setD(() => method = m)),
          ]),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('save'))),
        ],
      ),
    ),
  );
  final v = parseNum(amount.text) ?? 0;
  if (ok != true || v <= 0) return false;
  await Db.topUp(p.id!, v, (parseNum(bonus.text) ?? 0).clamp(0, double.infinity).toDouble(), method: method);
  if (context.mounted) toast(context, tr('top_up_done'));
  return true;
}

/// Receive a payment from a customer; returns true when one was saved.
Future<bool> receivePayment(BuildContext context, Party p) async {
  final amount = TextEditingController(text: p.balance > 0 ? app.number(p.balance) : '');
  final note = TextEditingController();
  final v = await showDialog<double>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('receive_payment')),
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
  if (v == null || v == 0) return false;
  await Db.addPayment(p.id!, v, note.text.trim());
  return true;
}

/// A customer's file: details, balance or prepaid credit, orders and trips.
class ClientScreen extends StatefulWidget {
  const ClientScreen({super.key, required this.id});
  final int id;

  @override
  State<ClientScreen> createState() => _ClientScreenState();
}

class _ClientScreenState extends State<ClientScreen> {
  Party? _p;
  List<Sale> _sales = [];
  List<Appointment> _appts = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await Db.party(widget.id);
    if (p == null) {
      if (mounted) Navigator.pop(context);
      return;
    }
    final sales = await Db.clientSales(p.id!);
    final appts = await Db.clientAppointments(p.id!);
    if (!mounted) return;
    setState(() {
      _p = p;
      _sales = sales;
      _appts = appts;
    });
  }

  Future<void> _go(Widget screen) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    _load();
  }

  Future<void> _delete() async {
    if (!await confirm(context, tr('confirm_delete'))) return;
    final ok = await Db.deleteParty(widget.id);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      toast(context, tr('cannot_delete_client'));
    }
  }

  Widget _action(IconData icon, String label, VoidCallback onTap) => ActionChip(
        avatar: Icon(icon, size: 18),
        label: Text(label),
        onPressed: onTap,
      );

  Widget _overview(Party p) {
    final cs = Theme.of(context).colorScheme;
    final bal = p.balance;
    final open = _sales.where((s) => s.open).length;
    return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(
              radius: 28,
              backgroundColor: cs.primaryContainer,
              child: Icon(p.isBusiness ? Icons.business_rounded : Icons.person_rounded, size: 30),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.name, style: Theme.of(context).textTheme.titleLarge),
                Text(clientLine(p)),
                if ((p.crNo ?? '').isNotEmpty) Text('${tr('cr_no')}: ${p.crNo}'),
                if ((p.vatNo ?? '').isNotEmpty) Text('${tr('vat_number')}: ${p.vatNo}'),
                if (p.discountPct > 0) Text('${tr('discount_pct')}: ${app.number(p.discountPct)}%'),
              ]),
            ),
            if ((p.phone ?? '').isNotEmpty) ...[
              IconButton(
                tooltip: tr('call'),
                icon: const Icon(Icons.call_rounded),
                onPressed: () => launchUrl(Uri(scheme: 'tel', path: p.phone)),
              ),
              IconButton(
                tooltip: tr('whatsapp_chat'),
                icon: const Icon(Icons.chat_rounded, color: Color(0xFF25D366)),
                onPressed: () => whatsapp(p.phone!, ''),
              ),
            ],
          ]),
        ),
      ),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        _action(Icons.add_shopping_cart_rounded, tr('new_order'), () => _go(SellScreen(customer: p))),
        _action(Icons.delivery_dining_rounded, typeName('delivery'), () => _go(SellScreen(customer: p, type: 'delivery'))),
        _action(Icons.event_seat_rounded, tr('new_appointment'),
            () => _go(AppointmentForm(day: DateTime.now(), client: p, kind: 'reservation'))),
        _action(Icons.account_balance_wallet_rounded, tr('top_up'), () async {
          if (await topUpCredit(context, p)) _load();
        }),
        _action(Icons.picture_as_pdf_rounded, tr('statement_pdf'), () => printStatement(p)),
      ]),
      const SizedBox(height: 12),
      Card(
        color: bal.abs() < 0.005 ? null : (bal > 0 ? cs.errorContainer : Colors.green.shade100),
        child: ListTile(
          leading: const Icon(Icons.account_balance_wallet_rounded),
          title: Text(bal.abs() < 0.005 ? tr('settled') : (bal > 0 ? tr('client_owes') : tr('credit_balance'))),
          trailing: Text(app.money(bal.abs()), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          subtitle: bal > 0.004 ? Text(tr('receive_payment')) : null,
          onTap: () async {
            if (bal > 0.004) {
              if (await receivePayment(context, p)) _load();
            } else if (await topUpCredit(context, p)) {
              _load();
            }
          },
        ),
      ),
      if (open > 0)
        Card(
          child: ListTile(
            leading: const Icon(Icons.restaurant_rounded),
            title: Text(tr('open_orders')),
            trailing: Text('$open', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
          ),
        ),
      if ((p.address ?? '').isNotEmpty)
        ListTile(
          leading: const Icon(Icons.place_rounded),
          title: Text(p.address!),
          trailing: IconButton(icon: const Icon(Icons.map_rounded), onPressed: () => openMap(p.address!)),
        ),
      if ((p.email ?? '').isNotEmpty) ListTile(leading: const Icon(Icons.alternate_email_rounded), title: Text(p.email!)),
      if ((p.note ?? '').isNotEmpty) ListTile(leading: const Icon(Icons.tune_rounded), title: Text(p.note!)),
    ]);
  }

  Widget _list<T>(List<T> items, Widget Function(T) tile, IconData icon) => items.isEmpty
      ? Empty(icon: icon)
      : ListView.separated(
          padding: const EdgeInsets.only(bottom: 32),
          itemCount: items.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (_, i) => tile(items[i]),
        );

  @override
  Widget build(BuildContext context) {
    final p = _p;
    if (p == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final cs = Theme.of(context).colorScheme;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: BlueBar(
          title: Text(p.name),
          actions: [
            IconButton(
              tooltip: tr('edit'),
              icon: const Icon(Icons.edit_rounded),
              onPressed: () => _go(ClientForm(client: p)),
            ),
            IconButton(tooltip: tr('delete'), icon: const Icon(Icons.delete_outline_rounded), onPressed: _delete),
          ],
          bottom: TabBar(
            isScrollable: true,
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            indicatorColor: Colors.white,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: tr('overview')),
              Tab(text: '${tr('orders')} (${_sales.length})'),
              Tab(text: '${tr('trips')} (${_appts.length})'),
            ],
          ),
        ),
        body: TabBarView(children: [
          _overview(p),
          _list<Sale>(
            _sales,
            (s) => ListTile(
              leading: Icon(statusIcons[s.status] ?? Icons.receipt_long_rounded,
                  color: s.voided ? cs.outline : statusColors[s.status]),
              title: Text('#${s.ticket}  ·  ${app.money(s.total)}',
                  style: TextStyle(decoration: s.voided ? TextDecoration.lineThrough : null)),
              subtitle: Text([
                app.dateTime(s.date),
                s.voided ? tr('voided') : tr('os_${s.status}'),
                if (!s.voided && s.due > 0.004) '${tr('due')} ${app.money(s.due)}',
              ].join('  ·  ')),
              onTap: () => _go(OrderScreen(id: s.id!)),
            ),
            Icons.receipt_long_rounded,
          ),
          _list<Appointment>(
            _appts,
            (a) => ListTile(
              leading: Icon(a.kind == 'pickup' ? Icons.move_to_inbox_rounded : Icons.outbox_rounded),
              title: Text('${app.date(a.start)}  ${timeText(a.start)}'),
              subtitle: Text([
                tr('kind_${a.kind}'),
                if (a.orderId != null) '#${ticketOf(a.orderId)}',
                if (a.staffName != null) a.staffName!,
                tr('st_${a.status}'),
              ].join('  ·  ')),
              onTap: () => _go(AppointmentForm(appointment: a, day: a.start)),
            ),
            Icons.event_rounded,
          ),
        ]),
      ),
    );
  }
}
