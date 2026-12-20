import 'package:flutter/material.dart';

import '../app_state.dart';
import '../db.dart';
import '../models.dart';
import '../receipt.dart';
import '../restaurant.dart';
import '../sound.dart';
import '../widgets.dart';
import 'clients.dart';
import 'orders.dart';
import 'products.dart';
import 'scanner.dart';
import 'staff.dart';
import 'tables.dart';

/// A menu item in the round being taken, with its kitchen note.
class CartLine {
  final Product product;
  double qty;
  double price;
  String? note;

  /// Who serves it (optional): their commission is counted on it.
  Staff? staff;
  CartLine(this.product, {this.qty = 1, this.staff, this.note}) : price = product.price;
  double get total => qty * price;

  SaleItem toItem() => SaleItem(
        productId: product.id,
        name: product.name,
        qty: qty,
        price: price,
        cost: product.cost,
        note: note,
        staffId: staff?.id,
        commissionPct: staff?.commission ?? 0,
        station: product.station,
      );
}

/// The round being taken: a new order, or more items for an open one.
class Cart extends ChangeNotifier {
  final lines = <CartLine>[];

  /// dine_in, takeaway or delivery.
  String type = app.orderTypesOn.isEmpty ? 'dine_in' : app.orderTypesOn.first;
  DiningTable? table;
  int guests = 2;
  Party? customer;
  String guestName = '';
  String address = '';
  double deliveryFee = app.deliveryFee;
  Staff? driver;
  String note = '';

  /// Who takes the order; given to items as they are added (for commission).
  Staff? staff;

  void setCustomer(Party? p) {
    customer = p;
    address = p?.address ?? '';
    notifyListeners();
  }

  void setStaff(Staff? st) {
    staff = st;
    for (final l in lines) {
      l.staff = st;
    }
    notifyListeners();
  }

  void setType(String t) {
    type = t;
    notifyListeners();
  }

  double get itemsTotal => r2(lines.fold(0.0, (a, l) => a + l.total));
  double get deliveryCharge => type == 'delivery' ? r2(deliveryFee) : 0;
  double get count => lines.fold(0.0, (a, l) => a + l.qty);

  /// What the new lines add to the bill, with tax as the shop charges it.
  double get total {
    final gross = itemsTotal + deliveryCharge;
    final service = type == 'dine_in' ? r2(gross * app.servicePct / 100) : 0.0;
    return app.applyTax(gross + service).$2;
  }

  void add(Product p, {double qty = 1, bool scanned = false}) {
    if (scanned) {
      Sounds.scan();
    } else {
      Sounds.add();
    }
    // Lines typed in (no product) and lines with a note are never merged.
    final i = p.id == null ? -1 : lines.indexWhere((l) => l.product.id == p.id && l.note == null && l.staff?.id == staff?.id);
    if (i >= 0) {
      lines[i].qty += qty;
    } else {
      lines.add(CartLine(p, qty: qty, staff: staff));
    }
    notifyListeners();
  }

  void setQty(CartLine l, double q) {
    if (q <= 0) {
      lines.remove(l);
    } else {
      l.qty = q;
    }
    notifyListeners();
  }

  void clear() {
    lines.clear();
    customer = null;
    guestName = '';
    address = '';
    deliveryFee = app.deliveryFee;
    driver = null;
    note = '';
    table = null;
    guests = 2;
    notifyListeners();
  }

  void changed() => notifyListeners();

  /// The new lines, with the delivery charge as a line of its own so the
  /// bill and the e-invoice show it.
  List<SaleItem> items({bool withFee = true}) => [
        for (final l in lines) l.toItem(),
        if (withFee && deliveryCharge > 0)
          SaleItem(name: tr('delivery_fee'), qty: 1, price: deliveryCharge, cost: 0, station: 'none'),
      ];
}

/// Takes an order from the menu: a new dine-in, takeaway or delivery
/// order, or a new round for an open order ([orderId]).
class SellScreen extends StatefulWidget {
  const SellScreen({super.key, this.orderId, this.table, this.guests, this.type, this.customer, this.reservation});

