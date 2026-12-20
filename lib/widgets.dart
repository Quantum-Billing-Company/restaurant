import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_state.dart';

/// The app's basil gradient: deep green to fresh leaf green
/// (top-start to bottom-end). The name is kept from the apps it came from.
const blueGradient = LinearGradient(
  begin: AlignmentDirectional.topStart,
  end: AlignmentDirectional.bottomEnd,
  colors: [Color(0xFF0B4A2C), Color(0xFF1B7F4B), Color(0xFF3FAF6A)],
);

/// Soft bubbles drawn on the gradient headers.
class Bubbles extends CustomPainter {
  const Bubbles();

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = Colors.white.withValues(alpha: 0.10);
    final ring = Paint()
      ..color = Colors.white.withValues(alpha: 0.16)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final w = size.width, h = size.height;
    canvas.drawCircle(Offset(w * 0.86, h * 0.18), h * 0.42, p);
    canvas.drawCircle(Offset(w * 0.70, h * 0.92), h * 0.20, p);
    canvas.drawCircle(Offset(w * 0.08, h * 0.95), h * 0.30, p);
    canvas.drawCircle(Offset(w * 0.55, h * 0.12), h * 0.09, ring);
    canvas.drawCircle(Offset(w * 0.95, h * 0.70), h * 0.12, ring);
    canvas.drawCircle(Offset(w * 0.30, h * 0.30), h * 0.05, ring);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// An [AppBar] painted with [blueGradient].
class BlueBar extends AppBar {
  BlueBar({super.key, super.title, super.actions, super.bottom})
      : super(
          foregroundColor: Colors.white,
          backgroundColor: Colors.transparent,
          // SizedBox.expand: a DecoratedBox without a child would be zero-sized.
          flexibleSpace: const SizedBox.expand(
              child: DecoratedBox(
                  decoration: BoxDecoration(gradient: blueGradient), child: CustomPaint(painter: Bubbles()))),
        );
}

/// A round, softly tinted badge with an icon: used for tiles and stats.
class IconBadge extends StatelessWidget {
  const IconBadge(this.icon, this.color, {super.key, this.size = 48});
  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [color, Color.lerp(color, Colors.white, 0.35)!],
          ),
          shape: BoxShape.circle,
          boxShadow: [BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 8, offset: const Offset(0, 3))],
        ),
        child: Icon(icon, color: Colors.white, size: size * 0.55),
      );
}

double? parseNum(String s) {
  const ar = '٠١٢٣٤٥٦٧٨٩';
  var t = s.trim();
  for (var i = 0; i < 10; i++) {
    t = t.replaceAll(ar[i], '$i');
  }
  t = t.replaceAll('٫', '.').replaceAll(',', '.');
  return double.tryParse(t);
}

String numText(num v) => v == 0 ? '' : app.number(v);

class NumField extends StatelessWidget {
  const NumField({
    super.key,
    required this.controller,
    required this.label,
    this.required = false,
    this.onChanged,
    this.autofocus = false,
  });
  final TextEditingController controller;
  final String label;
  final bool required;
  final bool autofocus;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      autofocus: autofocus,
      decoration: InputDecoration(labelText: label),
      keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9٠-٩.,٫\-]'))],
      onChanged: onChanged,
      validator: (v) {
        if ((v ?? '').trim().isEmpty) return required ? tr('required') : null;
        return parseNum(v!) == null ? tr('invalid') : null;
      },
    );
  }
}

Future<bool> confirm(BuildContext context, String message) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('cancel'))),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('ok'))),
      ],
    ),
  );
  return r ?? false;
}

void toast(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));
}

class Empty extends StatelessWidget {
  const Empty({super.key, this.icon = Icons.inbox_rounded, this.message});
  final IconData icon;

  /// Shown instead of "Nothing here".
  final String? message;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.outline;
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 64, color: c),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text(message ?? tr('nothing'), textAlign: TextAlign.center, style: TextStyle(color: c)),
        ),
      ]),
    );
  }
}

