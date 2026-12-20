double _d(Object? v) => (v as num?)?.toDouble() ?? 0;
DateTime? _dt(Object? v) => v == null || (v as String).isEmpty ? null : DateTime.tryParse(v);
String? _s(String? v) => (v ?? '').trim().isEmpty ? null : v!.trim();

/// Where a menu item is made, and so which printer gets its ticket:
/// the kitchen printer, the counter (receipt) printer for drinks and
/// desserts made at the counter, or none (bottled water, bread).
const stations = ['kitchen', 'counter', 'none'];

/// How the guest gets the order.
const orderTypes = ['dine_in', 'takeaway', 'delivery'];

/// An item on the menu (a dish, a drink, a side) or a supply the restaurant
/// buys and keeps in stock (canned drinks, packaging). Dishes made to order
/// don't track stock.
class Product {
  int? id;
  String name;
  String? barcode;
  String? category;
  double price;
  double cost;
  double stock;
  String? unit;
  double lowStock;
  bool trackStock;

  /// A line under the name on the menu and the QR menu: what is in it.
  String? description;

  /// kitchen, counter or none (see [stations]).
  String station;

  /// Off when the kitchen runs out: hidden from the QR menu, greyed at the till.
  bool available;

  /// Also sold on the QR menu.
  bool onlineMenu;

  Product({
    this.id,
    required this.name,
    this.barcode,
    this.category,
    this.price = 0,
    this.cost = 0,
    this.stock = 0,
    this.unit,
    this.lowStock = 0,
    this.trackStock = false,
    this.description,
    this.station = 'kitchen',
    this.available = true,
    this.onlineMenu = true,
  });

  bool get isLow => trackStock && stock <= lowStock;

  /// Can be ordered now: available, and in stock when stock is tracked.
  bool get canOrder => available && (!trackStock || stock > 0);

  factory Product.fromMap(Map<String, Object?> m) => Product(
        id: m['id'] as int?,
        name: m['name'] as String,
        barcode: m['barcode'] as String?,
        category: m['category'] as String?,
        price: _d(m['price']),
        cost: _d(m['cost']),
        stock: _d(m['stock']),
        unit: m['unit'] as String?,
        lowStock: _d(m['low_stock']),
        trackStock: (m['track_stock'] as int? ?? 0) == 1,
        description: m['description'] as String?,
        station: (m['station'] as String?) ?? 'kitchen',
        available: (m['available'] as int? ?? 1) == 1,
        onlineMenu: (m['online'] as int? ?? 1) == 1,
      );

  Map<String, Object?> toMap() => {
        'name': name,
        'barcode': (barcode ?? '').isEmpty ? null : barcode,
        'category': (category ?? '').isEmpty ? null : category,
        'price': price,
        'cost': cost,
        'stock': stock,
        'unit': unit,
        'low_stock': lowStock,
        'track_stock': trackStock ? 1 : 0,
        'description': _s(description),
        'station': stations.contains(station) ? station : 'kitchen',
        'available': available ? 1 : 0,
        'online': onlineMenu ? 1 : 0,
      };
}

/// A table in the dining room, with the key its QR code carries.
class DiningTable {
  int? id;
  String name;

  /// Indoor, terrace, family section, VIP...
  String? area;
  int seats;
  int sort;

  /// The random key in the table's QR code: guests who scan it order for
  /// this table. A new key makes old printed codes stop working.
  String key;

  DiningTable({this.id, required this.name, this.area, this.seats = 4, this.sort = 0, this.key = ''});

  factory DiningTable.fromMap(Map<String, Object?> m) => DiningTable(
        id: m['id'] as int?,
        name: m['name'] as String,
        area: m['area'] as String?,
        seats: m['seats'] as int? ?? 4,
        sort: m['sort'] as int? ?? 0,
        key: (m['qr_key'] as String?) ?? '',
      );

  Map<String, Object?> toMap() => {'name': name, 'area': _s(area), 'seats': seats, 'sort': sort, 'qr_key': key};
}

/// A table with what is happening at it now, for the floor plan.
class TableState {
  final DiningTable table;

