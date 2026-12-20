import 'package:flutter/material.dart';

import '../app_state.dart';
import '../billing_link.dart';
import '../db.dart';
import '../models.dart';
import '../receipt.dart';
import '../reports_data.dart';
import '../widgets.dart';
import 'staff.dart';

/// The Reports page: one icon per report.
class ReportsScreen extends StatelessWidget {
  const ReportsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final tiles = <(IconData, Color, String, Widget)>[
      (Icons.receipt_long_rounded, const Color(0xFF1B7F4B), 'orders_report', const ReportView('orders_report')),
      (Icons.restaurant_menu_rounded, const Color(0xFFF4A300), 'menu_report', const ReportView('menu_report')),
      (Icons.table_restaurant_rounded, const Color(0xFF00897B), 'tables_report', const ReportView('tables_report')),
      (Icons.delivery_dining_rounded, const Color(0xFFEF6C00), 'deliveries_report', const ReportView('deliveries_report')),
      (Icons.badge_rounded, const Color(0xFF546E7A), 'staff_report', const ReportView('staff_report')),
      (Icons.groups_rounded, const Color(0xFF5E35B1), 'clients_report', const ReportView('clients_report')),
      (Icons.insights_rounded, const Color(0xFF1B5E20), 'financial_summary', const SummaryReportScreen()),
      (Icons.trending_up_rounded, const Color(0xFF1565C0), 'sales_report', const ReportView('sales_report')),
      (Icons.savings_rounded, const Color(0xFF00897B), 'product_profit', const ReportView('product_profit')),
      (Icons.percent_rounded, const Color(0xFF6A1B9A), 'tax_report', const ReportView('tax_report')),
      (Icons.account_balance_wallet_rounded, const Color(0xFFD81B60), 'expense_report', const ReportView('expense_report')),
      (Icons.shopping_cart_checkout_rounded, const Color(0xFF7CB342), 'purchase_report', const ReportView('purchase_report')),
      (Icons.account_balance_rounded, const Color(0xFF0277BD), 'receivables', const ReportView('receivables')),
      (Icons.local_shipping_rounded, const Color(0xFF6D4C41), 'payables', const ReportView('payables')),
      (Icons.inventory_2_rounded, const Color(0xFF546E7A), 'inventory_report', const ReportView('inventory_report')),
      (Icons.payments_rounded, const Color(0xFF455A64), 'commissions', const CommissionsScreen()),
    ];
    return Scaffold(
      appBar: BlueBar(title: Text(tr('reports'))),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        GridView.count(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisCount: MediaQuery.sizeOf(context).width > 600 ? 5 : 3,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          children: [
            for (final t in tiles)
              Card(
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => t.$4)),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: SizedBox(
                          width: 110,
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            IconBadge(t.$1, t.$2, size: 48),
                            const SizedBox(height: 8),
                            Text(tr(t.$3),
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w600)),
                          ])),
                    ),
                  ),
                ),
              ),
          ],
        ),
        // A plain footnote, opened only when tapped.
        InkWell(
          onTap: openBilling,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
            child: Text(tr('more_reports'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor, decoration: TextDecoration.underline)),
          ),
        ),
      ]),
    );
  }
}

/// One report from [reportSections], with a period bar unless it is a snapshot.
class ReportView extends StatefulWidget {
  const ReportView(this.kind, {super.key});
  final String kind;

  @override
  State<ReportView> createState() => _ReportViewState();
}

class _ReportViewState extends State<ReportView> {
  Period _period = Period.month();
  List<Section>? _sections;

  bool get _snapshot => snapshotReports.contains(widget.kind);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = await reportSections(widget.kind, _period.from, _period.to);
    if (mounted) setState(() => _sections = s);
  }

  String get _title => reportTitle(widget.kind, _period.from, _period.to);

  @override
  Widget build(BuildContext context) {
    final sections = _sections;
    return Scaffold(
      appBar: BlueBar(
        title: Text(tr(widget.kind)),
        actions: [
          if (sections != null)
            IconButton(
              tooltip: 'PDF',
              icon: const Icon(Icons.picture_as_pdf_rounded),
              onPressed: () => sharePdfReport(_title, sections),
            ),
        ],
      ),
      body: Column(children: [
        if (!_snapshot)
          PeriodBar(
            value: _period,
            onChanged: (p) {
              setState(() => _period = p);
              _load();
            },
          ),
        Expanded(
          child: sections == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.all(12), children: [
                    for (final s in sections)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            Text(s.$1, style: Theme.of(context).textTheme.titleMedium),
                            const Divider(),
                            if (s.$2.isEmpty) Text(tr('nothing'), style: TextStyle(color: Theme.of(context).hintColor)),
                            for (final row in s.$2) KV(row.$1, row.$2),
                          ]),
                        ),
                      ),
                  ]),
                ),
        ),
      ]),
    );
  }
}

/// The financial summary: sales, profit, purchases and balances.
class SummaryReportScreen extends StatefulWidget {
  const SummaryReportScreen({super.key});

  @override
  State<SummaryReportScreen> createState() => _SummaryReportScreenState();
}

class _SummaryReportScreenState extends State<SummaryReportScreen> {
  Period _period = Period.month();
  Report? _r;
  List<(DateTime, double)> _series = [];
  bool _monthly = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await Db.report(_period.from, _period.to);
    final s = await Db.series(_period.from, _period.to);
    if (mounted) {
      setState(() {
        _r = r;
        _series = s.$1;
        _monthly = s.$2;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: BlueBar(
        title: Text(tr('financial_summary')),
        actions: [
          if (r != null)
            IconButton(
              tooltip: 'PDF',
              icon: const Icon(Icons.picture_as_pdf_rounded),
              onPressed: () => sharePdfReport(reportTitle('financial_summary', _period.from, _period.to), summarySections(r)),
            ),
        ],
      ),
      body: Column(children: [
        PeriodBar(
          value: _period,
          onChanged: (p) {
            setState(() => _period = p);
            _load();
          },
        ),
        Expanded(
          child: r == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(padding: const EdgeInsets.all(12), children: [
                  Row(children: [
                    Expanded(child: _Big(tr('sales'), app.money(r.sales), cs.primary)),
                    const SizedBox(width: 8),
                    Expanded(child: _Big(tr('net_profit'), app.money(r.net), r.net >= 0 ? Colors.green.shade700 : cs.error)),
                  ]),
                  if (_series.length > 1)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(children: [
                            Icon(Icons.bar_chart_rounded, color: cs.primary),
                            const SizedBox(width: 6),
                            Text(tr(_monthly ? 'sales_by_month' : 'sales_by_day'), style: Theme.of(context).textTheme.titleSmall),
                          ]),
                          const SizedBox(height: 10),
                          SizedBox(height: 140, child: SalesBars(_series, monthly: _monthly)),
                        ]),
                      ),
                    ),
                  for (final s in summarySections(r))
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Text(s.$1, style: Theme.of(context).textTheme.titleMedium),
                          const Divider(),
                          for (final row in s.$2) KV(row.$1, row.$2),
                        ]),
                      ),
                    ),
                ]),
        ),
      ]),
    );
  }
}

class _Big extends StatelessWidget {
  const _Big(this.label, this.value, this.color);
  final String label, value;
  final Color color;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [
            Text(label),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: color)),
            ),
          ]),
        ),
      );
}
