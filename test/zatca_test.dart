// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';
import 'package:restaurant_manager/zatca/api.dart';
import 'package:restaurant_manager/zatca/crypto.dart';
import 'package:restaurant_manager/zatca/der.dart';
import 'package:restaurant_manager/zatca/onboard.dart';
import 'package:restaurant_manager/zatca/xml.dart';

const seller = ZSeller(
  name: 'Quantum Test Contracting',
  vat: '399999999900003',
  crn: '1010010000',
  street: 'King Fahd Road',
  building: '1234',
  district: 'Al Olaya',
  city: 'Riyadh',
  postal: '12345',
);

final info = CsrInfo(
  vatNumber: seller.vat,
  orgName: seller.name,
  branch: 'Main branch',
  commonName: 'QuantumRestaurant-1',
  egsSerial: '1-QuantumRestaurant|2-Device|3-${uuidV4()}',
  address: 'Riyadh',
  category: 'Construction',
);

void main() {
  test('signature verifies with the public key', () {
    final k = ZKey.generate();
    final msg = utf8.encode('hello');
    final der = DerNode.parse(k.sign(msg)).children;
    final v = ECDSASigner(SHA256Digest())
      ..init(
          false,
          PublicKeyParameter<ECPublicKey>(
              ECPublicKey(ECCurve_secp256k1().curve.decodePoint(k.publicPoint), ECCurve_secp256k1())));
    expect(v.verifySignature(Uint8List.fromList(msg), ECSignature(der[0].bigInt, der[1].bigInt)), isTrue);
  });

  test('a zero-rated invoice names the reason and the buyer ID', () {
    final d = ZDoc(
      id: 'Z-1',
      uuid: uuidV4(),
      icv: 1,
      pih: firstPih,
      issued: DateTime(2026, 12, 19, 10),
      lines: const [ZLine('Site works', 1, 150)],
      rate: 0,
      category: 'Z',
      exemptCode: 'VATEX-SA-HEA',
      exemptReason: 'Private healthcare to citizen',
      buyer: 'Client',
      buyerId: '1000000008',
    );
    final x = unsignedXml(d, seller);
    expect(d.tax, 0);
    expect(d.totalWithTax, 150);
    expect(x, contains('<cbc:ID schemeID="NAT">1000000008</cbc:ID>'));
    expect(x, contains('<cbc:TaxExemptionReasonCode>VATEX-SA-HEA</cbc:TaxExemptionReasonCode>'));
    expect(x, contains('<cbc:Percent>0.00</cbc:Percent>'));
    // The reason appears once, in the document's tax subtotal.
    expect('TaxExemptionReasonCode'.allMatches(x).length, 2);
    final standard = unsignedXml(
        ZDoc(id: 'S-1', uuid: uuidV4(), icv: 1, pih: firstPih, issued: DateTime(2026), lines: const [ZLine('X', 1, 10)], rate: 15),
        seller);
    expect(standard, isNot(contains('TaxExemption')));
    expect(standard, isNot(contains('NAT')));
  });

  test('CSR is well-formed DER', () {
    final pem = buildCsr(ZKey.generate(), info, 'sandbox');
    final b64 = pem.replaceAll(RegExp(r'-----[A-Z ]+-----|\s'), '');
    final csr = DerNode.parse(Uint8List.fromList(base64.decode(b64)));
    expect(csr.children.length, 3);
  });

  // Talks to ZATCA's developer portal (fixed OTP 123345), so it needs internet.
  test('sandbox onboarding, compliance checks and reporting', () async {
    final api = ZatcaApi('sandbox');
    final creds = await onboard(api: api, info: info, seller: seller, otp: '123345', log: print, strict: true);
    final d = ZDoc(
      id: 'INV-1',
      uuid: uuidV4(),
      icv: 10,
      pih: firstPih,
      issued: DateTime.now(),
      lines: const [ZLine('Cement bag', 3, 4.35), ZLine('Tie wire', 1, 2)],
      rate: 15,
      buyer: 'Walk-in',
      payable: 17.31,
    );
    final s = signDoc(d, seller, creds.key, creds.cert);
    print(s.xml);
    final r = await api.report(creds.token, creds.secret, s.hash, s.uuid, s.xmlBase64);
    print('report → ${r.code} ${r.summary}');
    expect(r.errors, isEmpty);
    expect(r.warnings, isEmpty);

    // Prices entered with VAT: net prices, a discount, a service line and a
    // one-halala rounding difference to the printed total.
    final d2 = ZDoc(
      id: 'INV-2',
      uuid: uuidV4(),
      icv: 11,
      pih: s.hash,
      issued: DateTime.now(),
      lines: const [ZLine('Spacer blocks', 3, 3.04), ZLine('Service', 1, 0.87)],
      allowance: 0.87,
      rate: 15,
      payable: 10.50,
    );
    final s2 = signDoc(d2, seller, creds.key, creds.cert);
    final r2 = await api.report(creds.token, creds.secret, s2.hash, s2.uuid, s2.xmlBase64);
    print('report 2 → ${r2.code} ${r2.summary}');
    expect(r2.errors, isEmpty);
    expect(r2.warnings, isEmpty);

    // A progress payment to a company client, with a discount.
    final d3 = ZDoc(
      id: 'INV-3',
      uuid: uuidV4(),
      icv: 12,
      pih: s2.hash,
      issued: DateTime.now(),
      payment: '30',
      lines: const [ZLine('Progress payment 25%', 1, 100000), ZLine('Rebar 16 mm', 10, 100)],
      allowance: 1000,
      rate: 15,
      buyer: 'Al Noor Real Estate',
      payable: 115000,
    );
    final s3 = signDoc(d3, seller, creds.key, creds.cert);
    final r3 = await api.report(creds.token, creds.secret, s3.hash, s3.uuid, s3.xmlBase64);
    print('report 3 (progress payment) → ${r3.code} ${r3.summary}');
    expect(r3.errors, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
