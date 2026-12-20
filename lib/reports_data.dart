import 'app_state.dart';
import 'db.dart';
import 'restaurant.dart';
import 'models.dart';

/// A report section: a title and its (label, value) rows.
typedef Section = (String, List<(String, String)>);

/// The reports listed on the Reports page besides the summary and
/// commissions, which have their own screens.
const reportKinds = [
  'orders_report',
  'menu_report',
  'tables_report',
  'deliveries_report',
  'staff_report',
  'clients_report',
  'sales_report',
  'product_profit',
  'tax_report',
  'expense_report',
  'purchase_report',
  'receivables',
  'payables',
  'inventory_report',
];

/// Reports that show the current state rather than a period.
const snapshotReports = {'receivables', 'payables', 'inventory_report'};

/// Restaurant reports shown first on the Reports page.
const restaurantReports = [
  'orders_report',
  'menu_report',
  'tables_report',
  'deliveries_report',
  'staff_report',
  'clients_report',
];

double _n(Object? v) => (v as num?)?.toDouble() ?? 0;
String _m(Object? v) => app.money(_n(v));
String _pct(double part, double whole) => whole == 0 ? '' : ' (${(part / whole * 100).toStringAsFixed(1)}%)';

/// The financial summary: sales, profit, purchases and balances.
List<Section> summarySections(Report r) => [
      (tr('sales'), [
        (tr('invoices_count'), '${r.count}'),
        (tr('sales'), app.money(r.sales)),
        (tr('discount'), app.money(r.discount)),
        (tr('tax'), app.money(r.tax)),
        (tr('revenue'), app.money(r.sales - r.tax)),
        (tr('collected'), app.money(r.collected)),
      ]),
      (tr('profit'), [
        (tr('revenue'), app.money(r.sales - r.tax)),
        (tr('cogs'), '- ${app.money(r.cogs)}'),
        (tr('gross_profit'), app.money(r.gross)),
        (tr('expenses'), '- ${app.money(r.expenses)}'),
        (tr('net_profit'), app.money(r.net)),
      ]),
      (tr('purchases'), [(tr('purchases'), app.money(r.purchases))]),
      (tr('balance'), [
        (tr('receivable'), app.money(r.receivable)),
        (tr('payable'), app.money(r.payable)),
        (tr('stock_cost'), app.money(r.stockCost)),
        (tr('stock_value'), app.money(r.stockValue)),
      ]),
      if (r.top.isNotEmpty)
        (tr('top_products'), [for (final t in r.top) ('${t.$1} (${app.number(t.$2)})', app.money(t.$3))]),
      if (r.expenseByCategory.isNotEmpty)
        (tr('expenses_by_cat'), [for (final e in r.expenseByCategory) (e.$1, app.money(e.$2))]),
    ];

/// The report title with its date or period, for the PDF.
String reportTitle(String kind, DateTime from, DateTime to) => snapshotReports.contains(kind)
    ? '${tr(kind)} ${app.date(DateTime.now())}'
    : '${tr(kind)} ${app.date(from)} - ${app.date(to.subtract(const Duration(days: 1)))}';