  /// The open order at the table, if any.
  final Sale? order;

  /// Lines still in the kitchen, and lines ready to take to the table.
  final int cooking, ready;

  /// Lines a guest ordered by QR that staff haven't accepted yet.
  final int pending;

  /// The next reservation today, within the next two hours.
  final Appointment? reservation;

  const TableState(this.table, {this.order, this.cooking = 0, this.ready = 0, this.pending = 0, this.reservation});

  bool get free => order == null;

  /// free, reserved, seated, cooking, ready, bill, call (a guest called a waiter).
  String get state {
    final o = order;
    if (o == null) return reservation == null ? 'free' : 'reserved';
    if (o.waiterCalled) return 'call';
    if (o.billRequested) return 'bill';
    if (ready > 0) return 'ready';
    if (cooking > 0 || pending > 0) return 'cooking';
    return 'seated';
  }
}

/// A customer (kind 'C') or a supplier ('S').
class Party {
  int? id;
  String kind;
  String name;
  String? phone;
  String? email;

  /// Where to deliver.
  String? address;

  /// Preferences and allergies, e.g. "no nuts, extra spicy".
  String? note;

  /// Positive: the customer owes the shop (we owe a supplier). Negative:
  /// prepaid credit the customer can spend on orders.
  double balance;

  /// Customer number, given automatically.
  String? code;

  /// Commercial registration and VAT numbers, for a business customer
  /// (a company that orders lunches, an event).
  String? crNo;
  String? vatNo;

  /// Who to deal with at a business.
  String? contact;

  /// A standing discount on every order, in percent (0 = none).
  double discountPct;

  Party({
    this.id,
    required this.kind,
    required this.name,
    this.phone,
    this.email,
    this.address,
    this.note,
    this.balance = 0,
    this.code,
    this.crNo,
    this.vatNo,
    this.contact,
    this.discountPct = 0,
  });

  bool get isClient => kind == 'C';
  bool get isBusiness => (crNo ?? '').isNotEmpty || (vatNo ?? '').isNotEmpty;

  /// Prepaid money the customer can spend on orders.
  double get credit => balance < 0 ? -balance : 0;

  factory Party.fromMap(Map<String, Object?> m) => Party(
        id: m['id'] as int?,
        kind: m['kind'] as String,
        name: m['name'] as String,
        phone: m['phone'] as String?,
        email: m['email'] as String?,
        address: m['address'] as String?,
        note: m['note'] as String?,
        balance: _d(m['balance']),
        code: m['code'] as String?,
        crNo: m['cr_no'] as String?,
        vatNo: m['vat_no'] as String?,
        contact: m['contact'] as String?,
        discountPct: _d(m['discount_pct']),
      );

  Map<String, Object?> toMap() => {
        'kind': kind,
        'name': name,
        'phone': phone,
        'email': email,
        'address': address,
        'note': note,
        'balance': balance,
        'code': _s(code),
        'cr_no': _s(crNo),
        'vat_no': _s(vatNo),
        'contact': _s(contact),
        'discount_pct': discountPct,
      };
}


/// One line of an order: a menu item with its quantity and the kitchen's
/// note ("no onions"), sent to the kitchen in a round.
class SaleItem {
  int? id;
  int? productId;
  String name;
  double qty;
  double price;
  double cost;

  /// "No onions, extra sauce".
  String? note;

  /// Who served it (optional), the staff member's commission rate at the
  /// time, and their name for display.
  int? staffId;
  double commissionPct;
  String? staffName;

  /// kitchen, counter or none: which printer gets the ticket.
  String station;

  /// Where the line is: held (on the order, not sent yet), pending (ordered
  /// by a guest's phone, waiting for staff), new (sent to the kitchen),
  /// cooking, ready (to take to the table) or served.
  String kitchen;

  /// When it went to the kitchen, and which round of the order it was in.
  DateTime? sentAt;
  int round;

  SaleItem({
    this.id,
    this.productId,
    required this.name,
    required this.qty,
    required this.price,
    required this.cost,
    this.note,
    this.staffId,
    this.commissionPct = 0,
    this.staffName,
    this.station = 'none',
    this.kitchen = 'held',
    this.sentAt,
    this.round = 0,
  });

