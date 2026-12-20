import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../db.dart';
import '../models.dart';
import '../receipt.dart';
import '../widgets.dart';

/// A list to choose a staff member. The first entry (id == null) means "no
/// staff". Returns null when dismissed.
/// [drivers]: the drivers only (everyone when there are none).
Future<Staff?> pickStaff(BuildContext context, {bool drivers = false}) async {
  final list = drivers ? await Db.drivers() : await Db.staff();
  if (!context.mounted) return null;
  return showModalBottomSheet<Staff>(
    context: context,
    builder: (ctx) => SafeArea(
      child: ListView(shrinkWrap: true, children: [
        ListTile(
          leading: const Icon(Icons.person_off_rounded),
          title: Text(tr('no_staff')),
          onTap: () => Navigator.pop(ctx, Staff(name: '')),
        ),
        for (final s in list)
          ListTile(
            leading: const Icon(Icons.badge_rounded),
            title: Text(s.name),
            subtitle: s.commission > 0 ? Text('${tr('commission')} ${app.number(s.commission)}%') : null,
            onTap: () => Navigator.pop(ctx, s),
          ),
        if (list.isEmpty)
          ListTile(
            leading: const Icon(Icons.person_add_alt_1_rounded),
            title: Text(tr('add_staff')),
            subtitle: Text(tr('no_staff_yet')),
            onTap: () async {
              final s = await editStaff(ctx, Staff(name: ''));
              if (s != null && ctx.mounted) Navigator.pop(ctx, s);
            },
          ),
      ]),
    ),
  );
}

/// Add or edit a staff member; returns it once saved.
Future<Staff?> editStaff(BuildContext context, Staff st) =>
    Navigator.push<Staff>(context, MaterialPageRoute(builder: (_) => StaffForm(staff: st)));

class StaffForm extends StatefulWidget {
  const StaffForm({super.key, required this.staff});
  final Staff staff;

  @override
  State<StaffForm> createState() => _StaffFormState();
}

class _StaffFormState extends State<StaffForm> {
  late final st = widget.staff;
  late final _name = TextEditingController(text: st.name);
  late final _phone = TextEditingController(text: st.phone ?? '');
  late final _salary = TextEditingController(text: numText(st.salary));
  late final _pct = TextEditingController(text: numText(st.commission));
  late String _role = st.role;
  late final Set<int> _days = {...st.days};
  late String _from = st.from;
  late String _to = st.to;

  Future<void> _time(bool start) async {
    final parts = (start ? _from : _to).split(':');
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.tryParse(parts.first) ?? 9, minute: int.tryParse(parts.last) ?? 0),
    );
    if (t == null) return;
    final v = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    setState(() => start ? _from = v : _to = v);
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      toast(context, tr('required'));
      return;
    }
    st
      ..name = _name.text.trim()
      ..phone = _phone.text.trim().isEmpty ? null : _phone.text.trim()
      ..role = _role
      ..salary = (parseNum(_salary.text) ?? 0).clamp(0, double.infinity).toDouble()
      ..commission = (parseNum(_pct.text) ?? 0).clamp(0, 100).toDouble()
      ..days = (_days.toList()..sort())
      ..from = _from
      ..to = _to;
    await Db.saveStaff(st);
    if (mounted) Navigator.pop(context, st);
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 12);
    // Drivers and managers have working hours shown on the schedule.
    final booked = _role == 'driver' || _role == 'manager';
    return Scaffold(
      appBar: BlueBar(
        title: Text(st.id == null ? tr('add_staff') : st.name),
        actions: [IconButton(onPressed: _save, icon: const Icon(Icons.check_rounded))],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(
          controller: _name,
          autofocus: st.id == null,
          decoration: InputDecoration(labelText: tr('name'), prefixIcon: const Icon(Icons.person_rounded)),
        ),
        gap,
        DropdownButtonFormField<String>(
          initialValue: _role,
          decoration: InputDecoration(labelText: tr('role'), prefixIcon: const Icon(Icons.work_rounded)),
          items: [for (final r in Staff.roles) DropdownMenuItem(value: r, child: Text(tr('role_$r')))],
          onChanged: (v) => setState(() => _role = v ?? _role),
        ),
        gap,
        TextField(
          controller: _phone,
          keyboardType: TextInputType.phone,
          decoration: InputDecoration(labelText: tr('phone'), prefixIcon: const Icon(Icons.phone_rounded)),
        ),
        gap,
        Row(children: [
          Expanded(child: NumField(controller: _salary, label: '${tr('salary')} (${app.currency})')),
          const SizedBox(width: 8),
          Expanded(child: NumField(controller: _pct, label: tr('commission_pct'))),
        ]),
        if (booked) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
            child: Text(tr('working_hours'),
                style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.bold)),
          ),
          Wrap(spacing: 6, runSpacing: 6, children: [
            // Saturday first in Arabic, Monday first otherwise.
            for (final d in app.rtl ? [6, 7, 1, 2, 3, 4, 5] : [1, 2, 3, 4, 5, 6, 7])
              FilterChip(
                label: Text(_dayName(d)),
                selected: _days.contains(d),
                onSelected: (on) => setState(() => on ? _days.add(d) : _days.remove(d)),
              ),
          ]),
          gap,
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _time(true),
                icon: const Icon(Icons.login_rounded),
                label: Text('${tr('from')} $_from'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _time(false),
                icon: const Icon(Icons.logout_rounded),
                label: Text('${tr('to')} $_to'),
              ),
            ),
          ]),
        ],
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: _save,
          style: FilledButton.styleFrom(padding: const EdgeInsets.all(16)),
          icon: const Icon(Icons.check_rounded),
          label: Text(tr('save')),
        ),
      ]),
    );
  }
}