/// A date range: [from] inclusive, [to] exclusive.
class Period {
  final DateTime from, to;
  final String label;
  const Period(this.from, this.to, this.label);

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  static Period today() {
    final f = _day(DateTime.now());
    return Period(f, f.add(const Duration(days: 1)), 'today');
  }

  static Period week() {
    final t = _day(DateTime.now());
    // Week starts on Saturday in Arabic locales, Monday otherwise.
    final startDay = app.rtl ? DateTime.saturday : DateTime.monday;
    final back = (t.weekday - startDay + 7) % 7;
    return Period(t.subtract(Duration(days: back)), t.add(const Duration(days: 1)), 'this_week');
  }

  static Period month() {
    final n = DateTime.now();
    return Period(DateTime(n.year, n.month), DateTime(n.year, n.month + 1), 'this_month');
  }

  static Period year() {
    final n = DateTime.now();
    return Period(DateTime(n.year), DateTime(n.year + 1), 'this_year');
  }
}

/// Chips to choose a period, with a custom date-range picker.
class PeriodBar extends StatelessWidget {
  const PeriodBar({super.key, required this.value, required this.onChanged});
  final Period value;
  final ValueChanged<Period> onChanged;

  @override
  Widget build(BuildContext context) {
    final presets = [Period.today(), Period.week(), Period.month(), Period.year()];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(children: [
        for (final p in presets)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: ChoiceChip(
              label: Text(tr(p.label)),
              selected: value.label == p.label,
              onSelected: (_) => onChanged(p),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: ChoiceChip(
            label: Text(value.label == 'custom'
                ? '${app.date(value.from)} - ${app.date(value.to.subtract(const Duration(days: 1)))}'
                : tr('custom')),
            selected: value.label == 'custom',
            onSelected: (_) async {
              final r = await showDateRangePicker(
                context: context,
                firstDate: DateTime(2020),
                lastDate: DateTime.now().add(const Duration(days: 365)),
                initialDateRange: DateTimeRange(start: value.from, end: value.to.subtract(const Duration(days: 1))),
              );
              if (r != null) onChanged(Period(r.start, r.end.add(const Duration(days: 1)), 'custom'));
            },
          ),
        ),
      ]),
    );
  }
}

class KV extends StatelessWidget {
  const KV(this.k, this.v, {super.key, this.bold = false, this.color});
  final String k, v;
  final bool bold;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final st = TextStyle(fontWeight: bold ? FontWeight.bold : null, color: color, fontSize: bold ? 16 : null);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      // A long value (a client or shop name) wraps instead of overflowing.
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 2, child: Text(k, style: st)),
        const SizedBox(width: 12),
        Flexible(flex: 3, child: Text(v, style: st, textAlign: TextAlign.end)),
      ]),
    );
  }
}

/// A bar chart of sales: one bar a day, or a month when [monthly].
class SalesBars extends StatelessWidget {
  const SalesBars(this.data, {super.key, this.monthly = false});
  final List<(DateTime, double)> data;
  final bool monthly;

  String _when(DateTime d) => monthly ? '${d.year}/${d.month}' : app.date(d);

  @override
  Widget build(BuildContext context) {
    final max = data.map((e) => e.$2).fold<double>(0, (a, b) => b > a ? b : a);
    // Label every bar when they fit, otherwise every few.
    final every = data.length <= 16 ? 1 : (data.length / 8).ceil();
    final thin = data.length > 20;
    return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      for (var i = 0; i < data.length; i++)
        Expanded(
          child: Tooltip(
            message: '${_when(data[i].$1)}  ${app.money(data[i].$2)}',
            child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
              Flexible(
                child: FractionallySizedBox(
                  heightFactor: max == 0 ? 0.02 : (data[i].$2 / max).clamp(0.02, 1.0),
                  child: Container(
                    margin: EdgeInsets.symmetric(horizontal: thin ? 1 : 4),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [Color(0xFF1B7F4B), Color(0xFF6FCF97)],
                      ),
                      borderRadius: BorderRadius.circular(thin ? 2 : 6),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(i % every == 0 ? '${monthly ? data[i].$1.month : data[i].$1.day}' : '',
                  maxLines: 1, style: Theme.of(context).textTheme.labelSmall),
            ]),
          ),
        ),
    ]);
  }
}