  /// More items for this open order.
  final int? orderId;

  /// A new dine-in order at this table, for this many guests.
  final DiningTable? table;
  final int? guests;
  final String? type;
  final Party? customer;

  /// The reservation the guests came with: marked seated and linked.
  final Appointment? reservation;

  @override
  State<SellScreen> createState() => _SellScreenState();
}

class _SellScreenState extends State<SellScreen> {
  final cart = Cart();
  final _q = TextEditingController();
  List<Product> _items = [];
  List<String> _cats = [];
  String? _cat;
  Sale? _order;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _start();
    _load();
    Db.productsChanged.addListener(_load);
  }

  @override
  void dispose() {
    Db.productsChanged.removeListener(_load);
    super.dispose();
  }

  Future<void> _start() async {
    if (widget.orderId != null) {
      final o = await Db.sale(widget.orderId!);
      if (mounted) setState(() => _order = o);
      if (o != null) cart.type = o.type;
    } else {
      if (widget.type != null) cart.type = widget.type!;
      if (widget.table != null) {
        cart
          ..type = 'dine_in'
          ..table = widget.table;
      }
      if (widget.guests != null) cart.guests = widget.guests!;
      final c = widget.customer ?? (widget.reservation?.partyId == null ? null : await Db.party(widget.reservation!.partyId!));
      if (c != null && c.id != null) cart.setCustomer(c);
      if (widget.reservation != null && c == null) cart.guestName = widget.reservation!.name;
    }
    cart.setStaff(await defaultStaff());
  }

  Future<void> _load() async {
    final items = await Db.products(q: _q.text.trim(), category: _cat);
    final cats = await Db.categories();
    if (mounted) {
      setState(() {
        _items = items;
        _cats = cats;
      });
    }
  }

  /// A line typed in: anything not on the menu.
  Future<void> _addLine() async {
    final name = TextEditingController();
    final price = TextEditingController();
    final qty = TextEditingController(text: '1');
    var station = 'kitchen';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(tr('add_line')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, autofocus: true, decoration: InputDecoration(labelText: tr('description'))),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: NumField(controller: qty, label: tr('qty'))),
              const SizedBox(width: 8),
              Expanded(child: NumField(controller: price, label: tr('unit_price'))),
            ]),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: station,
              decoration: InputDecoration(labelText: tr('made_at')),
              items: [for (final s in stations) DropdownMenuItem(value: s, child: Text(stationName(s)))],
              onChanged: (v) => setD(() => station = v ?? station),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('ok'))),
          ],
        ),
      ),
    );
    final q = parseNum(qty.text) ?? 1;
    if (ok != true || name.text.trim().isEmpty || q <= 0) return;
    cart.add(Product(name: name.text.trim(), price: parseNum(price.text) ?? 0, station: station), qty: q);
  }

  void _tap(Product p, {bool scanned = false}) {
    if (!p.canOrder) {
      toast(context, '${p.name}: ${tr('sold_out')}');
      return;
    }
    cart.add(p, scanned: scanned);
  }

  Future<void> _byCode(String code) async {
    final p = await Db.productByBarcode(code.trim());
    if (!mounted) return;
    if (p == null) {
      toast(context, tr('not_found'));
    } else {
      _tap(p, scanned: true);
      _q.clear();
      _load();
    }
  }

  Future<void> _scan() async {
    final code = await scanBarcode(context);
    if (code != null) _byCode(code);
  }

  /// Saves the round and sends it to the kitchen; [pay] goes on to take
  /// the payment (a takeaway paid at the counter).
  Future<void> _send({bool pay = false}) async {
    if (cart.lines.isEmpty || _saving) return;
    final order = _order;
    if (order == null) {
      if (cart.type == 'dine_in' && cart.table == null && app.get('tables_required', '1') == '1') {
        final t = await pickTable(context, freeOnly: true);
        if (t == null || !mounted) return;
        cart.table = t;
      }
      if (cart.type == 'delivery' && cart.customer == null) {
        toast(context, tr('customer_required'));
        _details();
        return;
      }
      if (cart.type == 'delivery' && cart.address.trim().isEmpty) {
        toast(context, tr('address_required'));
        _details();
        return;
      }
    }
    if (!app.allowNegativeStock) {
      for (final l in cart.lines) {
        if (l.product.trackStock && l.qty > l.product.stock) {
          toast(context, '${tr('stock_short')} ${l.product.name}');
          return;
        }
      }
    }
    setState(() => _saving = true);
    int id;
    try {
      if (order != null) {
        id = order.id!;
        await Db.addItems(id, cart.items(withFee: false));
      } else {
        if (cart.table != null) {
          // Someone else may have seated guests at this table meanwhile.
          final busy = await Db.tableOrder(cart.table!.id!);
          if (busy != null) {
            await Db.addItems(busy.id!, cart.items(withFee: false));
            id = busy.id!;
          } else {
            id = await _create();
          }
        } else {
          id = await _create();
        }
      }
      final sent = await Db.sendToKitchen(id);
      final saved = await Db.sale(id);
      if (saved != null) {
        try {
          await printRound(saved, sent);
        } catch (e) {
          if (mounted) toast(context, '${tr('print_failed')}: $e');
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        toast(context, e is StateError ? tr('order_closed') : '$e');
      }
      return;
    }
    if (!mounted) return;
    toast(context, tr('sent_to_kitchen'));
    final dineIn = cart.type == 'dine_in';
    cart.clear();
    setState(() => _saving = false);
    if (order != null) {
      Navigator.pop(context, true);
      return;
    }
    if (pay || !dineIn) {
      await Navigator.pushReplacement(
          context, MaterialPageRoute(builder: (_) => OrderScreen(id: id, payNow: pay)), result: true);
      return;
    }
    Navigator.pop(context, true);
  }

  Future<int> _create() async {
    final s = Sale(
      date: DateTime.now(),
      partyId: cart.customer?.id,
      subtotal: 0,
      total: 0,
      paid: 0,
      type: cart.type,
      tableId: cart.type == 'dine_in' ? cart.table?.id : null,
      guests: cart.type == 'dine_in' ? cart.guests : 0,
      staffId: cart.staff?.id,
      guestName: cart.guestName.trim().isEmpty ? null : cart.guestName.trim(),
      address: cart.type == 'delivery' ? cart.address.trim() : null,
      deliveryFee: cart.deliveryCharge,
      driverId: cart.type == 'delivery' ? cart.driver?.id : null,
      note: cart.note.trim().isEmpty ? null : cart.note.trim(),
      servicePct: cart.type == 'dine_in' ? app.servicePct : 0,
      discountPct: cart.customer?.discountPct ?? 0,
      items: cart.items(),
    );
    final id = await Db.createOrder(s);
    if (widget.reservation?.id != null) {
      await Db.setAppointment(widget.reservation!.id!, {'status': 'done', 'order_id': id});
      Db.appointmentsChanged.value++;
    }
    return id;
  }

  /// The order's type, table, guests, customer, address and driver.
  Future<void> _details() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: _DetailsSheet(cart: cart),
      ),
    );
  }

  Future<void> _openCart() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: BlueBar(title: Text(tr(_order == null ? 'cart' : 'add_items'))),
          body: _CartPanel(cart: cart, order: _order, onDetails: _order == null ? _details : null),
          bottomNavigationBar: _SendBar(cart: cart, order: _order, saving: () => _saving, onSend: () async {
            Navigator.pop(context);
            await _send();
          }, onPay: () async {
            Navigator.pop(context);
            await _send(pay: true);
          }),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width > 800;
    final o = _order;
    final grid = Column(children: [
      if (o == null) _OrderBar(cart: cart, onTap: _details) else _ExistingBar(order: o),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: TextField(
          controller: _q,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search_rounded),
            hintText: tr('search_menu'),
            suffixIcon: hasCameraScan ? IconButton(icon: const Icon(Icons.qr_code_scanner_rounded), onPressed: _scan) : null,
          ),
          onChanged: (_) => _load(),
          // Hardware (USB/Bluetooth) scanners type the code and press Enter.
          onSubmitted: _byCode,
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
            ? Center(
                child: TextButton.icon(
                  icon: const Icon(Icons.add_rounded),
                  label: Text(tr('add_product')),
                  onPressed: () async {
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => const ProductForm()));
                    _load();
                  },
                ),
              )
            : ListenableBuilder(
                listenable: cart,
                builder: (context, _) => GridView.builder(
                  padding: const EdgeInsets.all(8),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 160, childAspectRatio: 0.92, mainAxisSpacing: 6, crossAxisSpacing: 6),
                  itemCount: _items.length,
                  itemBuilder: (_, i) {
                    final p = _items[i];
                    final off = !p.canOrder;
                    final inCart = cart.lines.where((l) => l.product.id == p.id).fold(0.0, (a, l) => a + l.qty);
                    return Card(
                      clipBehavior: Clip.antiAlias,
                      color: off ? cs.surfaceContainerHighest : (inCart > 0 ? cs.primaryContainer : null),
                      child: InkWell(
                        onTap: () => _tap(p),
                        onLongPress: () => _askQty(p),
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            Row(children: [
                              Icon(productIcon(p), color: off ? cs.outline : cs.primary, size: 28),
                              const Spacer(),
                              if (inCart > 0)
                                CircleAvatar(
                                  radius: 12,
                                  backgroundColor: cs.primary,
                                  child: Text(app.number(inCart), style: TextStyle(fontSize: 11, color: cs.onPrimary)),
                                ),
                            ]),
                            const SizedBox(height: 4),
                            Expanded(
                              child: Center(
                                child: Text(p.name,
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontWeight: FontWeight.w600, color: off ? cs.outline : null)),
                              ),
                            ),
                            Text(off ? tr('sold_out') : app.money(p.price),
                                textAlign: TextAlign.center,
                                style: TextStyle(color: off ? cs.outline : cs.primary, fontWeight: FontWeight.bold)),
                          ]),
                        ),
                      ),
                    );
                  },
                ),
              ),
      ),
    ]);

    return Scaffold(
      appBar: BlueBar(
        title: Text(o == null ? tr('new_order') : '${tr('add_items')} · #${o.ticket}'),
        actions: [
          IconButton(tooltip: tr('add_line'), icon: const Icon(Icons.playlist_add_rounded), onPressed: _addLine),
        ],
      ),
      body: wide
          ? Row(children: [
              Expanded(flex: 3, child: grid),
              const VerticalDivider(width: 1),
              Expanded(
                flex: 2,
                child: Column(children: [
                  Expanded(child: _CartPanel(cart: cart, order: o, onDetails: o == null ? _details : null)),
                  _SendBar(cart: cart, order: o, saving: () => _saving, onSend: _send, onPay: () => _send(pay: true)),
                ]),
              ),
            ])
          : grid,
      bottomNavigationBar: wide
          ? null
          : ListenableBuilder(
              listenable: cart,
              builder: (context, _) => SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: FilledButton(
                    onPressed: cart.lines.isEmpty ? null : _openCart,
                    style: FilledButton.styleFrom(padding: const EdgeInsets.all(14)),
                    child: Row(children: [
                      Badge(
                        label: Text(app.number(cart.count)),
                        isLabelVisible: cart.lines.isNotEmpty,
                        child: const Icon(Icons.room_service_rounded),
                      ),
                      const SizedBox(width: 16),
                      Expanded(child: Text(tr('review_order'))),
                      Text(app.money(cart.total), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    ]),
                  ),
                ),
              ),
            ),
    );
  }

  Future<void> _askQty(Product p) async {
    final c = TextEditingController(text: '1');
    final q = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(p.name),
        content: NumField(controller: c, label: tr('qty'), autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, parseNum(c.text)), child: Text(tr('ok'))),
        ],
      ),
    );
    if (q == null || q <= 0 || !p.canOrder) return;
    cart.add(p, qty: q);
  }
}

