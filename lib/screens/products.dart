import 'package:flutter/material.dart';

import '../app_state.dart';
import '../db.dart';
import '../restaurant.dart';
import '../models.dart';
import '../widgets.dart';
import 'scanner.dart';

/// An icon for an item on the menu, from its name and category.
IconData productIcon(Product p) {
  final n = '${p.name} ${p.category ?? ''}'.toLowerCase();
  bool has(List<String> w) => w.any(n.contains);
  if (has(['coffee', 'tea', 'latte', 'espresso', 'قهوة', 'شاي', 'لاتيه', 'كرك'])) return Icons.local_cafe_rounded;
  if (has(['juice', 'drink', 'water', 'soda', 'cola', 'pepsi', 'lemon', 'mojito', 'عصير', 'مشروب', 'ماء', 'مياه', 'بيبسي', 'ليمون', 'مشروبات'])) {
    return Icons.local_drink_rounded;
  }
  if (has(['pizza', 'بيتزا'])) return Icons.local_pizza_rounded;
  if (has(['burger', 'sandwich', 'shawarma', 'برجر', 'ساندويتش', 'شاورما'])) return Icons.lunch_dining_rounded;
  if (has(['cake', 'dessert', 'ice', 'kunafa', 'حلى', 'حلويات', 'كيك', 'آيس', 'كنافة', 'أم علي'])) return Icons.icecream_rounded;
  if (has(['salad', 'soup', 'سلطة', 'شوربة', 'حمص', 'متبل', 'مقبلات', 'starter', 'appetizer'])) return Icons.soup_kitchen_rounded;
  if (has(['rice', 'kabsa', 'mandi', 'biryani', 'رز', 'أرز', 'كبسة', 'مندي', 'برياني', 'مظبي'])) return Icons.rice_bowl_rounded;
  if (has(['grill', 'kebab', 'chicken', 'meat', 'steak', 'مشاوي', 'كباب', 'دجاج', 'لحم', 'شيش', 'كفتة'])) return Icons.outdoor_grill_rounded;
  if (has(['fries', 'بطاطس'])) return Icons.fastfood_rounded;
  if (has(['fish', 'shrimp', 'سمك', 'روبيان', 'جمبري'])) return Icons.set_meal_rounded;
  if (p.trackStock) return Icons.inventory_2_rounded;
  return Icons.restaurant_rounded;
}

class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key, this.lowOnly = false});
  final bool lowOnly;

  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> {
  final _q = TextEditingController();
  List<Product> _items = [];
  List<String> _cats = [];
  String? _cat;
  late bool _low = widget.lowOnly;

  @override
  void initState() {
    super.initState();
    Db.productsChanged.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    Db.productsChanged.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final items = await Db.products(q: _q.text.trim(), category: _cat, lowOnly: _low);
    final cats = await Db.categories();
    if (mounted) {
      setState(() {
        _items = items;
        _cats = cats;
      });
    }
  }

  Future<void> _edit([Product? p]) async {
    final saved = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => ProductForm(product: p)));
    if (saved == true) _load();
  }

  Future<void> _scan() async {
    final code = await scanBarcode(context);
    if (code == null || !mounted) return;
    final p = await Db.productByBarcode(code);
    if (!mounted) return;
    if (p != null) {
      _edit(p);
    } else {
      final saved = await Navigator.push<bool>(
          context, MaterialPageRoute(builder: (_) => ProductForm(product: Product(name: '', barcode: code))));
      if (saved == true) _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: BlueBar(
        title: Text(tr(_low ? 'low_stock' : 'products')),
        actions: [
          IconButton(
            tooltip: tr('low_stock'),
            icon: Icon(_low ? Icons.warning_amber_rounded : Icons.warning_amber_rounded),
            onPressed: () {
              setState(() => _low = !_low);
              _load();
            },
          ),
          if (hasCameraScan)
            IconButton(tooltip: tr('scan'), icon: const Icon(Icons.qr_code_scanner_rounded), onPressed: _scan),
        ],
      ),
      floatingActionButton: FloatingActionButton(onPressed: () => _edit(), child: const Icon(Icons.add_rounded)),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: TextField(
            controller: _q,
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: tr('search_or_scan')),
            onChanged: (_) => _load(),
          ),
        ),
        if (_cats.isNotEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(children: [
              for (final c in [null, ..._cats])
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ChoiceChip(
                    label: Text(c ?? tr('all')),
                    selected: _cat == c,
                    onSelected: (_) {
                      setState(() => _cat = c);
                      _load();
                    },
                  ),
                ),
            ]),
          ),
        Expanded(
          child: _items.isEmpty
              ? const Empty(icon: Icons.restaurant_menu_rounded)
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 80),
                  itemCount: _items.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final p = _items[i];
                    return ListTile(
                      onTap: () => _edit(p),
                      leading: CircleAvatar(
                        backgroundColor: p.available ? null : cs.surfaceContainerHighest,
                        child: Icon(productIcon(p), size: 20, color: p.available ? null : cs.outline),
                      ),
                      title: Text(p.name,
                          style: TextStyle(
                              decoration: p.available ? null : TextDecoration.lineThrough,
                              color: p.available ? null : cs.outline)),
                      subtitle: Text([
                        if ((p.category ?? '').isNotEmpty) p.category!,
                        stationName(p.station),
                        if (!p.available) tr('sold_out'),
                        if (!p.onlineMenu) tr('not_on_qr'),
                        if (p.trackStock) '${tr('stock')}: ${app.number(p.stock)} ${p.unit ?? ''}',
                      ].join(' • ')),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(app.money(p.price), style: const TextStyle(fontWeight: FontWeight.bold)),
                        const SizedBox(width: 4),
                        Tooltip(
                          message: tr('available_now'),
                          child: Switch(
                            value: p.available,
                            onChanged: (v) async {
                              await Db.setAvailable(p.id!, v);
                              _load();
                            },
                          ),
                        ),
                      ]),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}

