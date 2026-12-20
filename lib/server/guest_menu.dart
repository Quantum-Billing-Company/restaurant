import 'dart:convert';
import 'dart:io';

import '../app_state.dart';
import '../db.dart';
import '../models.dart';
import '../receipt.dart';
import '../restaurant.dart';
import '../strings.dart';
import 'guest_page.dart';

/// The guests' side of the restaurant server: the menu a phone opens from
/// a table's QR code, the order it sends, and the page where the guest
/// follows the order, sees the bill, calls a waiter or asks for the bill.
/// No pairing code: anyone on the restaurant's Wi-Fi can open these pages,
/// so they only show the menu and the one order a random key points to.
///
///   GET  /t/{table key}        the menu, ordering for that table
///   GET  /m                    the menu for a takeaway order
///   GET  /o/{order key}        the order and its bill
///   GET  /g/menu               the menu as JSON
///   POST /g/order              a new order or a new round {table, items, name, phone, note}
///   GET  /g/order/{key}        the order as JSON
///   POST /g/order/{key}/call   {"what": "bill" | "waiter"}
///   GET  /g/logo               the restaurant's logo
class GuestMenu {
  GuestMenu._();

  /// Guest orders per address in the last ten minutes: a phone can't flood the kitchen.
  static final _recent = <String, List<DateTime>>{};

  /// Ticks when a guest orders or calls, so the screens on this PC can say so.
  static void Function(String what, Sale order)? onGuest;

  static bool handles(String path) =>
      path.startsWith('/t/') || path == '/m' || path.startsWith('/o/') || path.startsWith('/g/');

  static Future<void> handle(HttpRequest req) async {
    final res = req.response;
    final path = req.uri.path;
    res.headers.set('cache-control', 'no-store');
    res.headers.set('x-content-type-options', 'nosniff');
    try {
      if (!app.qrMenuOn) {
        await _text(res, HttpStatus.notFound, tr('qr_menu_off'));
        return;
      }
      if (req.method == 'GET' && path.startsWith('/t/')) {
        final t = await Db.tableByKey(path.substring(3));
        if (t == null) {
          await _text(res, HttpStatus.notFound, tr('qr_unknown'));
          return;
        }
        await _page(res, {'mode': 'table', 'table': t.key, 'tableName': t.name});
        return;
      }
      if (req.method == 'GET' && path == '/m') {
        if (!app.qrTakeaway) {
          await _text(res, HttpStatus.notFound, tr('qr_menu_off'));
          return;
        }
        await _page(res, {'mode': 'takeaway'});
        return;
      }
      if (req.method == 'GET' && path.startsWith('/o/')) {
        final s = await Db.orderByKey(path.substring(3));
        if (s == null) {
          await _text(res, HttpStatus.notFound, tr('qr_unknown'));
          return;
        }
        await _page(res, {'mode': 'order', 'order': s.key});
        return;
      }
      if (req.method == 'GET' && path == '/g/logo') {
        if (app.logo.isEmpty) {
          res.statusCode = HttpStatus.notFound;
        } else {
          res.headers.contentType = ContentType('image', 'png');
          res.add(base64.decode(app.logo));
        }
        return;
      }
      if (req.method == 'GET' && path == '/g/menu') {
        await _json(res, await menuJson());
        return;
      }
      if (req.method == 'POST' && path == '/g/order') {
        final ip = req.connectionInfo?.remoteAddress.address ?? '?';
        final body = jsonDecode(await utf8.decoder.bind(req).join().timeout(const Duration(seconds: 10)));
        final key = await placeOrder(body as Map<String, dynamic>, from: ip);
        await _json(res, {'key': key});
        return;
      }
      final m = RegExp(r'^/g/order/([A-Za-z0-9]{8,})(/call)?$').firstMatch(path);
      if (m != null) {
        final s = await Db.orderByKey(m[1]!);
        if (s == null) {
          res.statusCode = HttpStatus.notFound;
          await _json(res, {'error': tr('qr_unknown')});
          return;
        }
        if (req.method == 'POST' && m[2] != null) {
          final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
          final what = body['what'];
          if (s.open && (what == 'bill' || what == 'waiter')) {
            await Db.setCalls(s.id!, bill: what == 'bill' ? true : null, waiter: what == 'waiter' ? true : null);
            onGuest?.call(what as String, s);
          }
          await _json(res, await orderJson((await Db.sale(s.id!))!));
          return;
        }
        await _json(res, await orderJson(s));
        return;
      }
      await _text(res, HttpStatus.notFound, 'not found');
    } on GuestError catch (e) {
      res.statusCode = HttpStatus.badRequest;
      await _json(res, {'error': e.message});
    } catch (e) {
      res.statusCode = HttpStatus.internalServerError;
      await _json(res, {'error': '$e'});
    }
  }

