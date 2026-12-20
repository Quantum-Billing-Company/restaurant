import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../db.dart';
import '../models.dart';
import '../receipt.dart';
import '../restaurant.dart';
import '../widgets.dart';
import 'orders.dart';
import 'pdf_preview.dart';
import 'sell.dart';

/// Chooses a table; [freeOnly] shows only tables without guests.
Future<DiningTable?> pickTable(BuildContext context, {bool freeOnly = false}) async {
  final states = await Db.tableStates();
  if (!context.mounted) return null;
  final list = [for (final s in states) if (!freeOnly || s.free) s];
  return showModalBottomSheet<DiningTable>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: list.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(tr(states.isEmpty ? 'no_tables' : 'no_free_tables'), textAlign: TextAlign.center),
                const SizedBox(height: 12),
                if (states.isEmpty)
                  FilledButton.icon(
                    icon: const Icon(Icons.add_rounded),
                    label: Text(tr('add_table')),
                    onPressed: () async {
                      final t = await editTable(ctx, DiningTable(name: ''));
                      if (t != null && ctx.mounted) Navigator.pop(ctx, t);
                    },
                  ),
              ]),
            )
          : GridView.extent(
              shrinkWrap: true,
              maxCrossAxisExtent: 120,
              padding: const EdgeInsets.all(12),
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              children: [
                for (final s in list)
                  _TableTile(state: s, onTap: () => Navigator.pop(ctx, s.table)),
              ],
            ),
    ),
  );
}

/// Adds or edits a table; returns it once saved.
Future<DiningTable?> editTable(BuildContext context, DiningTable t) async {
  final name = TextEditingController(text: t.name);
  final area = TextEditingController(text: t.area ?? '');
  final seats = TextEditingController(text: '${t.seats}');
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr(t.id == null ? 'add_table' : 'edit_table')),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(
            controller: name,
            autofocus: true,
            decoration: InputDecoration(labelText: tr('table_name'), hintText: tr('table_name_hint'))),
        const SizedBox(height: 12),
        TextField(controller: area, decoration: InputDecoration(labelText: tr('area'), hintText: tr('area_hint'))),
        const SizedBox(height: 12),
        NumField(controller: seats, label: tr('seats')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('save'))),
      ],
    ),
  );
  if (ok != true || name.text.trim().isEmpty) return null;
  t
    ..name = name.text.trim()
    ..area = area.text.trim()
    ..seats = (parseNum(seats.text) ?? 4).round().clamp(1, 99);
  await Db.saveTable(t);
  return t;
}

/// Adds tables "1".."[n]" (or with a prefix) in one go.
Future<void> addTables(BuildContext context) async {
  final count = TextEditingController(text: '10');
  final prefix = TextEditingController(text: tr('table'));
  final area = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('add_tables')),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        NumField(controller: count, label: tr('how_many'), autofocus: true),
        const SizedBox(height: 12),
        TextField(controller: prefix, decoration: InputDecoration(labelText: tr('name_prefix'))),
        const SizedBox(height: 12),
        TextField(controller: area, decoration: InputDecoration(labelText: tr('area'), hintText: tr('area_hint'))),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('add'))),
      ],
    ),
  );
  if (ok != true) return;
  final n = (parseNum(count.text) ?? 0).round().clamp(0, 200);
  final have = (await Db.tables()).length;
  for (var i = 1; i <= n; i++) {
    final label = '${prefix.text.trim()} ${have + i}'.trim();
    await Db.saveTable(DiningTable(name: label, area: area.text.trim()));
  }
}

/// Prints the QR cards of [tables] (and the counter's takeaway card).
Future<void> printTableCards(BuildContext context, List<DiningTable> tables) async {
  await refreshMenuBase();
  final base = lastMenuBase;
  if (base == null) {
    if (context.mounted) toast(context, tr('no_network'));
    return;
  }
  await previewPdf(await tableCardsPdf(tables, base, takeaway: app.qrTakeaway), 'table-qr', title: tr('table_qr_codes'));
}

/// The dining room: every table with its guests, food and bill, live.
class TablesScreen extends StatefulWidget {
  const TablesScreen({super.key});

  @override
  State<TablesScreen> createState() => _TablesScreenState();
}

