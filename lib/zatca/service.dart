import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../app_state.dart';
import '../db.dart';
import '../device.dart';
import '../server/remote_db.dart';
import '../models.dart';
import 'api.dart';
import 'crypto.dart';
import 'onboard.dart';
import 'xml.dart';

/// ZATCA Phase 2 in the app: onboarding, signing each sale as it is saved
/// (so the printed QR carries the signature) and reporting to Fatoora.
class Zatca {
  Zatca._();
  static const _store = FlutterSecureStorage();
  static const _credsKey = 'zatca_creds';
  static ZCreds? _creds;

  /// Ticks whenever a document's status changes, so open screens can reload.
  static final changes = ValueNotifier<int>(0);

  static Future<ZCreds?> creds() async {
    if (_creds != null) return _creds;
    final s = await _store.read(key: _credsKey);
    if (s == null || s.isEmpty) return null;
    return _creds = ZCreds.fromJson(jsonDecode(s) as Map<String, dynamic>);
  }

  /// Seller details used in every invoice, from Settings › ZATCA.
  static ZSeller seller() => ZSeller(
        name: app.get('zatca_name', app.storeName),
        vat: app.taxNumber,
        crn: app.get('zatca_crn'),
        street: app.get('zatca_street'),
        building: app.get('zatca_building'),
        district: app.get('zatca_district'),
        city: app.get('zatca_city'),
        postal: app.get('zatca_postal'),
      );

  /// Onboards this device with ZATCA and starts a new invoice chain.
  static Future<void> connect(String env, String otp, {void Function(String)? log}) async {
    final s = seller();
    final serial = app.get('zatca_serial').isNotEmpty ? app.get('zatca_serial') : uuidV4();
    final info = CsrInfo(
      vatNumber: s.vat,
      orgName: s.name,
      branch: app.get('zatca_branch', 'Main branch'),
      commonName: 'QuantumRestaurant-${serial.substring(0, 8)}',
      egsSerial: '1-QuantumRestaurant|2-Device|3-$serial',
      address: '${s.building} ${s.street}, ${s.district}, ${s.city}',
      category: app.get('zatca_category', category),
    );
    final c = await onboard(api: ZatcaApi(env), info: info, seller: s, otp: otp, log: log);
    await _store.write(key: _credsKey, value: c.encode());
    _creds = c;
    await app.set('zatca_serial', serial);
    await app.set('zatca_icv', '0');
    await app.set('zatca_pih', firstPih);
    await app.set('zatca_env', env);
  }

  static Future<void> disconnect() async {
    await _store.delete(key: _credsKey);
    _creds = null;
    await app.set('zatca_env', '');
  }

  static bool get _canSign => app.zatcaPhase2 && app.taxMode != TaxMode.none && app.taxRate > 0;

  /// The business category sent in the device's certificate request.
  static const category = 'Restaurants';

  static Future<ZDoc> _doc(Sale s, String type, int icv, String pih) async {
    final rate = app.taxRate;
    final incl = app.taxMode == TaxMode.inclusive;
    double net(double v) => incl ? r2(v / (1 + rate / 100)) : v;
    return ZDoc(
      type: type,
      id: type == '388' ? '${s.id}' : 'CN-${s.id}',
      uuid: uuidV4(),
      icv: icv,
      pih: pih,
      issued: type == '388' ? s.date : DateTime.now(),
      payment: const {'cash': '10', 'card': '48', 'transfer': '30', 'credit': '1'}[s.method] ?? '10',
      lines: [
        for (final it in s.items) ZLine(it.name, it.qty, net(it.price)),
        if (s.service > 0) ZLine(tr('service'), 1, net(s.service)),
      ],
      allowance: net(s.discount),
      rate: rate,
      buyer: s.partyName,
      refId: type == '388' ? null : '${s.id}',
      reason: type == '388' ? null : 'Cancellation of the invoice',
      payable: s.total,
    );
  }

  /// Signs [s] as a simplified invoice (or its credit note) and stores it.
  /// Returns false when Phase 2 is not set up. Sends it when auto-send is on.
  static Future<bool> sign(Sale s, {String type = '388'}) async {
    if (!_canSign) return false;
    // A till connected to the shop's PC: the PC holds the certificate and signs.
    if (Device.isClient) {
      final db = await Db.db;
      if (db is RemoteDatabase) return (await db.client.call('zatcaSign', {'sale': s.id, 'type': type})) == true;
    }
    final c = await creds();
    if (c == null) return false;
    final icv = (int.tryParse(app.get('zatca_icv')) ?? 0) + 1;
    final d = await _doc(s, type, icv, app.get('zatca_pih', firstPih));
    final signed = signDoc(d, seller(), c.key, c.cert);
    final id = await Db.addZatcaDoc({
      'sale_id': s.id,
      'type': type,
      'uuid': signed.uuid,
      'icv': icv,
      'hash': signed.hash,
      'qr': signed.qr,
      'xml': signed.xml,
      'created': DateTime.now().toIso8601String(),
    });
    await app.set('zatca_icv', '$icv');
    await app.set('zatca_pih', signed.hash);
    if (app.zatcaAutoSend) unawaited(send(id).catchError((_) => ''));
    return true;
  }

  /// Reports one stored document. Returns the status shown to the user.
  static Future<String> send(int docId) async {
    try {
      return await _send(docId);
    } finally {
      changes.value++;
    }
  }

  static Future<String> _send(int docId) async {
    if (Device.isClient) {
      final db = await Db.db;
      if (db is RemoteDatabase) return '${await db.client.call('zatcaSend', {'doc': docId}, timeout: const Duration(seconds: 60))}';
    }
    final rows = await (await Db.db).query('zatca_docs', where: 'id=?', whereArgs: [docId]);
    if (rows.isEmpty) return 'pending';
    final d = rows.first;
    final c = await creds();
    if (c == null) return 'not_connected';
    try {
      final r = await ZatcaApi(c.env).report(c.token, c.secret, d['hash'] as String, d['uuid'] as String,
          base64.encode(utf8.encode(d['xml'] as String)));
      final status = r.ok && r.errors.isEmpty ? 'reported' : (r.code == 409 ? 'reported' : 'rejected');
      final msg = r.summary;
      if (r.code >= 500 || r.code == 401 || r.code == 429) {
        await Db.setZatcaStatus(docId, 'pending', msg);
        return 'pending';
      }
      await Db.setZatcaStatus(docId, status, msg);
      return status;
    } catch (e) {
      await Db.setZatcaStatus(docId, 'pending', '$e');
      return 'pending';
    }
  }

  /// Sends every document ZATCA has not accepted yet. Returns how many were reported.
  static Future<int> sendPending() async {
    var n = 0;
    for (final d in await Db.zatcaPending()) {
      if (d['status'] == 'rejected') continue;
      if (await send(d['id'] as int) == 'reported') n++;
    }
    return n;
  }
}
