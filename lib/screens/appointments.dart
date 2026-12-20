import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../booking.dart';
import '../db.dart';
import '../models.dart';
import '../send.dart';
import '../widgets.dart';
import '../restaurant.dart';
import 'clients.dart';
import 'orders.dart';
import 'sell.dart';
import 'staff.dart';

DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

/// Sends the booking confirmation by WhatsApp or email.
Future<void> sendConfirmation(BuildContext context, Appointment a) async {
  final phone = a.phone ?? '';
  final email = a.email ?? '';
  await showModalBottomSheet(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(title: Text(tr('send_confirmation'), style: const TextStyle(fontWeight: FontWeight.bold))),
        ListTile(
          leading: const Icon(Icons.chat_rounded, color: Color(0xFF25D366)),
          title: Text(tr('whatsapp_chat')),
          subtitle: Text(phone.isEmpty ? tr('no_phone') : phone),
          enabled: phone.isNotEmpty,
          onTap: () {
            Navigator.pop(ctx);
            whatsapp(phone, bookingMessage(a));
          },
        ),
        ListTile(
          leading: const Icon(Icons.alternate_email_rounded),
          title: Text(tr('email_smtp')),
          subtitle: Text(!smtpConfigured ? tr('smtp_not_set') : (email.isEmpty ? tr('no_email') : email)),
          enabled: smtpConfigured,
          onTap: () async {
            Navigator.pop(ctx);
            final to = await askEmail(context, email);
            if (to == null || !context.mounted) return;
            toast(context, tr('sending'));
            try {
              await smtpSend(to: to, subject: bookingSubject(a), body: bookingMessage(a));
              if (context.mounted) toast(context, tr('sent'));
            } catch (e) {
              if (context.mounted) toast(context, '${tr('send_failed')}: $e');
            }
          },
        ),
        ListTile(
          leading: const Icon(Icons.schedule_rounded),
          title: Text(tr('later')),
          onTap: () => Navigator.pop(ctx),
        ),
      ]),
    ),
  );
}

/// Opens WhatsApp with the reminder and marks the booking as reminded.
Future<void> sendReminder(BuildContext context, Appointment a) async {
  if ((a.phone ?? '').isEmpty) {
    toast(context, tr('no_phone'));
    return;
  }
  await whatsapp(a.phone!, bookingMessage(a, reminder: true));
  a.reminded = true;
  await Db.setAppointment(a.id!, {'reminded': 1});
}

class AppointmentsScreen extends StatefulWidget {
  const AppointmentsScreen({super.key});

  @override
  State<AppointmentsScreen> createState() => _AppointmentsScreenState();
}

class _AppointmentsScreenState extends State<AppointmentsScreen> {
  DateTime _day = _dayOf(DateTime.now());
  List<Appointment>? _items;
  int _toRemind = 0;
  List<Staff> _engs = [];
  int? _staff;

  @override
  void initState() {
    super.initState();
    Db.appointmentsChanged.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    Db.appointmentsChanged.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final items = await Db.appointments(_day, _day.add(const Duration(days: 1)), staffId: _staff);
    final engs = app.multiStaff ? await Db.staff() : <Staff>[];
    // Tomorrow's bookings not reminded yet, shown when looking at today.
    final tomorrow = _dayOf(DateTime.now()).add(const Duration(days: 1));
    final next = await Db.appointments(tomorrow, tomorrow.add(const Duration(days: 1)));
    if (!mounted) return;
    setState(() {
      _items = items;
      _engs = engs;
      _toRemind = next.where((a) => a.open && !a.reminded && (a.phone ?? '').isNotEmpty).length;
    });
  }

  void _go(DateTime d) {
    setState(() {
      _day = _dayOf(d);
      _items = null;
    });
    _load();
  }

  Future<void> _edit([Appointment? a]) async {
    final saved = await Navigator.push<Appointment>(
      context,
      MaterialPageRoute(builder: (_) => AppointmentForm(appointment: a, day: _day, staffId: _staff)),
    );
    if (!mounted) return;
    if (saved == null) {
      _load(); // drop unsaved edits shown in the list
      return;
    }
    if (_dayOf(saved.start) != _day) {
      _go(saved.start);
    } else {
      _load();
    }
    if (a == null && mounted) await sendConfirmation(context, saved);
  }

  Future<void> _status(Appointment a, String status) async {
    await Db.setAppointment(a.id!, {'status': status});
    _load();
  }