/// The new order's type and where it goes, tap to change.
class _OrderBar extends StatelessWidget {
  const _OrderBar({required this.cart, required this.onTap});
  final Cart cart;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: cart,
      builder: (context, _) {
        final types = app.orderTypesOn;
        final where = switch (cart.type) {
          'dine_in' => cart.table == null ? tr('choose_table') : '${cart.table!.name} · ${cart.guests} ${tr('guests')}',
          'delivery' => cart.customer == null ? tr('choose_client') : '${cart.customer!.name} · ${cart.address}',
          _ => cart.customer?.name ?? (cart.guestName.isEmpty ? tr('guest_name_optional') : cart.guestName),
        };
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (types.length > 1)
              SegmentedButton<String>(
                segments: [
                  for (final t in types) ButtonSegment(value: t, icon: Icon(typeIcons[t], size: 18), label: Text(typeName(t))),
                ],
                selected: {cart.type},
                showSelectedIcon: false,
                onSelectionChanged: (v) => cart.setType(v.first),
              ),
            Card(
              margin: const EdgeInsets.only(top: 8),
              color: cs.secondaryContainer,
              child: ListTile(
                dense: true,
                leading: Icon(typeIcons[cart.type]),
                title: Text(where, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: const Icon(Icons.edit_rounded),
                onTap: onTap,
              ),
            ),
          ]),
        );
      },
    );
  }
}