  static const states = ['held', 'pending', 'new', 'cooking', 'ready', 'served'];

  double get total => qty * price;

  /// Made somewhere (has a ticket), as opposed to a fee or a bottle.
  bool get cooked => station != 'none';

  /// In the kitchen's hands: sent and not ready yet.
  bool get inKitchen => kitchen == 'new' || kitchen == 'cooking';

  factory SaleItem.fromMap(Map<String, Object?> m) => SaleItem(
        id: m['id'] as int?,
        productId: m['product_id'] as int?,
        name: m['name'] as String,
        qty: _d(m['qty']),
        price: _d(m['price']),
        cost: _d(m['cost']),
        note: m['note'] as String?,
        staffId: m['staff_id'] as int?,
        commissionPct: _d(m['commission_pct']),
        staffName: m['staff_name'] as String?,
        station: (m['station'] as String?) ?? 'none',
        kitchen: (m['kitchen'] as String?) ?? 'held',
        sentAt: _dt(m['sent_at']),
        round: m['round'] as int? ?? 0,
      );

  Map<String, Object?> toMap() => {
        'product_id': productId,
        'name': name,
        'qty': qty,
        'price': price,
        'cost': cost,
        'note': _s(note),
        'staff_id': staffId,
        'commission_pct': commissionPct,
        'station': station,
        'kitchen': kitchen,
        'sent_at': sentAt?.toIso8601String(),
        'round': round,
      };
}

/// A restaurant order and its bill: dine-in at a table, takeaway or
/// delivery. Rounds of items go to the kitchen while it is open; once it is
/// paid in full the bill is final (signed for ZATCA) and the order is done
/// when the guests leave, collect it or receive it.
class Sale {
  int? id;
  DateTime date;
  int? partyId;
  String? partyName;
  String? partyPhone;
  double subtotal;
  double discount;
  double service;
  double tax;
  double total;
  double paid;

  /// cash, card, transfer, credit (on account) or wallet (prepaid credit).
  String method;
  String? note;
  bool voided;
  List<SaleItem> items;

  /// The waiter or cashier who opened the order.
  int? staffId;
  String? staffName;

  /// dine_in, takeaway or delivery.
  String type;

  /// The table of a dine-in order, and how many guests sit at it.
  int? tableId;
  String? tableName;
  int guests;

  /// pending (a guest's QR order not accepted yet), open, ready (takeaway
  /// or delivery waiting to leave), out (with the driver) or done.
  String status;

  /// pos (taken by staff) or qr (a guest's phone).
  String source;

  /// The guest's name for a takeaway or a QR order without a customer file.
  String? guestName;

  /// Where a delivery goes, its charge (also a line of the order), and the driver.
  String? address;
  double deliveryFee;
  int? driverId;
  String? driverName;

  /// A discount and a service charge kept as percents, so they follow
  /// the bill as rounds are added (0 = a fixed amount, or none).
  double discountPct;
  double servicePct;

  /// The bill is final: paid in full and signed. No more items can be added.
  bool billed;

  /// The guest asked for the bill, or called a waiter, from their phone.
  bool billRequested;
  bool waiterCalled;

  /// The random key of the guest's link: the QR code that shows the
  /// order, its progress and the bill on their phone.
  String key;

  /// When everything was ready, and when the order was done.
  DateTime? readyAt;
  DateTime? doneAt;

  Sale({
    this.id,
    required this.date,
    this.partyId,
    this.partyName,
    this.partyPhone,
    required this.subtotal,
    this.discount = 0,
    this.service = 0,
    this.tax = 0,
    required this.total,
    required this.paid,
    this.method = 'cash',
    this.note,
    this.voided = false,
    this.items = const [],
    this.staffId,
    this.staffName,
    this.type = 'dine_in',
    this.tableId,
    this.tableName,
    this.guests = 0,
    this.status = 'open',
    this.source = 'pos',
    this.guestName,
    this.address,
    this.deliveryFee = 0,
    this.driverId,
    this.driverName,
    this.discountPct = 0,
    this.servicePct = 0,
    this.billed = false,
    this.billRequested = false,
    this.waiterCalled = false,
    this.key = '',
    this.readyAt,
    this.doneAt,
  });