  Future<void> _actions(Appointment a) async {
    final phone = a.phone ?? '';
    final open = a.open;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        void run(Future<void> Function() f) {
          Navigator.pop(ctx);
          f();
        }

        return SafeArea(
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                title: Text(a.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text('${app.date(a.start)}  ${timeText(a.start)} - ${timeText(a.end)}'
                    '\n${tr('kind_${a.kind}')}  ·  ${a.guests} ${tr('guests')}${a.tableName == null ? '' : '  ·  ${a.tableName}'}'
                    '${a.orderId == null ? '' : '  ·  #${ticketOf(a.orderId)}'}'
                    '${(a.address ?? '').isEmpty ? '' : '\n${a.address}'}'
                    '${a.staffName == null ? '' : '\n${tr('host')}: ${a.staffName}'}'),
                trailing: _StatusChip(a.status),
              ),
              const Divider(height: 1),
              if (a.orderId == null && open)
                ListTile(
                  leading: const Icon(Icons.event_seat_rounded),
                  title: Text(tr(a.kind == 'reservation' ? 'seat_guests' : 'start_order_from_booking')),
                  onTap: () => run(() async {
                    final t = a.tableId == null ? null : await Db.table(a.tableId!);
                    if (!mounted) return;
                    await Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => SellScreen(
                                table: t,
                                guests: a.guests,
                                reservation: a,
                                type: a.kind == 'catering' ? 'delivery' : 'dine_in')));
                    _load();
                  }),
                ),
              if (a.orderId != null)
                ListTile(
                  leading: const Icon(Icons.receipt_long_rounded),
                  title: Text('${tr('order')} #${ticketOf(a.orderId)}'),
                  onTap: () => run(() async {
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => OrderScreen(id: a.orderId!)));
                    _load();
                  }),
                ),
              if ((a.address ?? '').isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.map_rounded),
                  title: Text(tr('open_map')),
                  subtitle: Text(a.address!),
                  onTap: () => run(() => openMap(a.address!)),
                ),
              if (a.partyId != null)
                ListTile(
                  leading: const Icon(Icons.folder_shared_rounded),
                  title: Text(tr('client_file')),
                  onTap: () => run(() async {
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => ClientScreen(id: a.partyId!)));
                    _load();
                  }),
                ),
              ListTile(
                leading: const Icon(Icons.chat_rounded, color: Color(0xFF25D366)),
                title: Text(tr('send_reminder')),
                subtitle: a.reminded ? Text(tr('reminded')) : null,
                enabled: open && phone.isNotEmpty,
                onTap: () => run(() async {
                  await sendReminder(context, a);
                  _load();
                }),
              ),
              ListTile(
                leading: const Icon(Icons.mark_email_read_rounded),
                title: Text(tr('send_confirmation')),
                enabled: open,
                onTap: () => run(() => sendConfirmation(context, a)),
              ),
              if (phone.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.call_rounded),
                  title: Text(tr('call')),
                  subtitle: Text(phone),
                  onTap: () => run(() => launchUrl(Uri(scheme: 'tel', path: phone))),
                ),
              ListTile(
                leading: const Icon(Icons.edit_rounded),
                title: Text(tr('edit')),
                onTap: () => run(() => _edit(a)),
              ),
              for (final st in Appointment.statuses)
                if (st != a.status)
                  ListTile(
                    leading: Icon(_StatusChip.icons[st]),
                    title: Text(tr('st_$st')),
                    onTap: () => run(() => _status(a, st)),
                  ),
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded),
                title: Text(tr('delete')),
                onTap: () => run(() async {
                  if (!await confirm(context, '${tr('delete')}?')) return;
                  await Db.deleteAppointment(a.id!);
                  _load();
                }),
              ),
            ]),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final cs = Theme.of(context).colorScheme;
    final today = _dayOf(DateTime.now());
    final loc = MaterialLocalizations.of(context);
    return Scaffold(
      appBar: BlueBar(
        title: Text(tr('schedule')),
        actions: [
          IconButton(
            tooltip: tr('staff'),
            icon: const Icon(Icons.badge_rounded),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StaffScreen())),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(),
        icon: const Icon(Icons.event_seat_rounded),
        label: Text(tr('new_appointment')),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: Row(children: [
            IconButton(
              icon: Icon(app.rtl ? Icons.chevron_right_rounded : Icons.chevron_left_rounded),
              onPressed: () => _go(_day.subtract(const Duration(days: 1))),
            ),
            Expanded(
              child: TextButton(
                onPressed: () async {
                  final d = await showDatePicker(
                    context: context,
                    initialDate: _day,
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now().add(const Duration(days: 730)),
                  );
                  if (d != null) _go(d);
                },
                child: Text(loc.formatFullDate(_day),
                    textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
            ),
            IconButton(
              icon: Icon(app.rtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded),
              onPressed: () => _go(_day.add(const Duration(days: 1))),
            ),
            if (_day != today) TextButton(onPressed: () => _go(today), child: Text(tr('today'))),
          ]),
        ),
        if (app.multiStaff && _engs.length > 1)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(children: [
              for (final d in [null, ..._engs])
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ChoiceChip(
                    label: Text(d?.name ?? tr('all_staff')),
                    selected: _staff == d?.id,
                    onSelected: (_) {
                      setState(() => _staff = d?.id);
                      _load();
                    },
                  ),
                ),
            ]),
          ),
        if (_toRemind > 0 && _day == today)
          Card(
            color: cs.tertiaryContainer,
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: ListTile(
              leading: const Icon(Icons.notifications_active_rounded),
              title: Text(tr('remind_due').replaceAll('{n}', '$_toRemind')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _go(today.add(const Duration(days: 1))),
            ),
          ),
        Expanded(
          child: items == null
              ? const Center(child: CircularProgressIndicator())
              : items.isEmpty
                  ? Empty(icon: Icons.event_busy_rounded, message: tr('no_appointments'))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.only(bottom: 96),
                        itemCount: items.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, i) {
                          final a = items[i];
                          final off = a.status == 'cancelled' || a.status == 'no_show';
                          return ListTile(
                            onTap: () => _actions(a),
                            leading: SizedBox(
                              width: 56,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Column(mainAxisSize: MainAxisSize.min, children: [
                                Text(timeText(a.start),
                                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: cs.primary)),
                                Icon(a.kind == 'reservation' ? Icons.event_seat_rounded : Icons.celebration_rounded,
                                    size: 16, color: cs.outline),
                                ]),
                              ),
                            ),
                            title: Text(a.name,
                                style: TextStyle(decoration: off ? TextDecoration.lineThrough : null)),
                            subtitle: Text([
                              '${a.guests} ${tr('guests')}',
                              if (a.tableName != null) a.tableName!,
                              if (a.kind != 'reservation') tr('kind_${a.kind}'),
                              if (a.orderId != null) '#${ticketOf(a.orderId)}',
                              if ((a.address ?? '').isNotEmpty) a.address!,
                              if (app.multiStaff && a.staffName != null) a.staffName!,
                              if (a.status != 'booked') tr('st_${a.status}'),
                            ].join('  ·  ')),
                            trailing: a.open && (a.phone ?? '').isNotEmpty
                                ? IconButton(
                                    tooltip: tr('send_reminder'),
                                    icon: Icon(a.reminded ? Icons.mark_chat_read_rounded : Icons.chat_rounded,
                                        color: const Color(0xFF25D366)),
                                    onPressed: () async {
                                      await sendReminder(context, a);
                                      _load();
                                    },
                                  )
                                : _StatusChip(a.status),
                          );
                        },
                      ),
                    ),
        ),
      ]),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip(this.status);
  final String status;

  static const icons = {
    'booked': Icons.event_rounded,
    'confirmed': Icons.event_available_rounded,
    'done': Icons.check_circle_rounded,
    'cancelled': Icons.cancel_rounded,
    'no_show': Icons.person_off_rounded,
  };
  static const colors = {
    'booked': Color(0xFF1565C0),
    'confirmed': Color(0xFF00897B),
    'done': Color(0xFF2E7D32),
    'cancelled': Color(0xFF757575),
    'no_show': Color(0xFFEF6C00),
  };

  @override
  Widget build(BuildContext context) =>
      Tooltip(message: tr('st_$status'), child: Icon(icons[status], color: colors[status]));
}