  static Future<void> _page(HttpResponse res, Map<String, Object?> config) async {
    res.headers.contentType = ContentType.html;
    final store = app.storeName.isEmpty ? tr('app') : app.storeName;
    final conf = jsonEncode({
      ...config,
      'lang': app.lang,
      'text': {for (final l in S.langs) l: guestStrings(l)},
    }).replaceAll('<', r'\u003c');
    res.write(guestPage(title: _esc(store), config: conf, rtl: app.rtl, lang: app.lang));
  }

  static String _esc(String s) =>
      s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

  static Future<void> _json(HttpResponse res, Object? body) async {
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
  }

  static Future<void> _text(HttpResponse res, int status, String text) async {
    res.statusCode = status;
    res.headers.contentType = ContentType.html;
    res.write('<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width">'
        '<body style="font-family:sans-serif;padding:40px;text-align:center"><h2>${_esc(text)}</h2></body>');
  }

  /// The words the guest pages use, in [lang].
  static Map<String, String> guestStrings(String lang) => {
        for (final k in [
          'g_menu', 'g_your_order', 'g_view_order', 'g_send_order', 'g_add', 'g_note', 'g_note_hint', 'g_name',
          'g_phone', 'g_order_note', 'g_empty', 'g_sent', 'g_sent_wait', 'g_order_more', 'g_call_waiter',
          'g_ask_bill', 'g_waiter_coming', 'g_bill_coming', 'g_status', 'g_refresh', 'g_table', 'g_takeaway',
          'g_need_name', 'g_failed', 'g_offline', 'g_all', 'g_lang', 'subtotal', 'discount', 'service', 'tax',
          'total', 'paid', 'due', 'g_pay_at', 'g_thanks', 'g_closed', 'g_number',
          for (final st in SaleItem.states) 'k_$st',
          for (final st in Sale.statuses) 'g_os_$st',
        ])
          k: S.t(lang, k),
        'store': app.storeName.isEmpty ? S.t(lang, 'app') : app.storeName,
      };

  /// The menu as the guest pages show it: what can be ordered now, by category.
  static Future<Map<String, Object?>> menuJson() async {
    final items = await Db.products(supplies: false, available: true, online: true);
    final cats = await Db.categories();
    final groups = <String, List<Map<String, Object?>>>{};
    for (final p in items) {
      groups.putIfAbsent(p.category ?? '', () => []).add({
        'id': p.id,
        'name': p.name,
        'desc': p.description ?? '',
        'price': p.price,
        'priceText': app.money(p.price),
      });
    }
    final order = [...cats.where(groups.containsKey), ...groups.keys.where((k) => !cats.contains(k))];
    return {
      'store': app.storeName.isEmpty ? tr('app') : app.storeName,
      'logo': app.logo.isNotEmpty,
      'currency': app.currency,
      'decimals': app.decimals,
      'rtl': app.rtl,
      'tax': app.taxMode == TaxMode.exclusive ? app.taxRate : 0,
      'categories': [
        for (final c in order) {'name': c, 'items': groups[c]},
      ],
    };
  }

