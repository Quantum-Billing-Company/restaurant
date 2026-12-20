import 'package:flutter/material.dart';

import '../app_state.dart';
import '../db.dart';
import '../models.dart';
import '../widgets.dart';
import 'parties.dart';
import 'products.dart';
import 'scanner.dart';

class PurchasesScreen extends StatefulWidget {
  const PurchasesScreen({super.key});

  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> {
  Period _period = Period.month();
  List<Purchase> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await Db.purchases(_period.from, _period.to);
    if (mounted) setState(() => _items = items);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final total = _items.fold<double>(0, (a, s) => a + s.total);
    return Scaffold(
      appBar: BlueBar(title: Text(tr('purchases'))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => const PurchaseForm()));
          _load();
        },
        icon: const Icon(Icons.add_rounded),
        label: Text(tr('new_purchase')),
      ),
      body: Column(children: [
        PeriodBar(
          value: _period,
          onChanged: (p) {
            setState(() => _period = p);
            _load();
          },
        ),
        ListTile(
          dense: true,
          title: Text(tr('total')),
          trailing: Text(app.money(total), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        ),
        const Divider(height: 1),
        Expanded(
          child: _items.isEmpty
              ? const Empty(icon: Icons.shopping_cart_checkout_rounded)
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 80),
                  itemCount: _items.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final s = _items[i];
                    final due = s.total - s.paid;
                    return ListTile(
                      title: Text(s.partyName ?? '-'),
                      subtitle: Text(['#${s.id}', app.dateTime(s.date)].join(' • ')),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(app.money(s.total), style: const TextStyle(fontWeight: FontWeight.bold)),
                          if (due > 0.004)
                            Text('${tr('due')}: ${app.money(due)}', style: TextStyle(color: cs.error, fontSize: 12)),
                        ],
                      ),
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PurchaseScreen(id: s.id!))),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}

class _Line {
  final Product product;
  final TextEditingController qty;
  final TextEditingController cost;
  _Line(this.product)
      : qty = TextEditingController(text: '1'),
        cost = TextEditingController(text: numText(product.cost));
  double get q => parseNum(qty.text) ?? 0;
  double get c => parseNum(cost.text) ?? 0;
}

/// A bill from a supplier: adds supplies to stock and (optionally) updates
/// their costs.
class PurchaseForm extends StatefulWidget {
  const PurchaseForm({super.key});

  @override
  State<PurchaseForm> createState() => _PurchaseFormState();
}

class _PurchaseFormState extends State<PurchaseForm> {
  final _lines = <_Line>[];
  final _paid = TextEditingController();
  final _note = TextEditingController();
  Party? _supplier;
  bool _updateCost = true;

  double get _total => r2(_lines.fold(0.0, (a, l) => a + l.q * l.c));

  Future<void> _add() async {
    final p = await showModalBottomSheet<Product>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const FractionallySizedBox(heightFactor: 0.85, child: ProductPicker()),
    );
    if (p != null) setState(() => _lines.add(_Line(p)));
  }

  /// A line without a product: a repair, a service or anything not in stock.
  Future<void> _addWork() async {
    final c = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('add_line')),
        content: TextField(controller: c, autofocus: true, decoration: InputDecoration(labelText: tr('description'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: Text(tr('ok'))),
        ],
      ),
    );
    if (name != null && name.isNotEmpty) setState(() => _lines.add(_Line(Product(name: name))));
  }

  Future<void> _save() async {
    if (_lines.isEmpty) return;
    final total = _total;
    final paid = parseNum(_paid.text) ?? total;
    if (paid < total - 0.004 && _supplier == null) {
      toast(context, tr('supplier'));
      return;
    }
    await Db.savePurchase(
      Purchase(
        date: DateTime.now(),
        partyId: _supplier?.id,
        total: total,
        paid: paid > total ? total : paid,
        note: _note.text.trim().isEmpty ? null : _note.text.trim(),
        items: [
          for (final l in _lines)
            if (l.q != 0) PurchaseItem(productId: l.product.id, name: l.product.name, qty: l.q, cost: l.c),
        ],
      ),
      updateCost: _updateCost,
    );
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: BlueBar(title: Text(tr('new_purchase'))),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        ListTile(
          leading: const Icon(Icons.local_shipping_rounded),
          title: Text(_supplier?.name ?? tr('supplier')),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () async {
            final p = await pickParty(context, 'S');
            if (p != null) setState(() => _supplier = p.id == null ? null : p);
          },
        ),
        const Divider(),
        for (final l in _lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              Expanded(flex: 3, child: Text(l.product.name)),
              const SizedBox(width: 8),
              Expanded(flex: 2, child: NumField(controller: l.qty, label: tr('qty'), onChanged: (_) => setState(() {}))),
              const SizedBox(width: 8),
              Expanded(flex: 2, child: NumField(controller: l.cost, label: tr('cost'), onChanged: (_) => setState(() {}))),
              IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => setState(() => _lines.remove(l))),
            ]),
          ),
        Wrap(spacing: 8, children: [
          TextButton.icon(onPressed: _add, icon: const Icon(Icons.add_rounded), label: Text(tr('add_item'))),
          TextButton.icon(
              onPressed: _addWork, icon: const Icon(Icons.playlist_add_rounded), label: Text(tr('add_line'))),
        ]),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('update_cost')),
          value: _updateCost,
          onChanged: (v) => setState(() => _updateCost = v),
        ),
        NumField(controller: _paid, label: '${tr('paid')} (${app.money(_total)})'),
        const SizedBox(height: 12),
        TextField(controller: _note, decoration: InputDecoration(labelText: tr('note'))),
        const SizedBox(height: 12),
        KV(tr('total'), app.money(_total), bold: true),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _lines.isEmpty ? null : _save,
          icon: const Icon(Icons.check_rounded),
          label: Text(tr('save')),
        ),
      ]),
    );
  }
}

