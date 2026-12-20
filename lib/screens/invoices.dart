import 'package:flutter/material.dart';

import '../app_state.dart';
import '../db.dart';
import '../models.dart';
import '../restaurant.dart';
import '../widgets.dart';
import 'orders.dart';

class InvoicesScreen extends StatefulWidget {
  const InvoicesScreen({super.key});

  @override
  State<InvoicesScreen> createState() => _InvoicesScreenState();
}

class _InvoicesScreenState extends State<InvoicesScreen> {
  Period _period = Period.today();
  List<Sale> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await Db.sales(_period.from, _period.to);
    if (mounted) setState(() => _items = items);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final total = _items.where((s) => !s.voided).fold<double>(0, (a, s) => a + s.total);
    return Scaffold(
      appBar: BlueBar(title: Text(tr('invoices'))),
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
          title: Text('${tr('invoices_count')}: ${_items.where((s) => !s.voided).length}'),
          trailing: Text(app.money(total), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        ),
        const Divider(height: 1),
        Expanded(
          child: _items.isEmpty
              ? const Empty(icon: Icons.receipt_long_rounded)
              : ListView.separated(
                  itemCount: _items.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final s = _items[i];
                    return ListTile(
                      leading: CircleAvatar(child: Text('${s.id}', style: const TextStyle(fontSize: 12))),
                      title: Text(s.partyName ?? (s.who.isEmpty ? tr('walk_in') : s.who)),
                      subtitle: Text([
                        app.dateTime(s.date),
                        typeName(s.type),
                        tr(s.method),
                        if (app.multiStaff && s.staffName != null) s.staffName!,
                      ].join(' • ')),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(app.money(s.total),
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                decoration: s.voided ? TextDecoration.lineThrough : null,
                              )),
                          if (s.voided)
                            Text(tr('voided'), style: TextStyle(color: cs.error, fontSize: 12))
                          else if (s.due > 0.004)
                            Text('${tr('due')}: ${app.money(s.due)}', style: TextStyle(color: cs.error, fontSize: 12)),
                        ],
                      ),
                      onTap: () async {
                        await Navigator.push(context, MaterialPageRoute(builder: (_) => OrderScreen(id: s.id!)));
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