/// The open order the new items are added to.
class _ExistingBar extends StatelessWidget {
  const _ExistingBar({required this.order});
  final Sale order;

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        color: Theme.of(context).colorScheme.secondaryContainer,
        child: ListTile(
          dense: true,
          leading: Icon(typeIcons[order.type]),
          title: Text('#${order.ticket} · ${orderPlace(order)}'),
          subtitle: Text('${order.items.length} ${tr('items_on_order')} · ${app.money(order.total)}'),
        ),
      );
}

class _DetailsSheet extends StatefulWidget {
  const _DetailsSheet({required this.cart});
  final Cart cart;

  @override
  State<_DetailsSheet> createState() => _DetailsSheetState();
}

class _DetailsSheetState extends State<_DetailsSheet> {
  Cart get cart => widget.cart;
  late final _guest = TextEditingController(text: cart.guestName);
  late final _address = TextEditingController(text: cart.address);
  late final _fee = TextEditingController(text: numText(cart.deliveryFee));
  late final _note = TextEditingController(text: cart.note);

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 10);
    return ListenableBuilder(
      listenable: cart,
      builder: (context, _) => ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
        if (app.orderTypesOn.length > 1)
          SegmentedButton<String>(
            segments: [
              for (final t in app.orderTypesOn)
                ButtonSegment(value: t, icon: Icon(typeIcons[t], size: 18), label: Text(typeName(t))),
            ],
            selected: {cart.type},
            showSelectedIcon: false,
            onSelectionChanged: (v) => cart.setType(v.first),
          ),
        gap,
        if (cart.type == 'dine_in') ...[
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.table_restaurant_rounded),
            title: Text(cart.table?.name ?? tr('choose_table')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () async {
              final t = await pickTable(context, freeOnly: true);
              if (t != null) {
                cart.table = t;
                if (cart.guests > t.seats && t.seats > 0) cart.guests = t.seats;
                cart.changed();
              }
            },
          ),
          Row(children: [
            const Icon(Icons.groups_rounded),
            const SizedBox(width: 16),
            Expanded(child: Text(tr('guests'))),
            IconButton(
              icon: const Icon(Icons.remove_circle_outline_rounded),
              onPressed: cart.guests > 1 ? () => setState(() => cart..guests -= 1..changed()) : null,
            ),
            Text('${cart.guests}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            IconButton(
              icon: const Icon(Icons.add_circle_outline_rounded),
              onPressed: () => setState(() => cart..guests += 1..changed()),
            ),
          ]),
        ],
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.person_rounded),
          title: Text(cart.customer?.name ?? tr(cart.type == 'delivery' ? 'choose_client' : 'customer_optional')),
          subtitle: cart.customer == null ? null : Text(clientLine(cart.customer!)),
          trailing: cart.customer == null
              ? const Icon(Icons.chevron_right_rounded)
              : IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => cart.setCustomer(null)),
          onTap: () async {
            final p = await pickClient(context);
            if (p != null && p.id != null) {
              cart.setCustomer(p);
              _address.text = cart.address;
            }
          },
        ),
        if (cart.type == 'takeaway' && cart.customer == null) ...[
          TextField(
            controller: _guest,
            decoration: InputDecoration(labelText: tr('guest_name'), prefixIcon: const Icon(Icons.badge_outlined)),
            onChanged: (v) => cart.guestName = v,
          ),
          gap,
        ],
        if (cart.type == 'delivery') ...[
          TextField(
            controller: _address,
            decoration: InputDecoration(labelText: tr('address'), prefixIcon: const Icon(Icons.place_rounded)),
            onChanged: (v) => cart.address = v,
          ),
          gap,
          Row(children: [
            Expanded(
              child: NumField(
                controller: _fee,
                label: tr('delivery_fee'),
                onChanged: (v) {
                  cart.deliveryFee = (parseNum(v) ?? 0).clamp(0, double.infinity).toDouble();
                  cart.changed();
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.two_wheeler_rounded),
                label: Text(cart.driver?.name ?? tr('driver')),
                onPressed: () async {
                  final st = await pickStaff(context, drivers: true);
                  if (st != null) {
                    cart.driver = st.id == null ? null : st;
                    cart.changed();
                  }
                },
              ),
            ),
          ]),
          gap,
        ],
        if (app.multiStaff)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.badge_rounded),
            title: Text(tr('served_by')),
            subtitle: Text(cart.staff?.name ?? tr('no_staff')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () async {
              final st = await pickStaff(context);
              if (st != null) cart.setStaff(st.id == null ? null : st);
            },
          ),
        TextField(
          controller: _note,
          decoration: InputDecoration(labelText: tr('order_note'), prefixIcon: const Icon(Icons.sticky_note_2_outlined)),
          onChanged: (v) => cart.note = v,
        ),
        const SizedBox(height: 16),
        FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('done'))),
      ]),
    );
  }
}

