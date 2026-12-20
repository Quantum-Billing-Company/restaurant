import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as c;
import 'package:pointycastle/export.dart';

import 'der.dart';

final _curve = ECCurve_secp256k1();

/// The EGS unit's secp256k1 key pair, as ZATCA requires.
class ZKey {
  final BigInt d;
  ZKey(this.d);

  factory ZKey.generate() {
    final r = Random.secure();
    while (true) {
      var d = BigInt.zero;
      for (var i = 0; i < 32; i++) {
        d = (d << 8) | BigInt.from(r.nextInt(256));
      }
      if (d > BigInt.zero && d < _curve.n) return ZKey(d);
    }
  }

  factory ZKey.fromHex(String hex) => ZKey(BigInt.parse(hex, radix: 16));
  String get hex => d.toRadixString(16);

  /// Uncompressed public point (04 || X || Y).
  Uint8List get publicPoint => (_curve.G * d)!.getEncoded(false);

  List<int> get publicKeyInfo => Der.seq([
        Der.seq([Der.oid('1.2.840.10045.2.1'), Der.oid('1.3.132.0.10')]),
        Der.bits(publicPoint),
      ]);

  /// ECDSA over SHA-256 of [message], DER encoded (as phpseclib and OpenSSL do).
  Uint8List sign(List<int> message) {
    final s = ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64))
      ..init(true, PrivateKeyParameter<ECPrivateKey>(ECPrivateKey(d, _curve)));
    final sig = s.generateSignature(Uint8List.fromList(message)) as ECSignature;
    return Uint8List.fromList(Der.seq([Der.integer(sig.r), Der.integer(sig.s)]));
  }
}

/// What goes into the CSR, per the ZATCA onboarding guide.
class CsrInfo {
  final String vatNumber; // 15 digits, starts and ends with 3
  final String orgName;
  final String branch; // organisational unit
  final String commonName;
  final String egsSerial; // 1-solution|2-model|3-serial
  final String address;
  final String category;
  final String invoiceTypes; // 0100 = simplified only
  CsrInfo({
    required this.vatNumber,
    required this.orgName,
    required this.branch,
    required this.commonName,
    required this.egsSerial,
    required this.address,
    required this.category,
    this.invoiceTypes = '0100',
  });
}

/// Certificate template name for each ZATCA environment.
String csrTemplate(String env) => switch (env) {
      'production' => 'ZATCA-Code-Signing',
      'simulation' => 'PREZATCA-Code-Signing',
      _ => 'TSTZATCA-Code-Signing',
    };

/// A PKCS#10 request in PEM form.
String buildCsr(ZKey key, CsrInfo i, String env) {
  List<int> rdn(String oid, List<int> value) => Der.set([
        Der.seq([Der.oid(oid), value])
      ]);
  final subject = Der.seq([
    rdn('2.5.4.6', Der.printable('SA')),
    rdn('2.5.4.11', Der.utf8Str(i.branch)),
    rdn('2.5.4.10', Der.utf8Str(i.orgName)),
    rdn('2.5.4.3', Der.utf8Str(i.commonName)),
  ]);
  final dirName = Der.seq([
    rdn('2.5.4.4', Der.utf8Str(i.egsSerial)), // SN
    rdn('0.9.2342.19200300.100.1.1', Der.utf8Str(i.vatNumber)), // UID
    rdn('2.5.4.12', Der.utf8Str(i.invoiceTypes)), // title
    rdn('2.5.4.26', Der.utf8Str(i.address)), // registeredAddress
    rdn('2.5.4.15', Der.utf8Str(i.category)), // businessCategory
  ]);
  final extensions = Der.seq([
    Der.seq([Der.oid('1.3.6.1.4.1.311.20.2'), Der.octets(Der.printable(csrTemplate(env)))]),
    Der.seq([
      Der.oid('2.5.29.17'),
      Der.octets(Der.seq([Der.ctx(4, dirName)])),
    ]),
  ]);
  final info = Der.seq([
    Der.integer(BigInt.zero),
    subject,
    key.publicKeyInfo,
    Der.ctx(0, Der.seq([
      Der.oid('1.2.840.113549.1.9.14'),
      Der.set([extensions]),
    ])),
  ]);
  final csr = Der.seq([
    info,
    Der.seq([Der.oid('1.2.840.10045.4.3.2')]),
    Der.bits(key.sign(info)),
  ]);
  final b64 = base64.encode(csr);
  final lines = [for (var k = 0; k < b64.length; k += 64) b64.substring(k, min(k + 64, b64.length))];
  return '-----BEGIN CERTIFICATE REQUEST-----\n${lines.join('\n')}\n-----END CERTIFICATE REQUEST-----\n';
}

/// The parts of a ZATCA-issued certificate that the signature and QR need.
class ZCert {
  /// The certificate as one base64 line, as ZATCA's binarySecurityToken decodes to.
  final String b64;
  late final String issuer;
  late final String serial;
  late final Uint8List publicKeyInfo;
  late final Uint8List signature;

  ZCert(String body) : b64 = body.replaceAll(RegExp(r'-----[A-Z ]+-----|\s'), '') {
    final cert = DerNode.parse(Uint8List.fromList(base64.decode(b64)));
    final parts = cert.children;
    final tbs = parts[0].children;
    var k = tbs[0].tag == 0xa0 ? 1 : 0;
    serial = tbs[k].bigInt.toString();
    final iss = tbs[k + 2];
    publicKeyInfo = Uint8List.fromList(tbs[k + 5].raw);
    signature = Uint8List.fromList(parts[2].content.sublist(1));
    const names = {
      '2.5.4.3': 'CN',
      '0.9.2342.19200300.100.1.25': 'DC',
      '2.5.4.10': 'O',
      '2.5.4.11': 'OU',
      '2.5.4.6': 'C',
      '2.5.4.7': 'L',
      '2.5.4.8': 'ST',
    };
    final rdns = [
      for (final set in iss.children)
        for (final atv in set.children)
          '${names[atv.children[0].oid] ?? atv.children[0].oid}=${atv.children[1].text}'
    ];
    issuer = rdns.reversed.join(', ');
  }

  /// From the API's binarySecurityToken (base64 of the base64 certificate).
  factory ZCert.fromToken(String token) => ZCert(utf8.decode(base64.decode(token)));

  /// The digest ZATCA expects in xades:CertDigest: base64 of the hex SHA-256
  /// of the base64 certificate text (the behaviour that ZATCA accepts).
  String get hash => base64.encode(utf8.encode(c.sha256.convert(utf8.encode(b64)).toString()));
}

Uint8List sha256(List<int> b) => Uint8List.fromList(c.sha256.convert(b).bytes);