/// Colour and icon of each order status on the board.
const statusColors = {
  'pending': Color(0xFFF4A300),
  'open': Color(0xFF1B7F4B),
  'ready': Color(0xFF0277BD),
  'out': Color(0xFFEF6C00),
  'done': Color(0xFF607D8B),
};
const statusIcons = {
  'pending': Icons.qr_code_2_rounded,
  'open': Icons.restaurant_rounded,
  'ready': Icons.room_service_rounded,
  'out': Icons.delivery_dining_rounded,
  'done': Icons.verified_rounded,
};

/// The colours and icons of a line's way through the kitchen.
const kitchenColors = {
  'held': Color(0xFF90A4AE),
  'pending': Color(0xFFF4A300),
  'new': Color(0xFFE65100),
  'cooking': Color(0xFFD84315),
  'ready': Color(0xFF2E7D32),
  'served': Color(0xFF607D8B),
};
const kitchenIcons = {
  'held': Icons.edit_note_rounded,
  'pending': Icons.qr_code_2_rounded,
  'new': Icons.receipt_long_rounded,
  'cooking': Icons.local_fire_department_rounded,
  'ready': Icons.room_service_rounded,
  'served': Icons.done_all_rounded,
};

const stationIcons = {
  'kitchen': Icons.soup_kitchen_rounded,
  'counter': Icons.local_bar_rounded,
  'none': Icons.block_rounded,
};

const typeIcons = {
  'dine_in': Icons.table_restaurant_rounded,
  'takeaway': Icons.takeout_dining_rounded,
  'delivery': Icons.delivery_dining_rounded,
};

/// The colours of a table on the floor plan, by what is happening at it.
const tableColors = {
  'free': Color(0xFF78909C),
  'reserved': Color(0xFF5E35B1),
  'seated': Color(0xFF1B7F4B),
  'cooking': Color(0xFFE65100),
  'ready': Color(0xFF0277BD),
  'bill': Color(0xFFC62828),
  'call': Color(0xFFAD1457),
};

/// A small rounded label with the order's status.
class StatusPill extends StatelessWidget {
  const StatusPill(this.status, {super.key, this.late = false});
  final String status;
  final bool late;

  @override
  Widget build(BuildContext context) {
    final c = late ? const Color(0xFFC62828) : (statusColors[status] ?? Colors.grey);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(late ? Icons.alarm_rounded : statusIcons[status], size: 14, color: c),
        const SizedBox(width: 4),
        Flexible(
          child: Text(late ? tr('late') : tr('os_$status'),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w600)),
        ),
      ]),
    );
  }
}

/// A small rounded label with where a line is in the kitchen.
class KitchenPill extends StatelessWidget {
  const KitchenPill(this.state, {super.key});
  final String state;

  @override
  Widget build(BuildContext context) {
    final c = kitchenColors[state] ?? Colors.grey;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(kitchenIcons[state], size: 14, color: c),
        const SizedBox(width: 4),
        Flexible(
          child: Text(tr('k_$state'),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w600)),
        ),
      ]),
    );
  }
}

/// Minutes since [t], as "5 min" or "1 h 10".
String sinceText(DateTime t, [DateTime? now]) {
  final m = (now ?? DateTime.now()).difference(t).inMinutes;
  if (m < 60) return '$m ${tr('min')}';
  return '${m ~/ 60} ${tr('hour_short')} ${(m % 60).toString().padLeft(2, '0')}';
}