/// The round's lines with quantity steppers, and the lines already on the order.
class _CartPanel extends StatelessWidget {
  const _CartPanel({required this.cart, this.order, this.onDetails});
  final Cart cart;
  final Sale? order;
  final VoidCallback? onDetails;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: cart,
      builder: (context, _) {
        final already = order?.items ?? const <SaleItem>[];
        return ListView(children: [
          if (onDetails != null)
            ListTile(
              dense: true,
              leading: Icon(typeIcons[cart.type]),
              title: Text(typeName(cart.type)),
              subtitle: Text([
                if (cart.type == 'dine_in') cart.table?.name ?? tr('choose_table'),
                if (cart.type == 'dine_in') '${cart.guests} ${tr('guests')}',
                if (cart.customer != null) cart.customer!.name else if (cart.guestName.isNotEmpty) cart.guestName,
                if (cart.type == 'delivery' && cart.address.isNotEmpty) cart.address,
              ].join(' · ')),
              trailing: const Icon(Icons.edit_rounded),
              onTap: onDetails,
            ),
          if (already.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(tr('already_ordered'), style: TextStyle(color: cs.outline, fontWeight: FontWeight.bold)),
            ),
            for (final it in already)
              ListTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                title: Text('${app.number(it.qty)} × ${it.name}', style: TextStyle(color: cs.outline)),
                trailing: KitchenPill(it.kitchen),
              ),
            const Divider(),
          ],
          if (cart.lines.isEmpty)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Column(children: [
                Icon(Icons.restaurant_menu_rounded, size: 56, color: cs.outline),
                const SizedBox(height: 8),
                Text(tr('cart_empty'), textAlign: TextAlign.center, style: TextStyle(color: cs.outline)),
              ]),
            ),
          for (final l in cart.lines) ...[_LineTile(cart: cart, line: l), const Divider(height: 1)],
          if (cart.deliveryCharge > 0)
            ListTile(dense: true, title: Text(tr('delivery_fee')), trailing: Text(app.money(cart.deliveryCharge))),
        ]);
      },
    );
  }
}