/// The sections of report [kind] for [from]..[to] (to exclusive).
Future<List<Section>> reportSections(String kind, DateTime from, DateTime to) async {
  final d = await Db.db;
  final a = [from.toIso8601String(), to.toIso8601String()];
  switch (kind) {
    case 'financial_summary':
      return summarySections(await Db.report(from, to));

    case 'sales_report':
      final (series, monthly) = await Db.series(from, to);
      final totals = (await d.rawQuery(
              'SELECT COUNT(*) c, SUM(total) t, SUM(tax) x, SUM(discount) dis, SUM(paid) p '
              'FROM sales WHERE voided=0 AND billed=1 AND date>=? AND date<?',
              a))
          .first;
      final byMethod = await d.rawQuery(
          "SELECT COALESCE(NULLIF(method,''),'cash') k, COUNT(*) c, SUM(total) t FROM sales "
          'WHERE voided=0 AND billed=1 AND date>=? AND date<? GROUP BY k ORDER BY t DESC',
          a);
      final byCustomer = await d.rawQuery(
          'SELECT p.name k, COUNT(*) c, SUM(s.total) t FROM sales s LEFT JOIN parties p ON p.id=s.party_id '
          'WHERE s.voided=0 AND s.billed=1 AND s.date>=? AND s.date<? GROUP BY s.party_id ORDER BY t DESC LIMIT 50',
          a);
      final voided = (await d.rawQuery(
              'SELECT COUNT(*) c, SUM(total) t FROM sales WHERE voided=1 AND date>=? AND date<?', a))
          .first;
      final count = (totals['c'] as int?) ?? 0;
      return [
        (tr('sales'), [
          (tr('invoices_count'), '$count'),
          (tr('total'), _m(totals['t'])),
          (tr('discount'), _m(totals['dis'])),
          (tr('tax'), _m(totals['x'])),
          (tr('collected'), _m(totals['p'])),
          (tr('due'), app.money(_n(totals['t']) - _n(totals['p']))),
          (tr('avg_invoice'), app.money(count == 0 ? 0 : _n(totals['t']) / count)),
        ]),
        (tr(monthly ? 'sales_by_month' : 'sales_by_day'), [
          for (final x in series)
            if (x.$2 != 0) (monthly ? '${x.$1.year}/${x.$1.month.toString().padLeft(2, '0')}' : app.date(x.$1), app.money(x.$2)),
        ]),
        (tr('by_method'), [for (final r in byMethod) ('${tr(r['k'] as String)} (${r['c']})', _m(r['t']))]),
        (tr('by_customer'), [
          for (final r in byCustomer) ('${(r['k'] as String?) ?? tr('walk_in')} (${r['c']})', _m(r['t'])),
        ]),
        (tr('voided'), [(tr('invoices_count'), '${voided['c'] ?? 0}'), (tr('total'), _m(voided['t']))]),
      ];

    case 'product_profit':
      final rows = await d.rawQuery(
          'SELECT i.name, SUM(i.qty) q, SUM(${Db.netLine}) t, SUM(i.qty*i.cost) c '
          'FROM sale_items i JOIN sales s ON s.id=i.sale_id WHERE s.voided=0 AND s.billed=1 AND s.date>=? AND s.date<? '
          'GROUP BY i.name ORDER BY (t-c) DESC',
          a);
      var revenue = 0.0, cost = 0.0;
      for (final r in rows) {
        revenue += _n(r['t']);
        cost += _n(r['c']);
      }
      return [
        (tr('profit'), [
          (tr('revenue'), app.money(revenue)),
          (tr('cogs'), app.money(cost)),
          (tr('gross_profit'), app.money(revenue - cost) + _pct(revenue - cost, revenue)),
        ]),
        (tr('profit_by_product'), [
          for (final r in rows)
            ('${r['name']} (${app.number(_n(r['q']))})',
                app.money(_n(r['t']) - _n(r['c'])) + _pct(_n(r['t']) - _n(r['c']), _n(r['t']))),
        ]),
      ];

    case 'tax_report':
      final t = (await d.rawQuery(
              'SELECT COUNT(*) c, SUM(total) t, SUM(tax) x FROM sales WHERE voided=0 AND billed=1 AND date>=? AND date<?', a))
          .first;
      final monthly = to.difference(from).inDays > 62;
      final len = monthly ? 7 : 10;
      final rows = await d.rawQuery(
          'SELECT substr(date,1,$len) k, SUM(total) t, SUM(tax) x FROM sales '
          'WHERE voided=0 AND billed=1 AND date>=? AND date<? GROUP BY k ORDER BY k',
          a);
      return [
        (tr('tax_report'), [
          (tr('invoices_count'), '${t['c'] ?? 0}'),
          (tr('taxable_amount'), app.money(_n(t['t']) - _n(t['x']))),
          (tr('tax'), _m(t['x'])),
          (tr('total_with_tax'), _m(t['t'])),
          if (app.taxNumber.isNotEmpty) (tr(app.country == 'SA' ? 'vat_number' : 'tax_number'), app.taxNumber),
        ]),
        (tr(monthly ? 'tax_by_month' : 'tax_by_day'), [
          for (final r in rows)
            ((r['k'] as String).replaceAll('-', '/'), '${_m(r['x'])}  /  ${app.money(_n(r['t']) - _n(r['x']))}'),
        ]),
      ];

    case 'expense_report':
      final byCat = await d.rawQuery(
          "SELECT COALESCE(NULLIF(category,''),'-') c, COUNT(*) n, SUM(amount) t FROM expenses "
          'WHERE date>=? AND date<? GROUP BY c ORDER BY t DESC',
          a);
      final all = await d.rawQuery(
          'SELECT date, category, note, amount FROM expenses WHERE date>=? AND date<? ORDER BY date DESC', a);
      final total = byCat.fold(0.0, (s, r) => s + _n(r['t']));
      return [
        (tr('expenses_by_cat'), [
          for (final r in byCat) ('${r['c']} (${r['n']})', _m(r['t']) + _pct(_n(r['t']), total)),
          (tr('total'), app.money(total)),
        ]),
        (tr('expenses'), [
          for (final r in all)
            ([
              app.date(DateTime.parse(r['date'] as String)),
              if ((r['category'] as String? ?? '').isNotEmpty) r['category'],
              if ((r['note'] as String? ?? '').isNotEmpty) r['note'],
            ].join(' · '), _m(r['amount'])),
        ]),
      ];

    case 'purchase_report':
      final bySupplier = await d.rawQuery(
          'SELECT p.name k, COUNT(*) c, SUM(u.total) t, SUM(u.paid) p FROM purchases u '
          'LEFT JOIN parties p ON p.id=u.party_id WHERE u.date>=? AND u.date<? GROUP BY u.party_id ORDER BY t DESC',
          a);
      final top = await d.rawQuery(
          'SELECT i.name, SUM(i.qty) q, SUM(i.qty*i.cost) t FROM purchase_items i JOIN purchases u ON u.id=i.purchase_id '
          'WHERE u.date>=? AND u.date<? GROUP BY i.name ORDER BY t DESC LIMIT 50',
          a);
      final total = bySupplier.fold(0.0, (s, r) => s + _n(r['t']));
      final paid = bySupplier.fold(0.0, (s, r) => s + _n(r['p']));
      return [
        (tr('purchases'), [
          (tr('invoices_count'), '${bySupplier.fold(0, (s, r) => s + ((r['c'] as int?) ?? 0))}'),
          (tr('total'), app.money(total)),
          (tr('paid'), app.money(paid)),
          (tr('due'), app.money(total - paid)),
        ]),
        (tr('by_supplier'), [
          for (final r in bySupplier) ('${(r['k'] as String?) ?? '-'} (${r['c']})', _m(r['t'])),
        ]),
        (tr('items'), [for (final r in top) ('${r['name']} (${app.number(_n(r['q']))})', _m(r['t']))]),
      ];

    case 'orders_report':
      // Bills in the period: by kind of order, by hour, and how fast the kitchen was.
      final byType = await d.rawQuery(
          'SELECT order_type k, COUNT(*) c, SUM(guests) g, SUM(total) t FROM sales '
          'WHERE voided=0 AND billed=1 AND date>=? AND date<? GROUP BY order_type ORDER BY t DESC',
          a);
      final t = (await d.rawQuery(
              'SELECT COUNT(*) c, SUM(total) t, SUM(guests) g, '
              "AVG(CASE WHEN done_at IS NOT NULL AND order_type='dine_in' THEN (julianday(done_at)-julianday(date))*1440 END) seat, "
              "AVG(CASE WHEN ready_at IS NOT NULL THEN (julianday(ready_at)-julianday(date))*1440 END) ready, "
              "SUM(CASE WHEN source='qr' THEN 1 ELSE 0 END) qr "
              'FROM sales WHERE voided=0 AND billed=1 AND date>=? AND date<?',
              a))
          .first;
      final byHour = await d.rawQuery(
          'SELECT substr(date,12,2) h, COUNT(*) c, SUM(total) t FROM sales '
          'WHERE voided=0 AND billed=1 AND date>=? AND date<? GROUP BY h ORDER BY h',
          a);
      final open = await d.rawQuery(
          "SELECT s.id, s.order_type k, s.date d, s.total t, tb.name tb FROM sales s LEFT JOIN dining_tables tb ON tb.id=s.table_id "
          "WHERE s.voided=0 AND s.status<>'done' ORDER BY s.date LIMIT 60");
      final count = (t['c'] as int?) ?? 0;
      final guests = _n(t['g']);
      String mins(Object? v) => v == null ? '-' : '${_n(v).round()} ${tr('min')}';
      return [
        (tr('orders_report'), [
          (tr('invoices_count'), '$count'),
          (tr('total'), _m(t['t'])),
          (tr('avg_invoice'), app.money(count == 0 ? 0 : _n(t['t']) / count)),
          (tr('guests'), app.number(guests)),
          (tr('avg_per_guest'), guests == 0 ? '-' : app.money(_n(byType.where((r) => r['k'] == 'dine_in').firstOrNull?['t']) / guests)),
          (tr('qr_orders'), '${app.number(_n(t['qr']))}${_pct(_n(t['qr']), count.toDouble())}'),
          (tr('avg_ready_time'), mins(t['ready'])),
          (tr('avg_table_time'), mins(t['seat'])),
        ]),
        (tr('by_type'), [
          for (final r in byType)
            ('${typeName(r['k'] as String?)} (${r['c']})', _m(r['t']) + _pct(_n(r['t']), _n(t['t']))),
        ]),
        (tr('by_hour'), [
          for (final r in byHour) ('${r['h']}:00 (${r['c']})', _m(r['t'])),
        ]),
        (tr('open_orders'), [
          for (final r in open)
            ('#${ticketOf(r['id'] as int)}  ${r['tb'] ?? typeName(r['k'] as String?)}',
                '${app.dateTime(DateTime.parse(r['d'] as String))}  ·  ${_m(r['t'])}'),
        ]),
      ];

    case 'menu_report':
      // What sold: every dish and drink, and each category's share.
      final rows = await d.rawQuery(
          'SELECT i.name n, SUM(i.qty) q, SUM(${Db.netLine}) t FROM sale_items i JOIN sales s ON s.id=i.sale_id '
          'WHERE s.voided=0 AND s.billed=1 AND i.product_id IS NOT NULL AND s.date>=? AND s.date<? GROUP BY i.name ORDER BY q DESC',
          a);
      final byCat = await d.rawQuery(
          "SELECT COALESCE(NULLIF(pr.category,''),'-') c, SUM(i.qty) q, SUM(${Db.netLine}) t FROM sale_items i "
          'JOIN sales s ON s.id=i.sale_id LEFT JOIN products pr ON pr.id=i.product_id '
          'WHERE s.voided=0 AND s.billed=1 AND i.product_id IS NOT NULL AND s.date>=? AND s.date<? GROUP BY c ORDER BY t DESC',
          a);
      final byStation = await d.rawQuery(
          'SELECT i.station k, SUM(i.qty) q, SUM(${Db.netLine}) t FROM sale_items i JOIN sales s ON s.id=i.sale_id '
          'WHERE s.voided=0 AND s.billed=1 AND s.date>=? AND s.date<? GROUP BY i.station ORDER BY t DESC',
          a);
      final total = byCat.fold(0.0, (x, r) => x + _n(r['t']));
      final sold = await d.rawQuery('SELECT DISTINCT i.product_id id FROM sale_items i JOIN sales s ON s.id=i.sale_id '
          'WHERE s.voided=0 AND s.billed=1 AND s.date>=? AND s.date<?', a);
      final ids = {for (final r in sold) r['id']};
      final never = (await Db.products(supplies: false)).where((p) => !ids.contains(p.id)).toList();
      return [
        (tr('category'), [
          for (final r in byCat) ('${r['c']} (${app.number(_n(r['q']))})', _m(r['t']) + _pct(_n(r['t']), total)),
          (tr('total'), app.money(total)),
        ]),
        (tr('made_at'), [for (final r in byStation) ('${stationName(r['k'] as String?)} (${app.number(_n(r['q']))})', _m(r['t']))]),
        (tr('best_sellers'), [for (final r in rows) ('${r['n']} (${app.number(_n(r['q']))})', _m(r['t']))]),
        if (never.isNotEmpty) (tr('not_sold'), [for (final p in never) (p.name, app.money(p.price))]),
      ];

    case 'tables_report':
      final rows = await d.rawQuery(
          "SELECT COALESCE(tb.name, '-') n, COUNT(*) c, SUM(s.guests) g, SUM(s.total) t, "
          'AVG(CASE WHEN s.done_at IS NOT NULL THEN (julianday(s.done_at)-julianday(s.date))*1440 END) m '
          "FROM sales s LEFT JOIN dining_tables tb ON tb.id=s.table_id WHERE s.voided=0 AND s.billed=1 AND s.order_type='dine_in' "
          'AND s.date>=? AND s.date<? GROUP BY s.table_id ORDER BY t DESC',
          a);
      final res = await d.rawQuery(
          "SELECT status s, COUNT(*) c, SUM(guests) g FROM appointments WHERE kind='reservation' AND start>=? AND start<? GROUP BY status",
          a);
      return [
        (tr('tables'), [
          for (final r in rows)
            ('${r['n']} (${r['c']})',
                '${app.number(_n(r['g']))} ${tr('guests')}  ·  ${_m(r['t'])}${r['m'] == null ? '' : '  ·  ${_n(r['m']).round()} ${tr('min')}'}'),
        ]),
        (tr('reservations'), [
          for (final st in Appointment.statuses)
            for (final r in res.where((r) => r['s'] == st)) ('${tr('st_$st')} (${r['c']})', '${app.number(_n(r['g']))} ${tr('guests')}'),
        ]),
      ];

    case 'deliveries_report':
      final t = (await d.rawQuery(
              "SELECT COUNT(*) c, SUM(delivery_fee) f, SUM(total) t, "
              'AVG(CASE WHEN done_at IS NOT NULL THEN (julianday(done_at)-julianday(date))*1440 END) m '
              "FROM sales WHERE voided=0 AND billed=1 AND order_type='delivery' AND date>=? AND date<?",
              a))
          .first;
      final byDriver = await d.rawQuery(
          "SELECT COALESCE(st.name, '-') n, COUNT(*) c, SUM(s.delivery_fee) f, SUM(s.total) t FROM sales s "
          "LEFT JOIN staff st ON st.id=s.driver_id WHERE s.voided=0 AND s.billed=1 AND s.order_type='delivery' "
          'AND s.date>=? AND s.date<? GROUP BY s.driver_id ORDER BY c DESC',
          a);
      final byArea = await d.rawQuery(
          "SELECT COALESCE(NULLIF(address,''),'-') k, COUNT(*) c, SUM(total) t FROM sales WHERE voided=0 AND billed=1 "
          "AND order_type='delivery' AND date>=? AND date<? GROUP BY k ORDER BY c DESC LIMIT 30",
          a);
      return [
        (tr('deliveries'), [
          (tr('orders'), '${t['c'] ?? 0}'),
          (tr('total'), _m(t['t'])),
          (tr('delivery_fee'), _m(t['f'])),
          (tr('avg_delivery_time'), t['m'] == null ? '-' : '${_n(t['m']).round()} ${tr('min')}'),
        ]),
        (tr('driver'), [for (final r in byDriver) ('${r['n']} (${r['c']})', '${_m(r['f'])}  ·  ${_m(r['t'])}')]),
        (tr('address'), [for (final r in byArea) ('${r['k']} (${r['c']})', _m(r['t']))]),
      ];

    case 'staff_report':
      // Per staff member: orders taken and what they brought in.
      final money = await d.rawQuery(
          'SELECT COALESCE(st.name, \'-\') n, COUNT(*) c, SUM(s.guests) p, SUM(s.total-s.tax) r '
          'FROM sales s LEFT JOIN staff st ON st.id=s.staff_id WHERE s.voided=0 AND s.billed=1 AND s.date>=? AND s.date<? '
          'GROUP BY s.staff_id ORDER BY r DESC',
          a);
      final staff = await Db.staff();
      final com = await Db.commissions(from, to);
      return [
        (tr('served_by'), [
          for (final r in money) ('${r['n']} (${r['c']})', '${app.number(_n(r['p']))} ${tr('guests')}  ·  ${_m(r['r'])}'),
        ]),
        if (com.any((c) => c.commission > 0))
          (tr('commissions'), [for (final c in com) if (c.commission > 0) (c.name, app.money(c.commission))]),
        (tr('staff'), [
          for (final st in staff) ('${st.name} · ${tr('role_${st.role}')}', st.salary > 0 ? app.money(st.salary) : ''),
          if (staff.any((x) => x.salary > 0))
            (tr('salary'), app.money(staff.fold(0.0, (x, st) => x + st.salary))),
        ]),
      ];

    case 'clients_report':
      final top = await d.rawQuery(
          'SELECT p.name n, p.code f, COUNT(s.id) c, SUM(s.total) t, p.balance b FROM sales s '
          'JOIN parties p ON p.id=s.party_id WHERE s.voided=0 AND s.billed=1 AND s.date>=? AND s.date<? '
          'GROUP BY s.party_id ORDER BY t DESC LIMIT 30',
          a);
      final all = (await d.rawQuery("SELECT COUNT(*) c FROM parties WHERE kind='C'")).first;
      final active = (await d.rawQuery(
              'SELECT COUNT(DISTINCT party_id) c FROM sales WHERE voided=0 AND billed=1 AND party_id IS NOT NULL AND date>=? AND date<?', a))
          .first;
      final prepaid = (await d.rawQuery("SELECT SUM(-balance) t FROM parties WHERE kind='C' AND balance<0")).first;
      final topups = (await d.rawQuery(
              "SELECT SUM(CASE WHEN kind='topup' THEN amount ELSE 0 END) t, SUM(CASE WHEN kind='bonus' THEN amount ELSE 0 END) b "
              'FROM payments WHERE date>=? AND date<?',
              a))
          .first;
      return [
        (tr('clients'), [
          (tr('all_clients'), '${all['c'] ?? 0}'),
          (tr('taken_orders'), '${active['c'] ?? 0}'),
          (tr('prepaid_total'), _m(prepaid['t'])),
          (tr('topups'), _m(topups['t'])),
          (tr('bonus_given'), _m(topups['b'])),
        ]),
        (tr('top_clients'), [
          for (final r in top)
            ('${r['n']}${r['f'] == null ? '' : ' #${r['f']}'} (${r['c']})', '${_m(r['t'])}  ·  ${tr('balance')} ${_m(r['b'])}'),
        ]),
      ];

    case 'receivables':
    case 'payables':
      final rows = await d.rawQuery(
          'SELECT name, phone, kind, balance FROM parties WHERE kind IN (${kind == 'receivables' ? "'C'" : "'S'"}) '
          'AND balance>0.004 ORDER BY balance DESC');
      final total = rows.fold(0.0, (s, r) => s + _n(r['balance']));
      return [
        (tr(kind), [
          (tr(kind == 'receivables' ? 'clients' : 'suppliers'), '${rows.length}'),
          (tr('total'), app.money(total)),
        ]),
        (tr('balance'), [
          for (final r in rows)
            ([
              r['name'],
              if ((r['phone'] as String? ?? '').isNotEmpty) r['phone'],
            ].join(' · '), _m(r['balance'])),
        ]),
      ];

    case 'inventory_report':
      final byCat = await d.rawQuery(
          "SELECT COALESCE(NULLIF(category,''),'-') c, COUNT(*) n, SUM(stock*cost) k, SUM(stock*price) v "
          'FROM products WHERE active=1 AND track_stock=1 AND stock>0 GROUP BY c ORDER BY k DESC');
      final low = await Db.products(lowOnly: true);
      final out = await d.rawQuery(
          'SELECT COUNT(*) c FROM products WHERE active=1 AND track_stock=1 AND stock<=0');
      final cost = byCat.fold(0.0, (s, r) => s + _n(r['k']));
      final value = byCat.fold(0.0, (s, r) => s + _n(r['v']));
      return [
        (tr('inventory'), [
          (tr('stock_cost'), app.money(cost)),
          (tr('stock_value'), app.money(value)),
          (tr('expected_profit'), app.money(value - cost)),
          (tr('out_of_stock'), '${out.first['c'] ?? 0}'),
        ]),
        (tr('stock_by_cat'), [
          for (final r in byCat) ('${r['c']} (${r['n']})', '${_m(r['k'])}  /  ${_m(r['v'])}'),
        ]),
        (tr('low_stock'), [
          for (final p in low) (p.name, '${app.number(p.stock)}${p.unit == null || p.unit!.isEmpty ? '' : ' ${p.unit}'}'),
        ]),
      ];
  }
  return const [];
}
