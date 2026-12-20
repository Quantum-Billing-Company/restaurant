import 'dart:convert';

import 'package:http/http.dart' as http;

/// ZATCA Fatoora environments.
const zatcaEnvs = ['sandbox', 'simulation', 'production'];

String zatcaBase(String env) => switch (env) {
      'production' => 'https://gw-fatoora.zatca.gov.sa/e-invoicing/core',
      'simulation' => 'https://gw-fatoora.zatca.gov.sa/e-invoicing/simulation',
      _ => 'https://gw-fatoora.zatca.gov.sa/e-invoicing/developer-portal',
    };

class ZResult {
  final int code;
  final Map<String, dynamic> body;
  ZResult(this.code, this.body);

  bool get ok => code >= 200 && code < 300;

  /// The ZATCA status: REPORTED, NOT_REPORTED, PASS, ... or the HTTP code.
  String get status =>
      (body['reportingStatus'] ?? body['validationResults']?['status'] ?? body['dispositionMessage'] ?? '$code')
          .toString();

  List<String> _msgs(String k) => [
        for (final m in (body['validationResults']?[k] as List? ?? const []))
          '${m['code'] ?? ''}: ${m['message'] ?? ''}'
      ];
  List<String> get errors => [
        ..._msgs('errorMessages'),
        if (!ok && body['message'] != null) '${body['message']}',
        if (!ok && body['errors'] is List) ...(body['errors'] as List).map((e) => '$e'),
      ];
  List<String> get warnings => _msgs('warningMessages');

  String get summary => [status, ...errors, ...warnings].join('\n');
}

class ZatcaApi {
  final String env;
  final http.Client _c;
  ZatcaApi(this.env, [http.Client? client]) : _c = client ?? http.Client();

  Future<ZResult> _post(String path, Map<String, dynamic> body,
      {String? user, String? pass, Map<String, String> extra = const {}}) async {
    final headers = {
      'Accept': 'application/json',
      'Accept-Language': 'en',
      'Accept-Version': 'V2',
      'Content-Type': 'application/json',
      if (user != null) 'Authorization': 'Basic ${base64.encode(utf8.encode('$user:$pass'))}',
      ...extra,
    };
    final r = await _c
        .post(Uri.parse('${zatcaBase(env)}$path'), headers: headers, body: jsonEncode(body))
        .timeout(const Duration(seconds: 40));
    Map<String, dynamic> data;
    try {
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      data = j is Map<String, dynamic> ? j : {'message': '$j'};
    } catch (_) {
      data = {'message': r.body.isEmpty ? 'HTTP ${r.statusCode}' : r.body};
    }
    return ZResult(r.statusCode, data);
  }

  /// Step 1: a compliance certificate for the CSR, using the OTP from the Fatoora portal.
  Future<ZResult> complianceCsid(String csrPem, String otp) =>
      _post('/compliance', {'csr': base64.encode(utf8.encode(csrPem))}, extra: {'OTP': otp});

  /// Step 2: check sample documents with the compliance certificate.
  Future<ZResult> complianceCheck(String token, String secret, String hash, String uuid, String xmlB64) =>
      _post('/compliance/invoices', {'invoiceHash': hash, 'uuid': uuid, 'invoice': xmlB64},
          user: token, pass: secret);

  /// Step 3: the production certificate.
  Future<ZResult> productionCsid(String token, String secret, String requestId) =>
      _post('/production/csids', {'compliance_request_id': requestId}, user: token, pass: secret);

  /// Reports a simplified invoice or note (within 24 hours of issue).
  Future<ZResult> report(String token, String secret, String hash, String uuid, String xmlB64) =>
      _post('/invoices/reporting/single', {'invoiceHash': hash, 'uuid': uuid, 'invoice': xmlB64},
          user: token, pass: secret, extra: {'Clearance-Status': '0'});
}
