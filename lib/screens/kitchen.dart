import 'dart:async';

import 'package:flutter/material.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../app_state.dart';
import '../db.dart';
import '../models.dart';
import '../receipt.dart';
import '../restaurant.dart';
import '../sound.dart';
import '../widgets.dart';

/// The kitchen screen: every round sent and not served yet, oldest first,
/// as tickets the cooks move on with a tap: cooking, then ready. A ticket
/// turns orange, then red, as it waits. Runs on a tablet or a TV in the
/// kitchen; [station] keeps the kitchen's or the counter's tickets.
class KitchenScreen extends StatefulWidget {
  const KitchenScreen({super.key});

  @override
  State<KitchenScreen> createState() => _KitchenScreenState();
}

class _KitchenScreenState extends State<KitchenScreen> {
  List<Sale>? _orders;
  String? _station = 'kitchen';
  bool _showReady = true;
  Timer? _timer;
  int _seen = -1;

  @override
  void initState() {
    super.initState();
    Db.ordersChanged.addListener(_load);
    _load();
    _timer = Timer.periodic(const Duration(seconds: 8), (_) => _load());
    WakelockPlus.enable().catchError((_) {});
  }

  @override
  void dispose() {
    _timer?.cancel();
    Db.ordersChanged.removeListener(_load);
    WakelockPlus.disable().catchError((_) {});
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final o = await Db.kitchenOrders(station: _station, withReady: _showReady);
      final n = o.fold<int>(0, (a, s) => a + s.items.where((i) => i.kitchen == 'new').length);
      // A new round came in: one beep, as a ticket printer would.
      if (_seen >= 0 && n > _seen) Sounds.scan();
      _seen = n;
      if (mounted) setState(() => _orders = o);
    } catch (_) {}
  }

  Future<void> _move(List<SaleItem> items, String state) async {
    await Db.setKitchen([for (final i in items) i.id!], state);
    _load();
  }

  Future<void> _reprint(Sale s) async {
    try {
      final full = await Db.sale(s.id!);
      if (full != null) await printRound(full, s.items);
    } catch (e) {
      if (mounted) toast(context, '${tr('print_failed')}: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final orders = _orders;
    final width = MediaQuery.sizeOf(context).width;
    return Scaffold(
      backgroundColor: Theme.of(context).brightness == Brightness.light ? const Color(0xFFEFF2EE) : null,
      appBar: BlueBar(
        title: Text(tr('kitchen')),
        actions: [
          IconButton(
            tooltip: tr('show_ready'),
            icon: Icon(_showReady ? Icons.visibility_rounded : Icons.visibility_off_rounded),
            onPressed: () {
              setState(() => _showReady = !_showReady);
              _load();
            },
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SegmentedButton<String?>(
              style: SegmentedButton.styleFrom(
                backgroundColor: Colors.white24,
                foregroundColor: Colors.white,
                selectedBackgroundColor: Colors.white,
                selectedForegroundColor: const Color(0xFF1B7F4B),
              ),
              segments: [
                ButtonSegment(value: 'kitchen', icon: Icon(stationIcons['kitchen'], size: 18), label: Text(stationName('kitchen'))),
                ButtonSegment(value: 'counter', icon: Icon(stationIcons['counter'], size: 18), label: Text(stationName('counter'))),
                ButtonSegment(value: null, label: Text(tr('all'))),
              ],
              selected: {_station},
              showSelectedIcon: false,
              onSelectionChanged: (v) {
                setState(() => _station = v.first);
                _load();
              },
            ),
          ),
        ),
      ),
      body: orders == null
          ? const Center(child: CircularProgressIndicator())
          : orders.isEmpty
              ? Empty(icon: Icons.soup_kitchen_rounded, message: tr('kitchen_clear'))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: GridView.builder(
                    padding: const EdgeInsets.all(10),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: width > 1400
                          ? 5
                          : width > 1100
                              ? 4
                              : width > 800
                                  ? 3
                                  : width > 520
                                      ? 2
                                      : 1,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      mainAxisExtent: MediaQuery.textScalerOf(context).scale(320).clamp(320.0, 560.0),
                    ),
                    itemCount: orders.length,
                    itemBuilder: (_, i) => _Ticket(
                      order: orders[i],
                      onMove: _move,
                      onReprint: () => _reprint(orders[i]),
                    ),
                  ),
                ),
    );
  }
}

class _Ticket extends StatelessWidget {
  const _Ticket({required this.order, required this.onMove, required this.onReprint});
  final Sale order;
  final Future<void> Function(List<SaleItem>, String) onMove;
  final VoidCallback onReprint;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final first = order.items.first.sentAt ?? order.date;
    final age = now.difference(first).inMinutes;
    final warn = app.kitchenWarnMinutes;
    final waiting = order.items.where((i) => i.inKitchen).toList();
    final head = waiting.isEmpty
        ? kitchenColors['ready']!
        : age >= warn * 2
            ? const Color(0xFFC62828)
            : age >= warn
                ? const Color(0xFFEF6C00)
                : const Color(0xFF1B7F4B);
    final allCooking = waiting.isNotEmpty && waiting.every((i) => i.kitchen == 'cooking');
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          color: head,
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          child: Row(children: [
            Icon(typeIcons[order.type], color: Colors.white),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(orderPlace(order),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                Text('#${order.ticket}${order.staffName != null && app.multiStaff ? ' · ${order.staffName}' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 12)),
              ]),
            ),
            Text(sinceText(first, now), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
            IconButton(
              tooltip: tr('reprint'),
              icon: const Icon(Icons.print_rounded, color: Colors.white),
              onPressed: onReprint,
            ),
          ]),
        ),
        Expanded(
          child: ListView(padding: const EdgeInsets.symmetric(vertical: 4), children: [
            for (final it in order.items)
              InkWell(
                onTap: () => onMove(
                    [it],
                    switch (it.kitchen) {
                      'new' => 'cooking',
                      'cooking' => 'ready',
                      _ => 'cooking',
                    }),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${app.number(it.qty)}×',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: it.kitchen == 'ready' ? cs.outline : null)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(it.name,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              decoration: it.kitchen == 'ready' ? TextDecoration.lineThrough : null,
                              color: it.kitchen == 'ready' ? cs.outline : null,
                            )),
                        if ((it.note ?? '').isNotEmpty)
                          Text('» ${it.note}', style: TextStyle(color: Colors.red.shade700, fontWeight: FontWeight.bold)),
                        if (it.round > 1) Text('${tr('round')} ${it.round}', style: TextStyle(fontSize: 11, color: cs.outline)),
                      ]),
                    ),
                    Icon(kitchenIcons[it.kitchen], color: kitchenColors[it.kitchen], size: 20),
                  ]),
                ),
              ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.all(8),
          child: waiting.isEmpty
              ? OutlinedButton.icon(
                  onPressed: () => onMove(order.items, 'served'),
                  icon: const Icon(Icons.done_all_rounded),
                  label: Text(tr('mark_served'), maxLines: 1, overflow: TextOverflow.ellipsis),
                )
              : FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: allCooking ? kitchenColors['ready'] : kitchenColors['cooking']),
                  onPressed: () => onMove(waiting, allCooking ? 'ready' : 'cooking'),
                  icon: Icon(allCooking ? Icons.room_service_rounded : Icons.local_fire_department_rounded),
                  label: Text(tr(allCooking ? 'bump_ready' : 'start_cooking'), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
        ),
      ]),
    );
  }
}
