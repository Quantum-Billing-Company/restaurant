import 'dart:convert';

import 'api.dart';
import 'crypto.dart';
import 'xml.dart';

/// What onboarding produces: keep all of it secret.
class ZCreds {
  final String env, keyHex, token, secret;
  ZCreds(this.env, this.keyHex, this.token, this.secret);

  Map<String, String> toJson() => {'env': env, 'key': keyHex, 'token': token, 'secret': secret};
  factory ZCreds.fromJson(Map<String, dynamic> j) =>
      ZCreds(j['env'] as String, j['key'] as String, j['token'] as String, j['secret'] as String);
  String encode() => jsonEncode(toJson());

  ZKey get key => ZKey.fromHex(keyHex);
  ZCert get cert => ZCert.fromToken(token);
}

class ZatcaError implements Exception {
  final String message;
  ZatcaError(this.message);
  @override
  String toString() => message;
}

/// Runs the whole Fatoora onboarding for a simplified-invoice EGS unit:
/// key and CSR, compliance CSID, the three compliance documents, production CSID.
Future<ZCreds> onboard({
  required ZatcaApi api,
  required CsrInfo info,
  required ZSeller seller,
  required String otp,
  void Function(String)? log,
  bool strict = false,
}) async {
  void say(String s) => log?.call(s);
  final key = ZKey.generate();
  final csr = buildCsr(key, info, api.env);

  say('CSR → /compliance');
  final cc = await api.complianceCsid(csr, otp);
  if (!cc.ok) throw ZatcaError('Compliance CSID: ${cc.summary}');
  final cToken = cc.body['binarySecurityToken'] as String;
  final cSecret = cc.body['secret'] as String;
  final requestId = '${cc.body['requestID']}';
  final cCert = ZCert.fromToken(cToken);

  var pih = firstPih;
  var icv = 1;
  final now = DateTime.now();
  for (final type in ['388', '381', '383']) {
    final d = ZDoc(
      type: type,
      id: 'CMP-$type',
      uuid: uuidV4(),
      icv: icv++,
      pih: pih,
      issued: now,
      lines: const [ZLine('Item', 2, 10), ZLine('Service', 1, 5.5)],
      allowance: 1,
      rate: 15,
      refId: type == '388' ? null : 'CMP-388',
      reason: type == '388' ? null : 'Return of goods',
    );
    final s = signDoc(d, seller, key, cCert);
    final r = await api.complianceCheck(cToken, cSecret, s.hash, s.uuid, s.xmlBase64);
    say('$type → ${r.summary}');
    if (!r.ok || r.errors.isNotEmpty || (strict && r.warnings.isNotEmpty)) throw ZatcaError('Compliance $type: ${r.summary}');
    pih = s.hash;
  }

  say('→ /production/csids');
  final pc = await api.productionCsid(cToken, cSecret, requestId);
  if (!pc.ok) throw ZatcaError('Production CSID: ${pc.summary}');
  return ZCreds(api.env, key.hex, pc.body['binarySecurityToken'] as String, pc.body['secret'] as String);
}