  static const statuses = ['pending', 'open', 'ready', 'out', 'done'];

  /// What the guest still owes.
  double get due => total - paid;

  bool get dineIn => type == 'dine_in';
  bool get delivery => type == 'delivery';
  bool get takeaway => type == 'takeaway';

  /// Still at a table, in the kitchen or on its way.
  bool get open => !voided && status != 'done';

  /// Paid in full.
  bool get settled => due <= 0.004;

  /// Items can still be added (the bill is not final).
  bool get editable => open && !billed;

  /// Who the order is for: the customer, the guest's name or the table.
  String get who => partyName ?? guestName ?? (tableName == null ? '' : tableName!);

  /// The next step on the board, or null when there is none (dine-in
  /// orders close when they are paid and the guests leave).
  String? get nextStatus => switch (status) {
        'pending' => 'open',
        'open' when !dineIn => 'ready',
        'ready' when delivery => 'out',
        'ready' => 'done',
        'out' => 'done',
        _ => null,
      };

  /// The order number printed on the bill and the kitchen tickets.
  String get ticket => ticketOf(id);

  factory Sale.fromMap(Map<String, Object?> m, List<SaleItem> items) => Sale(
        id: m['id'] as int?,
        date: DateTime.parse(m['date'] as String),
        partyId: m['party_id'] as int?,
        partyName: m['party_name'] as String?,
        partyPhone: m['party_phone'] as String?,
        subtotal: _d(m['subtotal']),
        discount: _d(m['discount']),
        service: _d(m['service']),
        tax: _d(m['tax']),
        total: _d(m['total']),
        paid: _d(m['paid']),
        method: (m['method'] as String?) ?? 'cash',
        note: m['note'] as String?,
        voided: (m['voided'] as int? ?? 0) == 1,
        items: items,
        staffId: m['staff_id'] as int?,
        staffName: m['staff_name'] as String?,
        type: (m['order_type'] as String?) ?? 'dine_in',
        tableId: m['table_id'] as int?,
        tableName: m['table_name'] as String?,
        guests: m['guests'] as int? ?? 0,
        status: (m['status'] as String?) ?? 'open',
        source: (m['source'] as String?) ?? 'pos',
        guestName: m['guest_name'] as String?,
        address: m['address'] as String?,
        deliveryFee: _d(m['delivery_fee']),
        driverId: m['driver_id'] as int?,
        driverName: m['driver_name'] as String?,
        discountPct: _d(m['discount_pct']),
        servicePct: _d(m['service_pct']),
        billed: (m['billed'] as int? ?? 0) == 1,
        billRequested: (m['bill_requested'] as int? ?? 0) == 1,
        waiterCalled: (m['waiter_called'] as int? ?? 0) == 1,
        key: (m['qr_key'] as String?) ?? '',
        readyAt: _dt(m['ready_at']),
        doneAt: _dt(m['done_at']),
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'date': date.toIso8601String(),
        'party_id': partyId,
        'subtotal': subtotal,
        'discount': discount,
        'service': service,
        'tax': tax,
        'total': total,
        'paid': paid,
        'method': method,
        'note': _s(note),
        'staff_id': staffId,
        'order_type': type,
        'table_id': dineIn ? tableId : null,
        'guests': guests,
        'status': status,
        'source': source,
        'guest_name': _s(guestName),
        'address': _s(address),
        'delivery_fee': deliveryFee,
        'driver_id': driverId,
        'discount_pct': discountPct,
        'service_pct': servicePct,
        'billed': billed ? 1 : 0,
        'bill_requested': billRequested ? 1 : 0,
        'waiter_called': waiterCalled ? 1 : 0,
        'qr_key': key,
        'ready_at': readyAt?.toIso8601String(),
        'done_at': doneAt?.toIso8601String(),
      };
}

/// An order number as printed: four digits, e.g. 0042.
String ticketOf(int? id) => '${id ?? 0}'.padLeft(4, '0');