class PurchaseScreen extends StatelessWidget {
  const PurchaseScreen({super.key, required this.id});
  final int id;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: BlueBar(title: Text('${tr('purchase')} #$id')),
      body: FutureBuilder<Purchase?>(
        future: Db.purchase(id),
        builder: (context, snap) {
          final s = snap.data;
          if (s == null) return const Center(child: CircularProgressIndicator());
          return ListView(padding: const EdgeInsets.all(16), children: [
            KV(tr('date'), app.dateTime(s.date)),
            KV(tr('supplier_or_sub'), s.partyName ?? '-'),
            if ((s.note ?? '').isNotEmpty) KV(tr('note'), s.note!),
            const Divider(),
            for (final it in s.items)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(it.name),
                subtitle: Text('${app.number(it.qty)} × ${app.money(it.cost)}'),
                trailing: Text(app.money(it.total)),
              ),
            const Divider(),
            KV(tr('total'), app.money(s.total), bold: true),
            KV(tr('paid'), app.money(s.paid)),
            if (s.total - s.paid > 0.004) KV(tr('due'), app.money(s.total - s.paid), bold: true),
          ]);
        },
      ),
    );
  }
}

/// Bottom-sheet product chooser with search and barcode scan.
class ProductPicker extends StatefulWidget {
  const ProductPicker({super.key});

  @override
  State<ProductPicker> createState() => _ProductPickerState();
}

class _ProductPickerState extends State<ProductPicker> {
  final _q = TextEditingController();
  List<Product> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await Db.products(q: _q.text.trim());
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
              decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: tr('search_or_scan')),
              onChanged: (_) => _load(),
              // Hardware (USB/Bluetooth) scanners type the code and press Enter.
              onSubmitted: (v) async {
                if (v.trim().isEmpty) return;
                final p = await Db.productByBarcode(v.trim());
                if (p != null && context.mounted) Navigator.pop(context, p);
              },
            ),
          ),
          if (hasCameraScan)
            IconButton(
            icon: const Icon(Icons.qr_code_scanner_rounded),
            onPressed: () async {
              final c = await scanBarcode(context);
              if (c == null) return;
              final p = await Db.productByBarcode(c);
              if (!context.mounted) return;
              if (p != null) {
                Navigator.pop(context, p);
              } else {
                toast(context, tr('not_found'));
              }
            },
          ),
          IconButton.filledTonal(
            icon: const Icon(Icons.add_rounded),
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => const ProductForm()));
              _load();
            },
          ),
        ]),
      ),
      Expanded(
        child: ListView(children: [
          for (final p in _items)
            ListTile(
              title: Text(p.name),
              subtitle: Text('${tr('cost')}: ${app.money(p.cost)}'),
              trailing: Text(app.number(p.stock)),
              onTap: () => Navigator.pop(context, p),
            ),
        ]),
      ),
    ]);
  }
}