class ProductForm extends StatefulWidget {
  const ProductForm({super.key, this.product});
  final Product? product;

  @override
  State<ProductForm> createState() => _ProductFormState();
}

class _ProductFormState extends State<ProductForm> {
  final _form = GlobalKey<FormState>();
  late final Product p = widget.product ?? Product(name: '');
  late final _name = TextEditingController(text: p.name);
  late final _barcode = TextEditingController(text: p.barcode ?? '');
  late final _cat = TextEditingController(text: p.category ?? '');
  late final _price = TextEditingController(text: numText(p.price));
  late final _desc = TextEditingController(text: p.description ?? '');
  late String _station = p.station;
  late bool _available = p.available;
  late bool _online = p.onlineMenu;
  late final _cost = TextEditingController(text: numText(p.cost));
  late final _stock = TextEditingController(text: numText(p.stock));
  late final _unit = TextEditingController(text: p.unit ?? '');
  late final _low = TextEditingController(text: numText(p.lowStock));
  late bool _track = p.trackStock;
  List<String> _cats = [];

  @override
  void initState() {
    super.initState();
    Db.categories().then((c) => mounted ? setState(() => _cats = c) : null);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    p
      ..name = _name.text.trim()
      ..barcode = _barcode.text.trim()
      ..category = _cat.text.trim()
      ..price = parseNum(_price.text) ?? 0
      ..description = _desc.text.trim()
      ..station = _station
      ..available = _available
      ..onlineMenu = _online
      ..cost = parseNum(_cost.text) ?? 0
      ..stock = parseNum(_stock.text) ?? 0
      ..unit = _unit.text.trim()
      ..lowStock = parseNum(_low.text) ?? 0
      ..trackStock = _track;
    if (p.barcode!.isNotEmpty) {
      final other = await Db.productByBarcode(p.barcode!);
      if (other != null && other.id != p.id) {
        if (mounted) toast(context, '${tr('barcode')}: ${other.name}');
        return;
      }
    }
    await Db.saveProduct(p);
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> _delete() async {
    if (!await confirm(context, tr('confirm_delete'))) return;
    await Db.deleteProduct(p.id!);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 12, width: 12);
    return Scaffold(
      appBar: BlueBar(
        title: Text(tr(p.id == null ? 'add_product' : 'edit_product')),
        actions: [if (p.id != null) IconButton(icon: const Icon(Icons.delete_outline_rounded), onPressed: _delete)],
      ),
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
          TextFormField(
            controller: _barcode,
            decoration: InputDecoration(
              labelText: tr('barcode'),
              suffixIcon: !hasCameraScan
                  ? null
                  : IconButton(
                icon: const Icon(Icons.qr_code_scanner_rounded),
                onPressed: () async {
                  final c = await scanBarcode(context);
                  if (c != null) _barcode.text = c;
                },
              ),
            ),
          ),
          gap,
          Autocomplete<String>(
            initialValue: TextEditingValue(text: _cat.text),
            optionsBuilder: (v) => _cats.where((c) => c.contains(v.text)),
            onSelected: (v) => _cat.text = v,
            fieldViewBuilder: (context, ctl, focus, onSubmit) => TextFormField(
              controller: ctl,
              focusNode: focus,
              decoration: InputDecoration(labelText: tr('category')),
              onChanged: (v) => _cat.text = v,
            ),
          ),
          gap,
          TextFormField(
            controller: _desc,
            maxLines: 2,
            decoration: InputDecoration(labelText: tr('description_menu'), hintText: tr('description_hint')),
          ),
          gap,
          Row(children: [
            Expanded(child: NumField(controller: _price, label: tr('price'), required: true)),
            gap,
            Expanded(child: NumField(controller: _cost, label: tr('cost'))),
          ]),
          gap,
          Text(tr('made_at'), style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          SegmentedButton<String>(
            segments: [
              for (final st in stations)
                ButtonSegment(value: st, icon: Icon(stationIcons[st], size: 18), label: Text(stationName(st))),
            ],
            selected: {_station},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _station = v.first),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(tr('station_hint_$_station'), style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.outline)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.check_circle_outline_rounded),
            title: Text(tr('available_now')),
            subtitle: Text(tr('available_hint')),
            value: _available,
            onChanged: (v) => setState(() => _available = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.qr_code_2_rounded),
            title: Text(tr('on_qr_menu')),
            value: _online,
            onChanged: (v) => setState(() => _online = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.inventory_2_rounded),
            title: Text(tr('track_stock')),
            subtitle: Text(tr('supply_hint')),
            value: _track,
            onChanged: (v) => setState(() => _track = v),
          ),
          if (_track) ...[
            Row(children: [
              Expanded(child: NumField(controller: _stock, label: tr('stock'))),
              gap,
              Expanded(child: TextFormField(controller: _unit, decoration: InputDecoration(labelText: tr('unit')))),
            ]),
            gap,
            NumField(controller: _low, label: tr('low_stock_alert')),
          ],
          const SizedBox(height: 24),
          FilledButton.icon(onPressed: _save, icon: const Icon(Icons.check_rounded), label: Text(tr('save'))),
        ]),
      ),
    );
  }
}
