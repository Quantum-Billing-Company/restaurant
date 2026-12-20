import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../db.dart';
import '../models.dart';
import '../receipt.dart';
import '../restaurant.dart';
import '../send.dart';
import '../widgets.dart';
import '../zatca/service.dart';
import 'clients.dart';
import 'scanner.dart';
import 'sell.dart';
import 'server.dart' show QrView;
import 'staff.dart';
import 'tables.dart';

/// Finds an order by scanning its receipt or typing its number, and opens it.
Future<void> findOrder(BuildContext context) async {
  String? code;
  if (hasCameraScan) {
    code = await scanBarcode(context);
  } else {
    final c = TextEditingController();
    code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('scan_ticket')),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: InputDecoration(labelText: tr('order_no'), prefixIcon: const Icon(Icons.qr_code_rounded)),
          // A USB scanner types the code and presses Enter.
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(tr('ok'))),
        ],
      ),
    );
  }
  if (code == null || code.trim().isEmpty || !context.mounted) return;
  final s = await Db.orderByCode(code);
  if (!context.mounted) return;
  if (s == null) {
    toast(context, tr('ticket_not_found'));
    return;
  }
  await Navigator.push(context, MaterialPageRoute(builder: (_) => OrderScreen(id: s.id!)));
}

/// The orders board: open, ready to leave, on the way, and done today.
class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key, this.tab = 0, this.type});
  final int tab;
  final String? type;

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> with SingleTickerProviderStateMixin {
  static const _tabs = [
    ['pending', 'open'],
    ['ready'],
    ['out'],
    ['done'],
  ];
  late final _tc = TabController(length: _tabs.length, vsync: this, initialIndex: widget.tab);
  final _q = TextEditingController();
  late String? _type = widget.type;
  List<Sale>? _items;
  BoardCounts? _b;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _tc.addListener(() {
      if (!_tc.indexIsChanging) _load();
    });
    Db.ordersChanged.addListener(_load);
    _load();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    Db.ordersChanged.removeListener(_load);
    _tc.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final items = await Db.orders(
          statuses: _tabs[_tc.index], type: _type, q: _q.text.trim(), limit: _tc.index == 3 ? 100 : 400, items: _tc.index < 3);
      final b = await Db.board();
      if (mounted) {
        setState(() {
          _items = items;
          _b = b;
        });
      }
    } catch (_) {}
  }

  Future<void> _open(Sale s) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => OrderScreen(id: s.id!)));
    _load();
  }

  /// One tap moves a takeaway or delivery on: ready, out, done.
  Future<void> _advance(Sale s) async {
    final next = s.nextStatus;
    if (next == null) return;
    if (next == 'done' && !s.settled && !s.billed) {
      await _open(s); // take the payment there
      return;
    }
    if (next == 'open') {
      final sent = await Db.acceptOrder(s.id!);
      final full = await Db.sale(s.id!);
      if (full != null) await printRound(full, sent).catchError((_) {});
    } else {
      await Db.setOrderStatus(s.id!, next);
    }
    if (mounted) toast(context, tr('status_changed').replaceAll('{status}', tr('os_$next')));
    if (next == 'ready' && mounted && (s.partyPhone ?? '').isNotEmpty) {
      final full = await Db.sale(s.id!);
      if (full != null && mounted && await confirm(context, tr('notify_ready'))) {
        await whatsapp(full.partyPhone!, orderMessage(full, key: full.delivery ? 'out_msg' : 'ready_msg'));
      }
    }
    _load();
  }

  String _tabLabel(int i) {
    final b = _b;
    final n = b == null ? null : [b.open, b.ready, b.out, null][i];
    final label = tr(['open_orders', 'ready_orders', 'os_out', 'done_today'][i]);
    return n == null ? label : '$label ($n)';
  }

  @override
  Widget build(BuildContext context) {
    final items = _tc.index == 3
        ? _items?.where((s) => (s.doneAt ?? s.date).isAfter(DateTime.now().subtract(const Duration(hours: 24)))).toList()
        : _items;
    return Scaffold(
      appBar: BlueBar(
        title: Text(tr('orders')),
        actions: [
          IconButton(
            tooltip: tr('scan_ticket'),
            icon: const Icon(Icons.qr_code_scanner_rounded),
            onPressed: () async {
              await findOrder(context);
              _load();
            },
          ),
        ],
        bottom: TabBar(
          controller: _tc,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          indicatorColor: Colors.white,
          tabs: [for (var i = 0; i < _tabs.length; i++) Tab(text: _tabLabel(i))],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'new',
        onPressed: () async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => SellScreen(type: _type)));
          _load();
        },
        icon: const Icon(Icons.add_rounded),
        label: Text(tr('new_order')),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: TextField(
            controller: _q,
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: tr('search_order')),
            onChanged: (_) => _load(),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(children: [
            for (final t in [null, ...orderTypes])
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ChoiceChip(
                  avatar: t == null ? null : Icon(typeIcons[t], size: 18),
                  label: Text(t == null ? tr('all') : typeName(t)),
                  selected: _type == t,
                  onSelected: (_) {
                    setState(() => _type = t);
                    _load();
                  },
                ),
              ),
          ]),
        ),
        Expanded(
          child: items == null
              ? const Center(child: CircularProgressIndicator())
              : items.isEmpty
                  ? Empty(icon: Icons.receipt_long_rounded, message: tr('no_orders'))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(8, 4, 8, 96),
                        itemCount: items.length,
                        itemBuilder: (context, i) => _OrderCard(order: items[i], onTap: () => _open(items[i]), onNext: () => _advance(items[i])),
                      ),
                    ),
        ),
      ]),
    );
  }
}