class _TablesScreenState extends State<TablesScreen> {
  List<TableState>? _states;
  String? _area;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    Db.ordersChanged.addListener(_load);
    _load();
    // Other devices' changes (a guest's QR order, the kitchen) aren't pushed here.
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    Db.ordersChanged.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final s = await Db.tableStates();
      if (mounted) setState(() => _states = s);
    } catch (_) {}
  }

  Future<void> _open(TableState s) async {
    final o = s.order;
    if (o != null) {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => OrderScreen(id: o.id!)));
    } else {
      final guests = await _askGuests(s.table);
      if (guests == null || !mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => SellScreen(table: s.table, guests: guests, reservation: s.reservation)),
      );
    }
    _load();
  }

  Future<int?> _askGuests(DiningTable t) async {
    var n = t.seats >= 2 ? 2 : 1;
    return showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text('${t.name} · ${tr('guests')}'),
          content: Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
            for (var i = 1; i <= (t.seats > 8 ? t.seats : 8); i++)
              ChoiceChip(label: Text('$i'), selected: n == i, onSelected: (_) => setD(() => n = i)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, n), child: Text(tr('seat_guests'))),
          ],
        ),
      ),
    );
  }

  Future<void> _menu(TableState s) async {
    final v = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(s.table.name, style: const TextStyle(fontWeight: FontWeight.bold)), subtitle: Text(s.table.area ?? '')),
          ListTile(leading: const Icon(Icons.edit_rounded), title: Text(tr('edit_table')), onTap: () => Navigator.pop(ctx, 'edit')),
          ListTile(leading: const Icon(Icons.qr_code_2_rounded), title: Text(tr('print_qr')), onTap: () => Navigator.pop(ctx, 'qr')),
          ListTile(
              leading: const Icon(Icons.key_rounded), title: Text(tr('new_qr_key')), subtitle: Text(tr('new_qr_key_hint')), onTap: () => Navigator.pop(ctx, 'key')),
          ListTile(
              leading: const Icon(Icons.delete_outline_rounded), title: Text(tr('delete')), onTap: () => Navigator.pop(ctx, 'delete')),
        ]),
      ),
    );
    if (!mounted || v == null) return;
    switch (v) {
      case 'edit':
        await editTable(context, s.table);
      case 'qr':
        await printTableCards(context, [s.table]);
      case 'key':
        if (await confirm(context, tr('new_qr_key_hint'))) {
          s.table.key = Db.newKey();
          await Db.saveTable(s.table);
        }
      case 'delete':
        if (await confirm(context, tr('confirm_delete'))) {
          if (!await Db.deleteTable(s.table.id!) && mounted) toast(context, tr('table_busy'));
        }
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final states = _states;
    final areas = {for (final s in states ?? <TableState>[]) if ((s.table.area ?? '').isNotEmpty) s.table.area!}.toList();
    final shown = [for (final s in states ?? <TableState>[]) if (_area == null || s.table.area == _area) s];
    final busy = (states ?? []).where((s) => !s.free).length;
    return Scaffold(
      appBar: BlueBar(
        title: Text(states == null ? tr('tables') : '${tr('tables')} ($busy/${states.length})'),
        actions: [
          IconButton(
            tooltip: tr('print_qr'),
            icon: const Icon(Icons.qr_code_2_rounded),
            onPressed: states == null || states.isEmpty ? null : () => printTableCards(context, [for (final s in states) s.table]),
          ),
          PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'add') await editTable(context, DiningTable(name: ''));
              if (v == 'many' && context.mounted) await addTables(context);
              _load();
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'add', child: Text(tr('add_table'))),
              PopupMenuItem(value: 'many', child: Text(tr('add_tables'))),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'takeaway',
        onPressed: () async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => const SellScreen(type: 'takeaway')));
          _load();
        },
        icon: Icon(typeIcons['takeaway']),
        label: Text(typeName('takeaway')),
      ),
      body: states == null
          ? const Center(child: CircularProgressIndicator())
          : states.isEmpty
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Empty(icon: Icons.table_restaurant_rounded),
                    Text(tr('no_tables')),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () async {
                        await addTables(context);
                        _load();
                      },
                      icon: const Icon(Icons.add_rounded),
                      label: Text(tr('add_tables')),
                    ),
                  ]),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.only(bottom: 96), children: [
                    if (areas.length > 1)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                        child: Row(children: [
                          for (final a in [null, ...areas])
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              child: ChoiceChip(
                                  label: Text(a ?? tr('all')), selected: _area == a, onSelected: (_) => setState(() => _area = a)),
                            ),
                        ]),
                      ),
                    const _Legend(),
                    GridView.extent(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      maxCrossAxisExtent: 150,
                      padding: const EdgeInsets.all(12),
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 0.82,
                      children: [
                        for (final s in shown) _TableTile(state: s, onTap: () => _open(s), onLongPress: () => _menu(s)),
                      ],
                    ),
                  ]),
                ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
        child: Wrap(spacing: 12, runSpacing: 4, children: [
          for (final k in ['free', 'seated', 'cooking', 'ready', 'bill'])
            Row(mainAxisSize: MainAxisSize.min, children: [
              CircleAvatar(radius: 5, backgroundColor: tableColors[k]),
              const SizedBox(width: 4),
              Text(tr('ts_$k'), style: const TextStyle(fontSize: 12)),
            ]),
        ]),
      );
}

class _TableTile extends StatelessWidget {
  const _TableTile({required this.state, required this.onTap, this.onLongPress});
  final TableState state;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final s = state;
    final st = s.state;
    final c = tableColors[st]!;
    final o = s.order;
    final now = DateTime.now();
    return Material(
      color: s.free ? Theme.of(context).colorScheme.surface : c.withValues(alpha: 0.12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: c, width: s.free ? 1.2 : 2.2),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Row(children: [
              Icon(Icons.table_restaurant_rounded, color: c, size: 20),
              const Spacer(),
              if (s.pending > 0 || o?.status == 'pending')
                Icon(Icons.qr_code_2_rounded, color: tableColors['cooking'], size: 18),
              if (o?.waiterCalled ?? false) Icon(Icons.notifications_active_rounded, color: tableColors['call'], size: 18),
              if (o?.billRequested ?? false) Icon(Icons.receipt_long_rounded, color: tableColors['bill'], size: 18),
            ]),
            const Spacer(),
            FittedBox(
              child: Text(s.table.name, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: s.free ? null : c)),
            ),
            if (o == null)
              Text(
                s.reservation == null
                    ? '${s.table.seats} ${tr('seats')}'
                    : '${tr('ts_reserved')} ${TimeOfDay.fromDateTime(s.reservation!.start).format(context)}',
                style: TextStyle(fontSize: 12, color: s.reservation == null ? Theme.of(context).colorScheme.outline : c),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              )
            else ...[
              Text(app.money(o.total), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              Text('${o.guests} ${tr('guests')} · ${sinceText(o.date, now)}',
                  style: const TextStyle(fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
            ],
            const Spacer(),
            Text(tr('ts_$st'),
                style: TextStyle(fontSize: 11, color: c, fontWeight: FontWeight.bold), maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        ),
      ),
    );
  }
}