/// Send to the kitchen, or send and take the payment.
class _SendBar extends StatelessWidget {
  const _SendBar({required this.cart, required this.order, required this.saving, required this.onSend, required this.onPay});
  final Cart cart;
  final Sale? order;
  final bool Function() saving;
  final VoidCallback onSend;
  final VoidCallback onPay;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: cart,
        builder: (context, _) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(children: [
              if (order == null && cart.type != 'dine_in') ...[
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: cart.lines.isEmpty || saving() ? null : onPay,
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.all(14)),
                    icon: const Icon(Icons.payments_rounded),
                    label: Text(tr('send_and_pay')),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                flex: 2,
                child: FilledButton(
                  onPressed: cart.lines.isEmpty || saving() ? null : onSend,
                  style: FilledButton.styleFrom(padding: const EdgeInsets.all(14)),
                  child: Row(children: [
                    const Icon(Icons.soup_kitchen_rounded),
                    const SizedBox(width: 10),
                    Expanded(child: Text(tr('send_to_kitchen'))),
                    Text(app.money(cart.total), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      );
}

/// Notes the kitchen gets most often, one tap away.
const quickNotes = ['qn_no_onion', 'qn_spicy', 'qn_not_spicy', 'qn_extra_sauce', 'qn_no_ice', 'qn_well_done', 'qn_no_salt', 'qn_allergy'];

/// Asks for a line's price and kitchen note; returns false when cancelled.
Future<bool> editLine(BuildContext context, {required String name, required TextEditingController price, required TextEditingController note}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) => AlertDialog(
        title: Text(name),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(
              controller: note,
              autofocus: true,
              decoration: InputDecoration(labelText: tr('item_note_short'), hintText: tr('item_note')),
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final q in quickNotes)
                ActionChip(
                  label: Text(tr(q)),
                  onPressed: () => setD(() {
                    final t = note.text.trim();
                    note.text = t.isEmpty ? tr(q) : '$t, ${tr(q)}';
                  }),
                ),
            ]),
            const SizedBox(height: 12),
            NumField(controller: price, label: tr('unit_price')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('ok'))),
        ],
      ),
    ),
  );
  return ok == true;
}