  /// A guest's order from their phone: a new order, or a new round on the
  /// open order of their table. Prices come from the menu, never from the
  /// phone. Returns the key of the guest's order page.
  static Future<String> placeOrder(Map<String, dynamic> body, {String from = '?'}) async {
    final now = DateTime.now();
    final recent = (_recent[from] ?? [])..removeWhere((t) => now.difference(t).inMinutes >= 10);
    if (recent.length >= 8) throw GuestError(tr('g_too_many'));
    final raw = (body['items'] as List?) ?? const [];
    if (raw.isEmpty || raw.length > 40) throw GuestError(tr('g_empty'));
    final lines = <SaleItem>[];
    for (final r in raw) {
      final m = r as Map;
      final p = await Db.product((m['id'] as num).toInt());
      final qty = ((m['qty'] as num?) ?? 0).toInt();
      if (p == null || !p.canOrder || !p.onlineMenu) throw GuestError(tr('g_unavailable'));
      if (qty < 1 || qty > 50) throw GuestError(tr('invalid'));
      final note = '${m['note'] ?? ''}'.trim();
      lines.add(SaleItem(
        productId: p.id,
        name: p.name,
        qty: qty.toDouble(),
        price: p.price,
        cost: p.cost,
        note: note.isEmpty ? null : note.substring(0, note.length > 120 ? 120 : note.length),
        station: p.station,
        kitchen: 'pending',
      ));
    }
    String clip(Object? v, int n) {
      final s = '${v ?? ''}'.trim();
      return s.length > n ? s.substring(0, n) : s;
    }

    final name = clip(body['name'], 60);
    final phone = clip(body['phone'], 20);
    final note = clip(body['note'], 200);
    final tableKey = '${body['table'] ?? ''}';
    Sale? order;
    if (tableKey.isNotEmpty) {
      final t = await Db.tableByKey(tableKey);
      if (t == null) throw GuestError(tr('qr_unknown'));
      final open = await Db.tableOrder(t.id!);
      if (open != null && open.editable) {
        await Db.addItems(open.id!, lines);
        order = open;
      } else {
        final s = Sale(
          date: now,
          subtotal: 0,
          total: 0,
          paid: 0,
          type: 'dine_in',
          tableId: t.id,
          status: 'pending',
          source: 'qr',
          guestName: name.isEmpty ? null : name,
          note: note.isEmpty ? null : note,
          servicePct: app.servicePct,
          items: lines,
        );
        await Db.createOrder(s);
        order = s;
      }
    } else {
      if (!app.qrTakeaway) throw GuestError(tr('qr_menu_off'));
      if (name.isEmpty || phone.replaceAll(RegExp(r'\D'), '').length < 6) throw GuestError(tr('g_need_name'));
      final s = Sale(
        date: now,
        subtotal: 0,
        total: 0,
        paid: 0,
        type: 'takeaway',
        status: 'pending',
        source: 'qr',
        guestName: '$name · $phone',
        note: note.isEmpty ? null : note,
        items: lines,
      );
      await Db.createOrder(s);
      order = s;
    }
    recent.add(now);
    _recent[from] = recent;
    final saved = (await Db.sale(order.id!))!;
    if (app.qrAutoAccept) {
      final sent = await Db.acceptOrder(saved.id!);
      try {
        await printRound((await Db.sale(saved.id!))!, sent);
      } catch (_) {
        // The kitchen screen still shows the round.
      }
    }
    onGuest?.call('order', saved);
    return saved.key;
  }

  /// The order as the guest's page shows it.
  static Future<Map<String, Object?>> orderJson(Sale s) async => {
        'ticket': s.ticket,
        'place': orderPlace(s),
        'type': s.type,
        'status': s.voided ? 'done' : s.status,
        'voided': s.voided,
        'billed': s.billed,
        'billRequested': s.billRequested,
        'waiterCalled': s.waiterCalled,
        'lines': [
          for (final i in s.items)
            {
              'name': i.name,
              'qty': app.number(i.qty),
              'total': app.money(i.total),
              'note': i.note ?? '',
              'state': i.kitchen,
            },
        ],
        'subtotal': app.money(s.subtotal),
        'discount': s.discount > 0 ? app.money(s.discount) : null,
        'service': s.service > 0 ? app.money(s.service) : null,
        'tax': s.tax > 0 ? app.money(s.tax) : null,
        'total': app.money(s.total),
        'paid': s.paid > 0 ? app.money(s.paid) : null,
        'due': s.due > 0.004 ? app.money(s.due) : null,
        // Dine-in guests can order more from the same table.
        'table': s.dineIn && s.tableId != null && s.editable ? (await Db.table(s.tableId!))?.key : null,
      };
}

class GuestError implements Exception {
  final String message;
  GuestError(this.message);
  @override
  String toString() => message;
}