class PurchaseItem {
  int? productId;
  String name;
  double qty;
  double cost;

  PurchaseItem({this.productId, required this.name, required this.qty, required this.cost});

  double get total => qty * cost;

  factory PurchaseItem.fromMap(Map<String, Object?> m) => PurchaseItem(
      productId: m['product_id'] as int?, name: m['name'] as String, qty: _d(m['qty']), cost: _d(m['cost']));

  Map<String, Object?> toMap() => {'product_id': productId, 'name': name, 'qty': qty, 'cost': cost};
}

/// A bill from a supplier: meat, vegetables, drinks, packaging.
class Purchase {
  int? id;
  DateTime date;
  int? partyId;
  String? partyName;
  double total;
  double paid;
  String? note;
  List<PurchaseItem> items;

  Purchase({
    this.id,
    required this.date,
    this.partyId,
    this.partyName,
    required this.total,
    required this.paid,
    this.note,
    this.items = const [],
  });

  factory Purchase.fromMap(Map<String, Object?> m, List<PurchaseItem> items) => Purchase(
        id: m['id'] as int?,
        date: DateTime.parse(m['date'] as String),
        partyId: m['party_id'] as int?,
        partyName: m['party_name'] as String?,
        total: _d(m['total']),
        paid: _d(m['paid']),
        note: m['note'] as String?,
        items: items,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'date': date.toIso8601String(),
        'party_id': partyId,
        'total': total,
        'paid': paid,
        'note': note,
      };
}

/// A running cost: rent, electricity, gas, salaries, delivery apps.
class Expense {
  int? id;
  DateTime date;
  String? category;
  double amount;
  String? note;

  Expense({this.id, required this.date, this.category, required this.amount, this.note});

  factory Expense.fromMap(Map<String, Object?> m) => Expense(
        id: m['id'] as int?,
        date: DateTime.parse(m['date'] as String),
        category: m['category'] as String?,
        amount: _d(m['amount']),
        note: m['note'] as String?,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'date': date.toIso8601String(),
        'category': category,
        'amount': amount,
        'note': note,
      };
}


class Report {
  final int count;
  final double sales, tax, discount, collected, cogs, gross, expenses, purchases;
  final double receivable, payable, stockCost, stockValue;
  final List<(String, double, double)> top;
  final List<(String, double)> expenseByCategory;

  const Report({
    required this.count,
    required this.sales,
    required this.tax,
    required this.discount,
    required this.collected,
    required this.cogs,
    required this.gross,
    required this.expenses,
    required this.purchases,
    required this.receivable,
    required this.payable,
    required this.stockCost,
    required this.stockValue,
    required this.top,
    required this.expenseByCategory,
  });

  double get net => gross - expenses;
}

/// A member of the restaurant's staff: who takes orders, cooks, serves or
/// drives. Waiters may earn a commission on what they serve.
class Staff {
  int? id;
  String name;
  String? phone;
  double commission;
  bool active;

  /// manager, cashier, waiter, chef, driver or other.
  String role;

  /// Monthly salary, shown in the staff report.
  double salary;

  /// Working days (DateTime.monday..sunday) and hours ('HH:mm').
  List<int> days;
  String from;
  String to;

  Staff({
    this.id,
    required this.name,
    this.phone,
    this.commission = 0,
    this.active = true,
    this.role = 'waiter',
    this.salary = 0,
    List<int>? days,
    this.from = '11:00',
    this.to = '23:59',
  }) : days = days ?? const [1, 2, 3, 4, 5, 6, 7];

  bool get isDriver => role == 'driver';

  static const roles = ['manager', 'cashier', 'waiter', 'chef', 'driver', 'other'];

  factory Staff.fromMap(Map<String, Object?> m) => Staff(
        id: m['id'] as int?,
        name: m['name'] as String,
        phone: m['phone'] as String?,
        commission: _d(m['commission']),
        active: (m['active'] as int? ?? 1) == 1,
        role: m['role'] as String? ?? 'waiter',
        salary: _d(m['salary']),
        days: [
          for (final p in ((m['days'] as String?) ?? '1,2,3,4,5,6,7').split(','))
            if (int.tryParse(p) != null) int.parse(p)
        ],
        from: m['hours_from'] as String? ?? '11:00',
        to: m['hours_to'] as String? ?? '23:59',
      );