class _OrderCard extends StatelessWidget {
  const _OrderCard({required this.order, required this.onTap, required this.onNext});
  final Sale order;
  final VoidCallback onTap;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final s = order;
    final cs = Theme.of(context).colorScheme;
    final next = s.nextStatus;
    final cooking = s.items.where((i) => i.inKitchen).length;
    final ready = s.items.where((i) => i.kitchen == 'ready').length;
    final pending = s.items.where((i) => i.kitchen == 'pending').length;
    final color = statusColors[s.status] ?? cs.primary;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Row(children: [
            Container(
              width: 64,
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(16)),
              child: Column(children: [
                Icon(typeIcons[s.type], color: color),
                Text('#${s.ticket}', style: const TextStyle(fontWeight: FontWeight.bold)),
              ]),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(
                    child: Text(orderPlace(s),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  if (s.source == 'qr') ...[const SizedBox(width: 6), Icon(Icons.qr_code_2_rounded, size: 18, color: cs.primary)],
                  if (s.billRequested) ...[const SizedBox(width: 4), Icon(Icons.receipt_long_rounded, size: 18, color: tableColors['bill'])],
                  if (s.waiterCalled) ...[
                    const SizedBox(width: 4),
                    Icon(Icons.notifications_active_rounded, size: 18, color: tableColors['call'])
                  ],
                ]),
                Text(
                  [
                    if (s.open) sinceText(s.date) else app.dateTime(s.doneAt ?? s.date),
                    if (s.driverName != null) s.driverName!,
                    if (pending > 0) '$pending ${tr('k_pending')}',
                    if (cooking > 0) '$cooking ${tr('in_kitchen')}',
                    if (ready > 0) '$ready ${tr('k_ready')}',
                  ].join('  ·  '),
                  style: TextStyle(fontSize: 12, color: cs.outline),
                ),
                const SizedBox(height: 4),
                Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  StatusPill(s.status),
                  Text.rich(TextSpan(children: [
                    TextSpan(text: app.money(s.total), style: const TextStyle(fontWeight: FontWeight.bold)),
                    if (s.billed && s.settled)
                      TextSpan(text: '  ${tr('paid')}', style: TextStyle(fontSize: 11, color: Colors.green.shade700))
                    else if (s.due > 0.004 && s.paid > 0)
                      TextSpan(text: '  (${tr('due')} ${app.money(s.due)})', style: TextStyle(fontSize: 11, color: cs.error)),
                  ])),
                ]),
              ]),
            ),
            if (next != null)
              IconButton.filledTonal(
                tooltip: tr('os_next_$next'),
                icon: Icon(statusIcons[next]),
                onPressed: onNext,
              ),
          ]),
        ),
      ),
    );
  }
}

/// One order: its rounds and where each line is, the bill, the payment,
/// and everything to print or send.
class OrderScreen extends StatefulWidget {
  const OrderScreen({super.key, required this.id, this.payNow = false});
  final int id;

  /// Opens the payment right away (a takeaway paid at the counter).
  final bool payNow;