class _LineTile extends StatelessWidget {
  const _LineTile({required this.cart, required this.line});
  final Cart cart;
  final CartLine line;

  Future<void> _edit(BuildContext context) async {
    final price = TextEditingController(text: app.number(line.price));
    final note = TextEditingController(text: line.note ?? '');
    if (!await editLine(context, name: line.product.name, price: price, note: note)) return;
    line
      ..price = (parseNum(price.text) ?? line.price).clamp(0, double.infinity).toDouble()
      ..note = note.text.trim().isEmpty ? null : note.text.trim();
    cart.changed();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListTile(
      dense: true,
      title: Text(line.product.name, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text([
        '${app.money(line.price)} × ${app.number(line.qty)} = ${app.money(line.total)}',
        if (line.note != null) '» ${line.note!}',
        if (app.multiStaff && line.staff != null) line.staff!.name,
      ].join('  ·  ')),
      onTap: () => _edit(context),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(
            icon: Icon(Icons.remove_circle_outline_rounded, color: cs.primary),
            onPressed: () => cart.setQty(line, line.qty - 1)),
        Text(app.number(line.qty), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        IconButton(
            icon: Icon(Icons.add_circle_outline_rounded, color: cs.primary),
            onPressed: () => cart.setQty(line, line.qty + 1)),
      ]),
    );
  }
}