  Map<String, Object?> toMap() => {
        'name': name,
        'phone': phone,
        'commission': commission,
        'active': active ? 1 : 0,
        'role': role,
        'salary': salary,
        'days': days.join(','),
        'hours_from': from,
        'hours_to': to,
      };
}

/// A table reservation, or a catering order for an event, and who looks after it.
class Appointment {
  int? id;
  DateTime start;
  int minutes;
  int? partyId;
  String name;
  String? phone;
  String? email;

  /// Where a catering order goes.
  String? address;
  int? staffId;
  String? staffName;

  /// The order made when the guests arrived.
  int? orderId;

  /// booked, confirmed, done (seated), cancelled or no_show.
  String status;
  String? note;
  bool reminded;

  /// reservation or catering.
  String kind;

  /// How many guests, and the table kept for them.
  int guests;
  int? tableId;
  String? tableName;

  Appointment({
    this.id,
    required this.start,
    this.minutes = 90,
    this.partyId,
    required this.name,
    this.phone,
    this.email,
    this.address,
    this.staffId,
    this.staffName,
    this.orderId,
    this.status = 'booked',
    this.note,
    this.reminded = false,
    this.kind = 'reservation',
    this.guests = 2,
    this.tableId,
    this.tableName,
  });

  DateTime get end => start.add(Duration(minutes: minutes));

  /// Still to happen.
  bool get open => status == 'booked' || status == 'confirmed';

  static const statuses = ['booked', 'confirmed', 'done', 'cancelled', 'no_show'];
  static const kinds = ['reservation', 'catering'];

  factory Appointment.fromMap(Map<String, Object?> m) => Appointment(
        id: m['id'] as int?,
        start: DateTime.parse(m['start'] as String),
        minutes: m['minutes'] as int? ?? 90,
        partyId: m['party_id'] as int?,
        name: m['name'] as String? ?? '',
        phone: m['phone'] as String?,
        email: m['email'] as String?,
        address: m['address'] as String?,
        staffId: m['staff_id'] as int?,
        staffName: m['staff_name'] as String?,
        orderId: m['order_id'] as int?,
        status: m['status'] as String? ?? 'booked',
        note: m['note'] as String?,
        reminded: (m['reminded'] as int? ?? 0) == 1,
        kind: m['kind'] as String? ?? 'reservation',
        guests: m['guests'] as int? ?? 2,
        tableId: m['table_id'] as int?,
        tableName: m['table_name'] as String?,
      );

  Map<String, Object?> toMap() => {
        'start': start.toIso8601String(),
        'minutes': minutes,
        'party_id': partyId,
        'name': name,
        'phone': phone,
        'email': email,
        'address': _s(address),
        'staff_id': staffId,
        'order_id': orderId,
        'status': status,
        'note': note,
        'reminded': reminded ? 1 : 0,
        'kind': kind,
        'guests': guests,
        'table_id': tableId,
      };
}

/// One staff member's work in a period: lines served, net sales and commission.
class StaffCommission {
  final int staffId;
  final String name;
  final double services, net, commission;
  const StaffCommission(this.staffId, this.name, this.services, this.net, this.commission);
}

/// The counts on the home screen and the boards.
class BoardCounts {
  /// QR orders waiting for staff, open orders, orders with lines in the
  /// kitchen, takeaway or delivery orders ready, deliveries on the road.
  final int pending, open, kitchen, ready, out;

  /// Tables with guests, and all tables.
  final int busyTables, tables;

  /// Guests at the tables now, reservations still to come today, and today's revenue.
  final int guests, reservationsToday;
  final double revenueToday;

  const BoardCounts({
    this.pending = 0,
    this.open = 0,
    this.kitchen = 0,
    this.ready = 0,
    this.out = 0,
    this.busyTables = 0,
    this.tables = 0,
    this.guests = 0,
    this.reservationsToday = 0,
    this.revenueToday = 0,
  });
}
