import 'app_state.dart';
import 'db.dart';
import 'device.dart';
import 'models.dart';
import 'server/shop_server.dart';

/// A Saudi VAT registration number: 15 digits that start and end with 3.
bool validSaudiVat(String? v) => RegExp(r'^3\d{13}3$').hasMatch((v ?? '').trim());

DateTime _at(DateTime day, String hhmm) {
  final parts = hhmm.split(':');
  final h = int.tryParse(parts.first) ?? 0;
  final m = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
  return DateTime(day.year, day.month, day.day, h, m);
}

/// Whether [start]..[start]+[minutes] falls on the staff member's working day and hours.
bool withinHours(Staff s, DateTime start, int minutes) {
  if (!s.days.contains(start.weekday)) return false;
  final from = _at(start, s.from);
  var to = _at(start, s.to);
  if (!to.isAfter(from)) to = to.add(const Duration(days: 1)); // hours past midnight
  final end = start.add(Duration(minutes: minutes));
  return !start.isBefore(from) && !end.isAfter(to);
}

/// The staff member who takes an order when nobody chooses: the main one.
Future<Staff?> defaultStaff() async {
  final list = await Db.staff();
  if (list.isEmpty) return null;
  return list.where((d) => d.id == app.mainStaffId).firstOrNull ?? list.first;
}

/// "Dine-in", "Takeaway" or "Delivery" in the app's language.
String typeName(String? t, {String Function(String)? tt}) => t == null ? '' : (tt ?? tr)('type_$t');

/// "Kitchen", "Counter" or "No ticket".
String stationName(String? s) => s == null ? '' : tr('station_$s');

/// Where an order is going, for lists and tickets: "Table 4 · 3 guests",
/// "Takeaway · Sara" or "Delivery · Olaya".
String orderPlace(Sale s, {String Function(String)? t}) {
  final tt = t ?? tr;
  if (s.dineIn) {
    return [
      if (s.tableName != null) s.tableName! else typeName(s.type, tt: tt),
      if (s.guests > 0) '${s.guests} ${tt('guests')}',
    ].join(' · ');
  }
  return [typeName(s.type, tt: tt), if (s.who.isNotEmpty) s.who].join(' · ');
}

/// A message to the guest from the restaurant's own wording in Settings or
/// the built-in one. Fields: {name} {ticket} {store} {total} {due} {link}.
String orderMessage(Sale s, {String key = 'ready_msg'}) {
  final template = app.get(key).isEmpty ? tr(key) : app.get(key);
  return template
      .replaceAll('{name}', s.partyName ?? s.guestName ?? '')
      .replaceAll('{ticket}', s.ticket)
      .replaceAll('{store}', app.storeName.isEmpty ? tr('app') : app.storeName)
      .replaceAll('{total}', app.money(s.total))
      .replaceAll('{due}', app.money(s.due > 0.004 ? s.due : 0))
      .replaceAll('{link}', orderLink(s) ?? '')
      .replaceAll(RegExp(r' {2,}'), ' ')
      .trim();
}

/// The restaurant server's address that guests' phones open, e.g.
/// http://192.168.1.20:8787, or null when no server is known.
Future<String?> menuBase() async {
  var host = app.menuHost.trim();
  if (host.isEmpty) {
    if (Device.isClient) {
      return Device.serverUrl;
    }
    final a = await ShopServer.addresses();
    if (a.isEmpty) return null;
    host = '${a.first}:${ShopServer.port ?? Device.port}';
  }
  if (!host.startsWith('http')) host = 'http://$host';
  return host;
}

/// Set at start-up and when the server starts, so links can be built
/// without waiting: the last [menuBase] found.
String? lastMenuBase;

Future<void> refreshMenuBase() async => lastMenuBase = await menuBase();

/// The QR code of a table: guests who scan it see the menu and order for it.
String tableLink(String base, DiningTable t) => '$base/t/${t.key}';

/// The counter's QR code for takeaway orders.
String takeawayLink(String base) => '$base/m';

/// The guest's own link to [s]: its progress and its bill.
String? orderLink(Sale s) => lastMenuBase == null || s.key.isEmpty ? null : '$lastMenuBase/o/${s.key}';

/// Expense categories most restaurants use.
const commonExpenses = ['Rent', 'Electricity', 'Gas', 'Water', 'Salaries', 'Delivery apps', 'Cleaning', 'Maintenance'];