/// The weekday's short name in the app's language (DateTime.monday = 1).
String _dayName(int weekday) =>
    DateFormat.E(app.lang).format(DateTime(2024, 1, weekday)); // 1 Jan 2024 was a Monday.

class StaffScreen extends StatefulWidget {
  const StaffScreen({super.key});

  @override
  State<StaffScreen> createState() => _StaffScreenState();
}

class _StaffScreenState extends State<StaffScreen> {
  List<Staff>? _items;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await Db.staff();
    if (mounted) setState(() => _items = items);
  }

  Future<void> _edit(Staff st) async {
    if (await editStaff(context, st) != null) _load();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: BlueBar(
        title: Text(tr('staff')),
        actions: [
          IconButton(
            tooltip: tr('commissions'),
            icon: const Icon(Icons.payments_rounded),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CommissionsScreen())),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(Staff(name: '')),
        icon: const Icon(Icons.person_add_alt_1_rounded),
        label: Text(tr('add_staff')),
      ),
      body: items == null
          ? const Center(child: CircularProgressIndicator())
          : items.isEmpty
              ? Empty(icon: Icons.badge_rounded, message: tr('no_staff_yet'))
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 96),
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final s = items[i];
                    return ListTile(
                      leading: CircleAvatar(
                          child: Icon(s.isDriver ? Icons.delivery_dining_rounded : Icons.badge_rounded, size: 20)),
                      title: Text(s.name),
                      subtitle: Text([
                        tr('role_${s.role}'),
                        if (s.isDriver) '${s.from}-${s.to}',
                        if ((s.phone ?? '').isNotEmpty) s.phone!,
                        if (s.commission > 0) '${tr('commission')} ${app.number(s.commission)}%',
                      ].join('  ·  ')),
                      onTap: () => _edit(s),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline_rounded),
                        onPressed: () async {
                          if (s.id == app.mainStaffId && !app.multiStaff) {
                            toast(context, tr('main_staff_keep'));
                            return;
                          }
                          if (!await confirm(context, '${tr('delete')} ${s.name}?')) return;
                          await Db.deleteStaff(s.id!);
                          _load();
                        },
                      ),
                    );
                  },
                ),
    );
  }
}

/// Net sales and commission per staff member for a week, a month or any range.
class CommissionsScreen extends StatefulWidget {
  const CommissionsScreen({super.key});

  @override
  State<CommissionsScreen> createState() => _CommissionsScreenState();
}

class _CommissionsScreenState extends State<CommissionsScreen> {
  Period _period = Period.month();
  List<StaffCommission>? _rows;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rows = await Db.commissions(_period.from, _period.to);
    if (mounted) setState(() => _rows = rows);
  }

  String get _range => '${app.date(_period.from)} - ${app.date(_period.to.subtract(const Duration(days: 1)))}';

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final cs = Theme.of(context).colorScheme;
    final totalNet = rows?.fold(0.0, (a, r) => a + r.net) ?? 0;
    final totalCom = rows?.fold(0.0, (a, r) => a + r.commission) ?? 0;
    return Scaffold(
      appBar: BlueBar(
        title: Text(tr('commissions')),
        actions: [
          if (rows != null && rows.isNotEmpty)
            IconButton(
              tooltip: 'PDF',
              icon: const Icon(Icons.picture_as_pdf_rounded),
              onPressed: () => sharePdfReport('${tr('commissions')} $_range', [
                for (final r in rows)
                  (r.name, [
                    (tr('services_count'), app.number(r.services)),
                    (tr('net_sales'), app.money(r.net)),
                    (tr('commission'), app.money(r.commission)),
                  ]),
                (tr('total'), [(tr('net_sales'), app.money(totalNet)), (tr('commission'), app.money(totalCom))]),
              ]),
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
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(tr('commissions_hint'), style: TextStyle(color: cs.outline, fontSize: 12)),
        ),
        Expanded(
          child: rows == null
              ? const Center(child: CircularProgressIndicator())
              : rows.isEmpty
                  ? Empty(icon: Icons.payments_rounded, message: tr('no_commissions'))
                  : ListView(padding: const EdgeInsets.all(12), children: [
                      for (final r in rows)
                        Card(
                          child: ListTile(
                            leading: CircleAvatar(child: Text(r.name.characters.first.toUpperCase())),
                            title: Text(r.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                            subtitle: Text('${tr('services_count')}: ${app.number(r.services)}  ·  '
                                '${tr('net_sales')}: ${app.money(r.net)}'),
                            trailing: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(tr('commission'), style: TextStyle(fontSize: 11, color: cs.outline)),
                                Text(app.money(r.commission),
                                    style: TextStyle(fontWeight: FontWeight.bold, color: cs.primary, fontSize: 16)),
                              ],
                            ),
                          ),
                        ),
                      Card(
                        color: cs.primaryContainer,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(children: [
                            KV(tr('net_sales'), app.money(totalNet)),
                            KV(tr('commission'), app.money(totalCom), bold: true),
                          ]),
                        ),
                      ),
                    ]),
        ),
      ]),
    );
  }
}