/// Opens [address] in the phone's maps app.
Future<void> openMap(String address) => launchUrl(
      Uri.parse('https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(address)}'),
      mode: LaunchMode.externalApplication,
    );

/// New or edited table reservation or catering order. Returns it once saved.
class AppointmentForm extends StatefulWidget {
  const AppointmentForm(
      {super.key, this.appointment, required this.day, this.client, this.staffId, this.kind, this.orderId, this.address});
  final Appointment? appointment;
  final DateTime day;

  /// For a new booking: the customer, host, kind, order and address to start with.
  final Party? client;
  final int? staffId;
  final String? kind;
  final int? orderId;
  final String? address;

  @override
  State<AppointmentForm> createState() => _AppointmentFormState();
}

class _AppointmentFormState extends State<AppointmentForm> {
  late final Appointment a;
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  final _note = TextEditingController();
  List<Staff> _staff = [];
  List<DiningTable> _tables = [];
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    // A new booking starts at the next half hour of the chosen day (8 PM on another day).
    final base = widget.day == _dayOf(now)
        ? DateTime(now.year, now.month, now.day, now.hour, now.minute < 30 ? 30 : 60)
        : DateTime(widget.day.year, widget.day.month, widget.day.day, 20);
    a = widget.appointment ??
        Appointment(
          start: base,
          minutes: app.defaultDuration,
          name: widget.client?.name ?? '',
          partyId: widget.client?.id,
          phone: widget.client?.phone,
          email: widget.client?.email,
          address: (widget.address ?? '').isNotEmpty ? widget.address : widget.client?.address,
          staffId: widget.staffId,
          orderId: widget.orderId,
          kind: widget.kind ?? 'reservation',
        );
    _name.text = a.name;
    _phone.text = a.phone ?? '';
    _address.text = a.address ?? '';
    _note.text = a.note ?? '';
    _loadLists();
  }

  Future<void> _loadLists() async {
    final staff = await Db.staff();
    final tables = await Db.tables();
    if (!mounted) return;
    setState(() {
      _staff = staff;
      _tables = tables;
      // A booking's host may have left: keep them in the list.
      if (a.staffId != null && !staff.any((s) => s.id == a.staffId)) {
        _staff.add(Staff(id: a.staffId, name: a.staffName ?? '#${a.staffId}'));
      }
    });
  }

  Future<void> _pickClient() async {
    final p = await pickClient(context);
    if (p == null) return;
    setState(() {
      a.partyId = p.id;
      if (p.id != null) {
        _name.text = p.name;
        _phone.text = p.phone ?? '';
        a.email = p.email;
        if ((p.address ?? '').isNotEmpty) _address.text = p.address!;
      }
    });
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: a.start,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 730)),
    );
    if (d != null) setState(() => a.start = DateTime(d.year, d.month, d.day, a.start.hour, a.start.minute));
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(a.start));
    if (t != null) setState(() => a.start = DateTime(a.start.year, a.start.month, a.start.day, t.hour, t.minute));
  }

  String? _opt(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      toast(context, tr('who_required'));
      return;
    }
    a
      ..name = _name.text.trim()
      ..phone = _opt(_phone)
      ..address = _opt(_address)
      ..note = _opt(_note)
      ..staffName = _staff.where((s) => s.id == a.staffId).firstOrNull?.name;
    final clash = await Db.clash(a);
    if (!mounted) return;
    if (clash != null &&
        !await confirm(context, tr('table_booked').replaceAll('{name}', clash.name).replaceAll('{time}', timeText(clash.start)))) {
      return;
    }
    final d = _staff.where((s) => s.id == a.staffId).firstOrNull;
    if (d != null && !withinHours(d, a.start, a.minutes)) {
      final hours = '${d.from} - ${d.to}';
      if (!mounted ||
          !await confirm(context, tr('outside_hours').replaceAll('{staff}', d.name).replaceAll('{hours}', hours))) {
        return;
      }
    }
    if (!mounted) return;
    setState(() => _saving = true);
    await Db.saveAppointment(a);
    if (mounted) Navigator.pop(context, a);
  }

  @override
  Widget build(BuildContext context) {
    final loc = MaterialLocalizations.of(context);
    final durations = {30, 60, 90, 120, 150, 180, 240, a.minutes}.toList()..sort();
    return Scaffold(
      appBar: BlueBar(title: Text(widget.appointment == null ? tr('new_appointment') : tr('appointment'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        SegmentedButton<String>(
          segments: [
            ButtonSegment(value: 'reservation', icon: const Icon(Icons.event_seat_rounded), label: Text(tr('kind_reservation'))),
            ButtonSegment(value: 'catering', icon: const Icon(Icons.celebration_rounded), label: Text(tr('kind_catering'))),
          ],
          selected: {a.kind},
          onSelectionChanged: (v) => setState(() => a.kind = v.first),
        ),
        if (a.orderId != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.receipt_long_rounded),
            title: Text('${tr('order')} #${ticketOf(a.orderId)}'),
          ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _pickClient,
          icon: const Icon(Icons.person_search_rounded),
          label: Text(tr('choose_client')),
        ),
        const SizedBox(height: 12),
        TextField(controller: _name, decoration: InputDecoration(labelText: tr('with_whom'))),
        const SizedBox(height: 12),
        TextField(
          controller: _phone,
          keyboardType: TextInputType.phone,
          decoration: InputDecoration(labelText: tr('phone'), prefixIcon: const Icon(Icons.phone_rounded)),
        ),
        const SizedBox(height: 12),
        Row(children: [
          const Icon(Icons.groups_rounded),
          const SizedBox(width: 12),
          Expanded(child: Text(tr('guests'))),
          IconButton(
            icon: const Icon(Icons.remove_circle_outline_rounded),
            onPressed: a.guests > 1 ? () => setState(() => a.guests--) : null,
          ),
          Text('${a.guests}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          IconButton(icon: const Icon(Icons.add_circle_outline_rounded), onPressed: () => setState(() => a.guests++)),
        ]),
        const SizedBox(height: 12),
        if (a.kind == 'reservation')
          DropdownButtonFormField<int?>(
            key: ValueKey('t${_tables.length}-${a.tableId}'),
            isExpanded: true,
            initialValue: _tables.any((t) => t.id == a.tableId) ? a.tableId : null,
            decoration: InputDecoration(labelText: tr('table'), prefixIcon: const Icon(Icons.table_restaurant_rounded)),
            items: [
              DropdownMenuItem<int?>(value: null, child: Text(tr('any_table'))),
              for (final t in _tables)
                DropdownMenuItem<int?>(
                    value: t.id, child: Text('${t.name}  ·  ${t.seats} ${tr('seats')}${(t.area ?? '').isEmpty ? '' : '  ·  ${t.area}'}')),
            ],
            onChanged: (v) => setState(() => a.tableId = v),
          )
        else
          TextField(
            controller: _address,
            maxLines: 2,
            decoration: InputDecoration(labelText: tr('address'), prefixIcon: const Icon(Icons.place_rounded)),
          ),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.event_rounded),
              label: Text(loc.formatMediumDate(a.start)),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _pickTime,
              icon: const Icon(Icons.schedule_rounded),
              label: Text(timeText(a.start)),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        DropdownButtonFormField<int>(
          initialValue: a.minutes,
          isExpanded: true,
          decoration: InputDecoration(labelText: tr('duration'), prefixIcon: const Icon(Icons.timelapse_rounded)),
          items: [for (final m in durations) DropdownMenuItem(value: m, child: Text(durationText(m)))],
          onChanged: (v) => setState(() => a.minutes = v ?? a.minutes),
        ),
        const SizedBox(height: 12),
        if (app.multiStaff || _staff.length > 1)
          DropdownButtonFormField<int?>(
            key: ValueKey('${_staff.length}-${a.staffId}'),
            isExpanded: true,
            initialValue: _staff.any((s) => s.id == a.staffId) ? a.staffId : null,
            decoration: InputDecoration(labelText: tr('host'), prefixIcon: const Icon(Icons.badge_rounded)),
            items: [
              DropdownMenuItem<int?>(value: null, child: Text(tr('no_staff'))),
              for (final s in _staff) DropdownMenuItem<int?>(value: s.id, child: Text('${s.name}  (${s.from}-${s.to})')),
            ],
            onChanged: (v) => setState(() => a.staffId = v),
          ),
        const SizedBox(height: 12),
        TextField(controller: _note, maxLines: 2, decoration: InputDecoration(labelText: tr('note'))),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: _saving ? null : _save,
          style: FilledButton.styleFrom(padding: const EdgeInsets.all(16)),
          icon: const Icon(Icons.event_available_rounded),
          label: Text(tr('save')),
        ),
      ]),
    );
  }
}

/// "45 min", "2 h" or "1 h 30 min".
String durationText(int minutes) {
  if (minutes < 60) return '$minutes ${tr('minutes')}';
  final h = minutes ~/ 60, m = minutes % 60;
  return m == 0 ? '$h ${tr('hours')}' : '$h ${tr('hours')} $m ${tr('minutes')}';
}