  @override
  State<OrderScreen> createState() => _OrderScreenState();
}

class _OrderScreenState extends State<OrderScreen> {
  Sale? _s;
  Party? _customer;
  List<Map<String, Object?>> _docs = [];
  bool _sending = false;
  bool _asked = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    Zatca.changes.addListener(_load);
    Db.ordersChanged.addListener(_load);
    _load();
    _timer = Timer.periodic(const Duration(seconds: 12), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    Zatca.changes.removeListener(_load);
    Db.ordersChanged.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final s = await Db.sale(widget.id);
    final docs = <Map<String, Object?>>[];
    for (final t in ['388', '381']) {
      final d = await Db.zatcaDoc(widget.id, t);
      if (d != null) docs.add(d);
    }
    final c = s?.partyId == null ? null : await Db.party(s!.partyId!);
    if (!mounted) return;
    setState(() {
      _s = s;
      _docs = docs;
      _customer = c;
    });
    if (widget.payNow && !_asked && s != null && !s.settled) {
      _asked = true;
      await _pay();
    }
  }

  Future<void> _guard(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (mounted) toast(context, '${tr('print_failed')}: $e');
    }
  }

  Future<void> _void() async {
    if (!await confirm(context, tr('void_confirm'))) return;
    final before = await Db.sale(widget.id);
    await Db.voidSale(widget.id);
    // A signed invoice is cancelled with a credit note, never deleted.
    final s = await Db.sale(widget.id);
    if (s != null && _docs.any((d) => d['type'] == '388')) {
      try {
        await Zatca.sign(s, type: '381');
      } catch (e) {
        if (mounted) toast(context, 'ZATCA: $e');
      }
    }
    // The kitchen stops making what is still on the stove.
    final cooking = before?.items.where((i) => i.inKitchen).toList() ?? const [];
    if (before != null && cooking.isNotEmpty) await _guard(() => printRound(before, cooking, cancel: true));
    _load();
  }

  /// Sends the lines still held (and accepts a guest's QR lines).
  Future<void> _sendHeld() async {
    final sent = await Db.sendToKitchen(widget.id, pending: true);
    final s = await Db.sale(widget.id);
    if (s != null) await _guard(() => printRound(s, sent));
    if (mounted) toast(context, tr('sent_to_kitchen'));
    _load();
  }

  Future<void> _addItems() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => SellScreen(orderId: widget.id)));
    _load();
  }

  /// Takes a payment: cash, card, transfer, prepaid credit, or on the
  /// customer's account. A part payment leaves the rest due (split bills).
  Future<void> _pay() async {
    final s = _s;
    if (s == null || s.voided) return;
    if (s.items.any((i) => i.kitchen == 'held' || i.kitchen == 'pending') &&
        !await confirm(context, tr('held_before_pay'))) {
      return;
    }
    if (!mounted) return;
    final credit = _customer?.credit ?? 0;
    final amount = TextEditingController(text: app.number(s.due));
    final given = TextEditingController();
    var method = 'cash';
    final ok = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final pay = parseNum(amount.text) ?? 0;
          final cash = parseNum(given.text) ?? 0;
          return AlertDialog(
            title: Text('${tr('pay')} · #${s.ticket}'),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                KV(tr('total'), app.money(s.total)),
                if (s.paid > 0) KV(tr('paid'), app.money(s.paid)),
                KV(tr('due'), app.money(s.due), bold: true),
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final m in ['cash', 'card', 'transfer', if (credit > 0.004) 'wallet', if (s.partyId != null) 'credit'])
                    ChoiceChip(label: Text(tr(m == 'credit' ? 'on_account' : m)), selected: method == m, onSelected: (_) => setD(() => method = m)),
                ]),
                if (method == 'wallet')
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(tr('wallet_left').replaceAll('{amount}', app.money(credit))),
                  ),
                if (method == 'credit')
                  Padding(padding: const EdgeInsets.only(top: 6), child: Text(tr('on_account_hint'))),
                if (method != 'credit') ...[
                  const SizedBox(height: 12),
                  NumField(controller: amount, label: tr('amount'), autofocus: true, onChanged: (_) => setD(() {})),
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(spacing: 6, children: [
                      for (final parts in [2, 3, 4])
                        ActionChip(
                          label: Text('${tr('split')} ÷$parts'),
                          onPressed: () => setD(() => amount.text = app.number(r2(s.due / parts))),
                        ),
                    ]),
                  ),
                ],
                if (method == 'cash') ...[
                  const SizedBox(height: 12),
                  NumField(controller: given, label: tr('cash_given'), onChanged: (_) => setD(() {})),
                  if (cash > pay && pay > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('${tr('change')}: ${app.money(cash - pay)}',
                          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.green.shade800)),
                    ),
                ],
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('cancel'))),
              FilledButton(onPressed: () => Navigator.pop(ctx, method), child: Text(tr('pay'))),
            ],
          );
        },
      ),
    );
    if (ok == null || !mounted) return;
    var full = false;
    if (ok == 'credit') {
      full = await Db.billOnAccount(widget.id);
    } else {
      var v = parseNum(amount.text) ?? 0;
      if (ok == 'wallet' && v > credit) v = credit;
      if (v <= 0) return;
      full = await Db.payOrder(widget.id, v, ok);
    }
    if (!mounted) return;
    toast(context, tr('payment_taken'));
    if (full) await _finalBill();
    await _load();
  }

  /// The bill is final: sign it for ZATCA, print the receipt, and for a
  /// table that has eaten, offer to close it.
  Future<void> _finalBill() async {
    var s = await Db.sale(widget.id);
    if (s == null) return;
    if (app.zatcaPhase2) {
      try {
        await Zatca.sign(s);
      } catch (e) {
        if (mounted) toast(context, 'ZATCA: $e');
      }
    }
    if (app.autoPrint) await _guard(() => printReceipt(s!, direct: true));
    s = await Db.sale(widget.id);
    if (s == null || !mounted) return;
    final eaten = s.items.every((i) => i.kitchen == 'served' || i.kitchen == 'ready' || !i.cooked);
    if (s.dineIn && eaten && await confirm(context, tr('close_table_q'))) {
      await Db.setOrderStatus(widget.id, 'done');
      if (mounted) Navigator.pop(context);
    }
  }

  Future<void> _discount() async {
    final s = _s!;
    final c = TextEditingController(text: numText(s.discountPct > 0 ? s.discountPct : s.discount));
    var pct = s.discountPct > 0 || s.discount == 0;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(tr('discount')),
          content: Row(children: [
            Expanded(child: NumField(controller: c, label: tr('discount'), autofocus: true)),
            const SizedBox(width: 8),
            SegmentedButton<bool>(
              segments: [ButtonSegment(value: false, label: Text(app.currency)), const ButtonSegment(value: true, label: Text('%'))],
              selected: {pct},
              showSelectedIcon: false,
              onSelectionChanged: (v) => setD(() => pct = v.first),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('save'))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final v = (parseNum(c.text) ?? 0).clamp(0, pct ? 100 : double.infinity).toDouble();
    if (pct && v > app.maxDiscountPct && mounted) toast(context, '${tr('max_discount')}: ${app.number(app.maxDiscountPct)}%');
    await Db.setDiscount(widget.id, v, pct: pct);
    _load();
  }

  Future<void> _service() async {
    final c = TextEditingController(text: numText(_s!.servicePct));
    final v = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('service_pct')),
        content: NumField(controller: c, label: '%', autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, parseNum(c.text) ?? 0), child: Text(tr('save'))),
        ],
      ),
    );
    if (v == null) return;
    await Db.setServicePct(widget.id, v.clamp(0, 100).toDouble());
    _load();
  }

  Future<void> _moveTable() async {
    final t = await pickTable(context, freeOnly: true);
    if (t == null) return;
    if (!await Db.moveTable(widget.id, t.id!) && mounted) toast(context, tr('table_busy'));
    _load();
  }

  Future<void> _guests() async {
    final c = TextEditingController(text: '${_s!.guests}');
    final v = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('guests')),
        content: NumField(controller: c, label: tr('guests'), autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, parseNum(c.text)), child: Text(tr('save'))),
        ],
      ),
    );
    if (v == null) return;
    await Db.setOrder(widget.id, {'guests': v.round().clamp(0, 500)});
    _load();
  }

  Future<void> _customerPick() async {
    final p = await pickClient(context);
    if (p == null || p.id == null) return;
    await Db.setOrder(widget.id, {'party_id': p.id, if (_s!.delivery && (_s!.address ?? '').isEmpty) 'address': p.address});
    _load();
  }

  Future<void> _driver() async {
    final st = await pickStaff(context, drivers: true);
    if (st == null) return;
    await Db.setOrder(widget.id, {'driver_id': st.id});
    _load();
  }

  Future<void> _advance() async {
    final s = _s!;
    final next = s.nextStatus;
    if (next == null) return;
    if (next == 'open') {
      await _sendHeld();
      return;
    }
    if (next == 'out' && s.driverId == null && app.multiStaff) await _driver();
    if (next == 'done' && !s.billed) {
      await _pay();
      final now = await Db.sale(widget.id);
      if (now == null || !now.billed) return;
    }
    await Db.setOrderStatus(widget.id, next);
    await _load();
    if (!mounted) return;
    toast(context, tr('status_changed').replaceAll('{status}', tr('os_$next')));
    final phone = _s?.partyPhone ?? '';
    if ((next == 'ready' || next == 'out') && phone.isNotEmpty && await confirm(context, tr('notify_ready'))) {
      await whatsapp(phone, orderMessage(_s!, key: next == 'out' ? 'out_msg' : 'ready_msg'));
    }
  }

  /// A line's menu: move it in the kitchen, change its note, take it off.
  Future<void> _line(SaleItem it) async {
    final s = _s!;
    final v = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            title: Text('${app.number(it.qty)} × ${it.name}', style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text([tr('k_${it.kitchen}'), if ((it.note ?? '').isNotEmpty) it.note!].join(' · ')),
          ),
          if (it.kitchen == 'ready')
            ListTile(leading: Icon(kitchenIcons['served']), title: Text(tr('mark_served')), onTap: () => Navigator.pop(ctx, 'served')),
          if (it.inKitchen)
            ListTile(leading: Icon(kitchenIcons['ready']), title: Text(tr('mark_ready')), onTap: () => Navigator.pop(ctx, 'ready')),
          if (it.kitchen == 'served')
            ListTile(leading: Icon(kitchenIcons['ready']), title: Text(tr('not_served')), onTap: () => Navigator.pop(ctx, 'ready')),
          if (s.editable)
            ListTile(leading: const Icon(Icons.edit_note_rounded), title: Text(tr('edit_line')), onTap: () => Navigator.pop(ctx, 'edit')),
          if (s.editable && it.qty > 1)
            ListTile(leading: const Icon(Icons.exposure_minus_1_rounded), title: Text(tr('one_less')), onTap: () => Navigator.pop(ctx, 'less')),
          if (s.editable)
            ListTile(
                leading: Icon(Icons.delete_outline_rounded, color: Theme.of(context).colorScheme.error),
                title: Text(tr('remove_line')),
                onTap: () => Navigator.pop(ctx, 'remove')),
        ]),
      ),
    );
    if (v == null || !mounted) return;
    final sent = it.kitchen != 'held' && it.kitchen != 'pending';
    switch (v) {
      case 'served' || 'ready':
        await Db.setKitchen([it.id!], v);
      case 'edit':
        final price = TextEditingController(text: app.number(it.price));
        final note = TextEditingController(text: it.note ?? '');
        if (!await editLine(context, name: it.name, price: price, note: note)) return;
        it
          ..price = (parseNum(price.text) ?? it.price).clamp(0, double.infinity).toDouble()
          ..note = note.text.trim();
        await Db.updateItem(it);
      case 'less':
        final was = it.qty;
        it.qty = was - 1;
        await Db.updateItem(it);
        if (sent && it.cooked) {
          await _guard(() => printRound(s, [
                SaleItem(name: it.name, qty: 1, price: it.price, cost: 0, station: it.station, round: it.round, note: it.note)
              ], cancel: true));
        }
      case 'remove':
        if (sent && !await confirm(context, tr('remove_sent_confirm'))) return;
        final gone = await Db.removeItem(it.id!);
        if (gone != null && sent && gone.cooked && gone.kitchen != 'served') {
          await _guard(() => printRound(s, [gone], cancel: true));
        }
    }
    _load();
  }

  Future<void> _showLink() async {
    await refreshMenuBase();
    final s = _s!;
    final link = orderLink(s);
    if (!mounted) return;
    if (link == null) {
      toast(context, tr('no_network'));
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('guest_link')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr('guest_link_hint'), textAlign: TextAlign.center),
          const SizedBox(height: 12),
          SizedBox(width: 220, height: 220, child: QrView(link)),
          const SizedBox(height: 8),
          SelectableText(link, style: const TextStyle(fontSize: 12)),
        ]),
        actions: [
          if ((s.partyPhone ?? '').isNotEmpty)
            TextButton(onPressed: () => whatsapp(s.partyPhone!, orderMessage(s, key: 'link_msg')), child: Text(tr('whatsapp'))),
          FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('close'))),
        ],
      ),
    );
  }

  Future<void> _send(Map<String, Object?> d) async {
    setState(() => _sending = true);
    final st = await Zatca.send(d['id'] as int);
    if (!mounted) return;
    setState(() => _sending = false);
    toast(context, tr('zatca_$st'));
    _load();
  }

  Widget _zatcaCard(Map<String, Object?> d) {
    final st = d['status'] as String;
    final color = switch (st) {
      'reported' => Colors.green.shade700,
      'rejected' => Theme.of(context).colorScheme.error,
      _ => Colors.orange.shade800,
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(st == 'reported' ? Icons.verified_rounded : Icons.cloud_upload_rounded, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Text('${tr(d['type'] == '381' ? 'credit_note' : 'zatca_invoice')} • ${tr('zatca_$st')}',
                  style: TextStyle(fontWeight: FontWeight.bold, color: color)),
            ),
          ]),
          if ((d['message'] as String? ?? '').isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 6), child: Text(d['message'] as String, style: const TextStyle(fontSize: 12))),
          if (st != 'reported') ...[
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              onPressed: _sending ? null : () => _send(d),
              icon: _sending
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.send_rounded),
              label: Text(tr('zatca_send')),
            ),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final cs = Theme.of(context).colorScheme;
    final next = s?.nextStatus;
    final held = s?.items.where((i) => i.kitchen == 'held' || i.kitchen == 'pending').length ?? 0;
    final rounds = <int, List<SaleItem>>{};
    for (final it in s?.items ?? const <SaleItem>[]) {
      rounds.putIfAbsent(it.round, () => []).add(it);
    }
    return Scaffold(
      appBar: BlueBar(
        title: Text('${tr('order')} #${s?.ticket ?? ticketOf(widget.id)}'),
        actions: [
          if (s != null)
            IconButton(tooltip: tr('guest_link'), icon: const Icon(Icons.qr_code_2_rounded), onPressed: _showLink),
          if (s != null && !s.voided)
            PopupMenuButton<String>(
              onSelected: (v) async {
                switch (v) {
                  case 'discount':
                    await _discount();
                  case 'service':
                    await _service();
                  case 'move':
                    await _moveTable();
                  case 'guests':
                    await _guests();
                  case 'customer':
                    await _customerPick();
                  case 'driver':
                    await _driver();
                  case 'file':
                    if (s.partyId != null) {
                      await Navigator.push(context, MaterialPageRoute(builder: (_) => ClientScreen(id: s.partyId!)));
                    }
                  case 'reopen':
                    await Db.setOrderStatus(widget.id, 'open');
                  case 'void':
                    await _void();
                }
                _load();
              },
              itemBuilder: (_) => [
                if (s.editable) PopupMenuItem(value: 'discount', child: Text(tr('discount'))),
                if (s.editable) PopupMenuItem(value: 'service', child: Text(tr('service_pct'))),
                if (s.dineIn && s.open) PopupMenuItem(value: 'move', child: Text(tr('move_table'))),
                if (s.dineIn && s.open) PopupMenuItem(value: 'guests', child: Text(tr('guests'))),
                if (s.editable) PopupMenuItem(value: 'customer', child: Text(tr(s.partyId == null ? 'choose_client' : 'change_client'))),
                if (s.delivery && s.open) PopupMenuItem(value: 'driver', child: Text(tr('driver'))),
                if (s.partyId != null) PopupMenuItem(value: 'file', child: Text(tr('client_file'))),
                if (!s.open) PopupMenuItem(value: 'reopen', child: Text(tr('reopen'))),
                PopupMenuItem(value: 'void', child: Text(tr('void'))),
              ],
            ),
        ],
      ),
      body: s == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
              if (s.voided)
                Card(
                  color: cs.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(tr('voided'), textAlign: TextAlign.center, style: TextStyle(color: cs.onErrorContainer)),
                  ),
                ),
              if (s.waiterCalled || s.billRequested)
                Card(
                  color: tableColors['bill']!.withValues(alpha: 0.12),
                  child: ListTile(
                    leading: Icon(s.billRequested ? Icons.receipt_long_rounded : Icons.notifications_active_rounded,
                        color: tableColors['bill']),
                    title: Text(tr(s.billRequested ? 'guest_wants_bill' : 'guest_calls_waiter')),
                    trailing: TextButton(
                      onPressed: () async {
                        if (s.billRequested) await _guard(() => printReceipt(s, direct: true));
                        await Db.setCalls(widget.id, bill: false, waiter: false);
                        _load();
                      },
                      child: Text(tr(s.billRequested ? 'print_bill' : 'answered')),
                    ),
                  ),
                ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      CircleAvatar(
                        radius: 24,
                        backgroundColor: (statusColors[s.status] ?? cs.primary).withValues(alpha: 0.15),
                        child: Icon(typeIcons[s.type], color: statusColors[s.status]),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(orderPlace(s), style: Theme.of(context).textTheme.titleLarge),
                          Text(
                              [
                                typeName(s.type),
                                app.dateTime(s.date),
                                if (s.open) sinceText(s.date),
                                if (s.source == 'qr') tr('qr_order'),
                              ].join('  ·  '),
                              style: TextStyle(color: cs.outline, fontSize: 12)),
                        ]),
                      ),
                      StatusPill(s.status),
                    ]),
                    if (s.partyName != null || s.delivery || s.staffName != null) const Divider(height: 20),
                    if (s.partyName != null)
                      Row(children: [
                        const Icon(Icons.person_rounded, size: 20),
                        const SizedBox(width: 8),
                        Expanded(child: Text([s.partyName!, if ((s.partyPhone ?? '').isNotEmpty) s.partyPhone!].join(' · '))),
                        if ((s.partyPhone ?? '').isNotEmpty) ...[
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.call_rounded),
                            onPressed: () => launchUrl(Uri(scheme: 'tel', path: s.partyPhone)),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.chat_rounded, color: Color(0xFF25D366)),
                            onPressed: () => whatsapp(s.partyPhone!, orderMessage(s, key: 'link_msg')),
                          ),
                        ],
                      ]),
                    if ((_customer?.note ?? '').isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text('⚠ ${_customer!.note!}', style: TextStyle(color: Colors.orange.shade900)),
                      ),
                    if (s.delivery)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Row(children: [
                          const Icon(Icons.place_rounded, size: 20),
                          const SizedBox(width: 8),
                          Expanded(child: Text(s.address ?? '-')),
                          if ((s.address ?? '').isNotEmpty)
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.map_rounded),
                              onPressed: () => launchUrl(
                                  Uri.parse('https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(s.address!)}'),
                                  mode: LaunchMode.externalApplication),
                            ),
                        ]),
                      ),
                    if (s.delivery)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Row(children: [
                          const Icon(Icons.two_wheeler_rounded, size: 20),
                          const SizedBox(width: 8),
                          Expanded(child: Text(s.driverName ?? tr('no_driver'))),
                          if (s.open) TextButton(onPressed: _driver, child: Text(tr('change'))),
                        ]),
                      ),
                    if (s.staffName != null && app.multiStaff)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text('${tr('served_by')}: ${s.staffName}', style: TextStyle(color: cs.outline)),
                      ),
                    if ((s.note ?? '').isNotEmpty)
                      Padding(padding: const EdgeInsets.only(top: 6), child: Text('» ${s.note!}')),
                  ]),
                ),
              ),
              if (s.open && !s.voided)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    if (held > 0)
                      FilledButton.icon(
                        onPressed: _sendHeld,
                        style: FilledButton.styleFrom(backgroundColor: kitchenColors['pending']),
                        icon: const Icon(Icons.soup_kitchen_rounded),
                        label: Text(s.status == 'pending' || s.items.any((i) => i.kitchen == 'pending')
                            ? '${tr('accept_qr')} ($held)'
                            : '${tr('send_to_kitchen')} ($held)'),
                      ),
                    if (s.editable)
                      FilledButton.tonalIcon(onPressed: _addItems, icon: const Icon(Icons.add_rounded), label: Text(tr('add_items'))),
                    if (next != null && next != 'open')
                      FilledButton.icon(
                        onPressed: _advance,
                        style: FilledButton.styleFrom(backgroundColor: statusColors[next]),
                        icon: Icon(statusIcons[next]),
                        label: Text(tr('os_next_$next')),
                      ),
                    if (s.dineIn && s.billed)
                      FilledButton.icon(
                        onPressed: () async {
                          await Db.setOrderStatus(widget.id, 'done');
                          if (context.mounted) Navigator.pop(context);
                        },
                        style: FilledButton.styleFrom(backgroundColor: statusColors['done']),
                        icon: const Icon(Icons.event_seat_rounded),
                        label: Text(tr('close_table')),
                      ),
                  ]),
                ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Column(children: [
                    for (final r in rounds.entries) ...[
                      if (rounds.length > 1 || r.key == 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 8, bottom: 2),
                          child: Row(children: [
                            Text(r.key == 0 ? tr('not_sent') : '${tr('round')} ${r.key}',
                                style: TextStyle(color: cs.outline, fontWeight: FontWeight.bold, fontSize: 12)),
                            const Spacer(),
                            if (r.key > 0 && r.value.first.sentAt != null)
                              Text(sinceText(r.value.first.sentAt!), style: TextStyle(color: cs.outline, fontSize: 12)),
                          ]),
                        ),
                      for (final it in r.value)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          onTap: s.voided ? null : () => _line(it),
                          title: Text('${app.number(it.qty)} × ${it.name}', style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text([
                            app.money(it.price),
                            if ((it.note ?? '').isNotEmpty) '» ${it.note!}',
                            if (it.staffName != null && app.multiStaff) it.staffName!,
                          ].join('  ·  ')),
                          trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                            Text(app.money(it.total)),
                            if (it.cooked || it.kitchen == 'held' || it.kitchen == 'pending') KitchenPill(it.kitchen),
                          ]),
                        ),
                    ],
                    const Divider(),
                    KV(tr('subtotal'), app.money(s.subtotal)),
                    if (s.discount > 0)
                      KV('${tr('discount')}${s.discountPct > 0 ? ' (${app.number(s.discountPct)}%)' : ''}', '- ${app.money(s.discount)}'),
                    if (s.service > 0) KV('${tr('service')} (${app.number(s.servicePct)}%)', app.money(s.service)),
                    if (s.tax > 0) KV(tr('tax'), app.money(s.tax)),
                    KV(tr('total'), app.money(s.total), bold: true),
                    if (s.paid > 0) KV('${tr('paid')} (${tr(s.method)})', app.money(s.paid)),
                    if (s.due > 0.004)
                      KV(tr(s.billed ? 'on_account' : 'due'), app.money(s.due), bold: true, color: cs.error),
                  ]),
                ),
              ),
              if (!s.voided && !s.billed && s.items.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: FilledButton.icon(
                    onPressed: _pay,
                    style: FilledButton.styleFrom(padding: const EdgeInsets.all(16)),
                    icon: const Icon(Icons.payments_rounded),
                    label: Text('${tr('pay')}  ${app.money(s.due)}'),
                  ),
                ),
              for (final d in _docs) ...[const SizedBox(height: 12), _zatcaCard(d)],
              const SizedBox(height: 16),
              Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
                OutlinedButton.icon(
                    onPressed: () => _guard(() => printReceipt(s)),
                    icon: const Icon(Icons.receipt_long_rounded),
                    label: Text(tr(s.billed ? 'print_receipt' : 'print_bill'))),
                if (!s.billed)
                  OutlinedButton.icon(
                      onPressed: () => _guard(() => printReceipt(s, direct: true)),
                      icon: const Icon(Icons.print_rounded),
                      label: Text(tr('print_now'))),
                OutlinedButton.icon(
                    onPressed: () => _guard(() => printRound(s, [for (final i in s.items) if (i.inKitchen) i])),
                    icon: const Icon(Icons.soup_kitchen_outlined),
                    label: Text(tr('reprint_kitchen'))),
                OutlinedButton.icon(
                    onPressed: () => _guard(() => printInvoiceA4(s)),
                    icon: const Icon(Icons.description_rounded),
                    label: Text(tr('print_a4'))),
                OutlinedButton.icon(
                    onPressed: () => showSendSheet(context, s), icon: const Icon(Icons.send_rounded), label: Text(tr('send'))),
              ]),
            ]),
    );
  }
}
