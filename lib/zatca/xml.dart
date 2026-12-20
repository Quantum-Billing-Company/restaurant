import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'crypto.dart';

/// base64 of SHA-256("0"): the "previous invoice hash" of the first invoice.
const firstPih = 'X+zrZv/IbzjZUnhsbWlsecLbwjndTpG0ZynXOif7V+k=';

class ZSeller {
  final String name, vat, crn, street, building, district, city, postal;
  const ZSeller({
    required this.name,
    required this.vat,
    required this.crn,
    required this.street,
    required this.building,
    required this.district,
    required this.city,
    required this.postal,
  });
}

class ZLine {
  final String name;
  final double qty;
  final double unitNet; // price before VAT
  const ZLine(this.name, this.qty, this.unitNet);
  double get net => _r2(qty * unitNet);
}

/// One simplified (B2C) tax document: invoice 388, credit note 381, debit note 383.
class ZDoc {
  final String type;
  final String id;
  final String uuid;
  final int icv;
  final String pih;
  final DateTime issued;
  final String payment; // UN/ECE 4461 code
  final List<ZLine> lines;
  final double allowance; // document discount before VAT
  final double rate; // VAT percent, e.g. 15
  final String? buyer;

  /// The buyer's national ID (scheme NAT), needed for a zero-rated
  /// healthcare invoice.
  final String? buyerId;

  /// VAT category: 'S' standard rate, or 'Z' zero-rated with an exemption
  /// reason (e.g. VATEX-SA-HEA, private healthcare to a citizen).
  final String category;
  final String? exemptCode;
  final String? exemptReason;
  final String? refId; // the invoice a note corrects
  final String? reason; // why a note was issued
  final double? payable; // the total the customer paid, when it differs by rounding

  ZDoc({
    this.type = '388',
    required this.id,
    required this.uuid,
    required this.icv,
    required this.pih,
    required this.issued,
    this.payment = '10',
    required this.lines,
    this.allowance = 0,
    required this.rate,
    this.buyer,
    this.buyerId,
    this.category = 'S',
    this.exemptCode,
    this.exemptReason,
    this.refId,
    this.reason,
    this.payable,
  });

  double get lineTotal => _r2(lines.fold(0.0, (a, l) => a + l.net));
  double get taxable => _r2(lineTotal - allowance);
  double get tax => _r2(taxable * rate / 100);
  double get totalWithTax => _r2(taxable + tax);
  double get rounding => payable == null ? 0 : _r2(payable! - totalWithTax);
  String get date => _date(issued);
  String get time => _time(issued);
}

double _r2(num v) => (v * 100).roundToDouble() / 100;
String _a(num v) => _r2(v).toStringAsFixed(2);
String _q(double v) {
  var s = v.toStringAsFixed(6);
  s = s.replaceFirst(RegExp(r'0+$'), '');
  return s.endsWith('.') ? s.substring(0, s.length - 1) : s;
}

String _2(int v) => v.toString().padLeft(2, '0');
String _date(DateTime d) => '${d.year}-${_2(d.month)}-${_2(d.day)}';
String _time(DateTime d) => '${_2(d.hour)}:${_2(d.minute)}:${_2(d.second)}';

String _esc(String s) =>
    s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('\r', '&#xD;');
String _escAttr(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('"', '&quot;')
    .replaceAll('\t', '&#x9;')
    .replaceAll('\n', '&#xA;')
    .replaceAll('\r', '&#xD;');

/// An element in canonical (C14N) form: sorted attributes, no self-closing tags.
String _e(String name, Object body, [Map<String, String> attrs = const {}]) {
  final keys = attrs.keys.toList()..sort();
  final a = keys.map((k) => ' $k="${_escAttr(attrs[k]!)}"').join();
  final inner = body is String ? _esc(body) : (body as List<String>).join();
  return '<$name$a>$inner</$name>';
}

const _sar = {'currencyID': 'SAR'};

/// The invoice without signature, QR and UBL extensions, written directly in
/// canonical form with no whitespace between elements. Its SHA-256 is the
/// invoice hash, and inserting the signature parts later changes nothing
/// that ZATCA's transforms keep.
String unsignedXml(ZDoc d, ZSeller s) {
  final rate = d.rate.toStringAsFixed(2);
  final cat = d.category;
  // The exemption reason goes only in the document's tax subtotal.
  List<String> taxCat(bool scheme, {bool reason = false}) => [
        scheme ? _e('cbc:ID', cat, {'schemeID': 'UN/ECE 5305', 'schemeAgencyID': '6'}) : _e('cbc:ID', cat),
        _e('cbc:Percent', rate),
        if (reason && cat != 'S' && d.exemptCode != null) _e('cbc:TaxExemptionReasonCode', d.exemptCode!),
        if (reason && cat != 'S' && d.exemptReason != null) _e('cbc:TaxExemptionReason', d.exemptReason!),
        _e('cac:TaxScheme', [
          scheme ? _e('cbc:ID', 'VAT', {'schemeID': 'UN/ECE 5153', 'schemeAgencyID': '6'}) : _e('cbc:ID', 'VAT')
        ]),
      ];
  final note = d.type != '388';
  final out = StringBuffer()
    ..write('<Invoice xmlns="urn:oasis:names:specification:ubl:schema:xsd:Invoice-2"'
        ' xmlns:cac="urn:oasis:names:specification:ubl:schema:xsd:CommonAggregateComponents-2"'
        ' xmlns:cbc="urn:oasis:names:specification:ubl:schema:xsd:CommonBasicComponents-2"'
        ' xmlns:ext="urn:oasis:names:specification:ubl:schema:xsd:CommonExtensionComponents-2">')
    ..write(_e('cbc:ProfileID', 'reporting:1.0'))
    ..write(_e('cbc:ID', d.id))
    ..write(_e('cbc:UUID', d.uuid))
    ..write(_e('cbc:IssueDate', d.date))
    ..write(_e('cbc:IssueTime', d.time))
    ..write(_e('cbc:InvoiceTypeCode', d.type, {'name': '0200000'}))
    ..write(_e('cbc:DocumentCurrencyCode', 'SAR'))
    ..write(_e('cbc:TaxCurrencyCode', 'SAR'));
  if (note) {
    out.write(_e('cac:BillingReference', [
      _e('cac:InvoiceDocumentReference', [_e('cbc:ID', d.refId ?? '')])
    ]));
  }
  out
    ..write(_e('cac:AdditionalDocumentReference', [_e('cbc:ID', 'ICV'), _e('cbc:UUID', '${d.icv}')]))
    ..write(_e('cac:AdditionalDocumentReference', [
      _e('cbc:ID', 'PIH'),
      _e('cac:Attachment', [
        _e('cbc:EmbeddedDocumentBinaryObject', d.pih, {'mimeCode': 'text/plain'})
      ]),
    ]))
    ..write(_e('cac:AccountingSupplierParty', [
      _e('cac:Party', [
        _e('cac:PartyIdentification', [_e('cbc:ID', s.crn, {'schemeID': 'CRN'})]),
        _e('cac:PostalAddress', [
          _e('cbc:StreetName', s.street),
          _e('cbc:BuildingNumber', s.building),
          _e('cbc:CitySubdivisionName', s.district),
          _e('cbc:CityName', s.city),
          _e('cbc:PostalZone', s.postal),
          _e('cac:Country', [_e('cbc:IdentificationCode', 'SA')]),
        ]),
        _e('cac:PartyTaxScheme', [
          _e('cbc:CompanyID', s.vat),
          _e('cac:TaxScheme', [_e('cbc:ID', 'VAT')]),
        ]),
        _e('cac:PartyLegalEntity', [_e('cbc:RegistrationName', s.name)]),
      ])
    ]))
    ..write(_e('cac:AccountingCustomerParty', [
      _e('cac:Party', [
        if ((d.buyerId ?? '').isNotEmpty) _e('cac:PartyIdentification', [_e('cbc:ID', d.buyerId!, {'schemeID': 'NAT'})]),
        if ((d.buyer ?? '').isNotEmpty) _e('cac:PartyLegalEntity', [_e('cbc:RegistrationName', d.buyer!)]),
      ])
    ]))
    ..write(_e('cac:Delivery', [_e('cbc:ActualDeliveryDate', d.date)]))
    ..write(_e('cac:PaymentMeans', [
      _e('cbc:PaymentMeansCode', d.payment),
      if (note) _e('cbc:InstructionNote', d.reason ?? 'Cancellation'),
    ]));
  if (d.allowance > 0) {
    out.write(_e('cac:AllowanceCharge', [
      _e('cbc:ChargeIndicator', 'false'),
      _e('cbc:AllowanceChargeReason', 'discount'),
      _e('cbc:Amount', _a(d.allowance), _sar),
      _e('cac:TaxCategory', taxCat(true)),
    ]));
  }
  out
    ..write(_e('cac:TaxTotal', [_e('cbc:TaxAmount', _a(d.tax), _sar)]))
    ..write(_e('cac:TaxTotal', [
      _e('cbc:TaxAmount', _a(d.tax), _sar),
      _e('cac:TaxSubtotal', [
        _e('cbc:TaxableAmount', _a(d.taxable), _sar),
        _e('cbc:TaxAmount', _a(d.tax), _sar),
        _e('cac:TaxCategory', taxCat(true, reason: true)),
      ]),
    ]))
    ..write(_e('cac:LegalMonetaryTotal', [
      _e('cbc:LineExtensionAmount', _a(d.lineTotal), _sar),
      _e('cbc:TaxExclusiveAmount', _a(d.taxable), _sar),
      _e('cbc:TaxInclusiveAmount', _a(d.totalWithTax), _sar),
      _e('cbc:AllowanceTotalAmount', _a(d.allowance), _sar),
      _e('cbc:PrepaidAmount', '0.00', _sar),
      if (d.rounding != 0) _e('cbc:PayableRoundingAmount', _a(d.rounding), _sar),
      _e('cbc:PayableAmount', _a(d.totalWithTax + d.rounding), _sar),
    ]));
  for (var k = 0; k < d.lines.length; k++) {
    final l = d.lines[k];
    final lineTax = _r2(l.net * d.rate / 100);
    out.write(_e('cac:InvoiceLine', [
      _e('cbc:ID', '${k + 1}'),
      _e('cbc:InvoicedQuantity', _q(l.qty), {'unitCode': 'PCE'}),
      _e('cbc:LineExtensionAmount', _a(l.net), _sar),
      _e('cac:TaxTotal', [
        _e('cbc:TaxAmount', _a(lineTax), _sar),
        _e('cbc:RoundingAmount', _a(l.net + lineTax), _sar),
      ]),
      _e('cac:Item', [
        _e('cbc:Name', l.name),
        _e('cac:ClassifiedTaxCategory', taxCat(false)),
      ]),
      _e('cac:Price', [_e('cbc:PriceAmount', _a(l.unitNet), _sar)]),
    ]));
  }
  out.write('</Invoice>');
  return out.toString();
}

/// A signed document ready to report, with the values the app keeps.
class Signed {
  final String xml, hash, qr, uuid;
  Signed(this.xml, this.hash, this.qr, this.uuid);
  String get xmlBase64 => base64.encode(utf8.encode(xml));
}

List<int> _tlv(int tag, List<int> v) => [tag, v.length, ...v];

Signed signDoc(ZDoc d, ZSeller s, ZKey key, ZCert cert, {DateTime? signingTime}) {
  final unsigned = unsignedXml(d, s);
  final hashBytes = sha256(utf8.encode(unsigned));
  final hash = base64.encode(hashBytes);
  final sig = base64.encode(key.sign(hashBytes));

  final qr = base64.encode([
    ..._tlv(1, utf8.encode(s.name)),
    ..._tlv(2, utf8.encode(s.vat)),
    ..._tlv(3, utf8.encode('${d.date}T${d.time}')),
    ..._tlv(4, utf8.encode(_a(d.totalWithTax + d.rounding))), // amount due (BT-115)
    ..._tlv(5, utf8.encode(_a(d.tax))),
    ..._tlv(6, utf8.encode(hash)),
    ..._tlv(7, utf8.encode(sig)),
    ..._tlv(8, cert.publicKeyInfo),
    ..._tlv(9, cert.signature),
  ]);

  final t = signingTime ?? DateTime.now();
  final ext = _signatureBlock(
      hash: hash, sig: sig, cert: cert, signingTime: '${_date(t)}T${_time(t)}');
  final qrNode = '<cac:AdditionalDocumentReference><cbc:ID>QR</cbc:ID><cac:Attachment>'
      '<cbc:EmbeddedDocumentBinaryObject mimeCode="text/plain">$qr</cbc:EmbeddedDocumentBinaryObject>'
      '</cac:Attachment></cac:AdditionalDocumentReference>'
      '<cac:Signature><cbc:ID>urn:oasis:names:specification:ubl:signature:Invoice</cbc:ID>'
      '<cbc:SignatureMethod>urn:oasis:names:specification:ubl:dsig:enveloped:xades</cbc:SignatureMethod>'
      '</cac:Signature>';
  final xml = '<?xml version="1.0" encoding="UTF-8"?>\n${unsigned.replaceFirst('<cbc:ProfileID>', '$ext<cbc:ProfileID>').replaceFirst('<cac:AccountingSupplierParty>', '$qrNode<cac:AccountingSupplierParty>')}';
  return Signed(xml, hash, qr, d.uuid);
}

/// xades:SignedProperties. ZATCA hashes the "hash" form (namespaces declared on
/// the root and on every ds: element); the invoice carries the plain form.
/// The whitespace inside must stay exactly as is.
String _signedProps(String signingTime, ZCert cert, {required bool forHash}) {
  final x = forHash ? ' xmlns:xades="http://uri.etsi.org/01903/v1.3.2#"' : '';
  final ds = forHash ? ' xmlns:ds="http://www.w3.org/2000/09/xmldsig#"' : '';
  return '<xades:SignedProperties$x Id="xadesSignedProperties">\n'
      '                                    <xades:SignedSignatureProperties>\n'
      '                                        <xades:SigningTime>$signingTime</xades:SigningTime>\n'
      '                                        <xades:SigningCertificate>\n'
      '                                            <xades:Cert>\n'
      '                                                <xades:CertDigest>\n'
      '                                                    <ds:DigestMethod$ds Algorithm="http://www.w3.org/2001/04/xmlenc#sha256"/>\n'
      '                                                    <ds:DigestValue$ds>${cert.hash}</ds:DigestValue>\n'
      '                                                </xades:CertDigest>\n'
      '                                                <xades:IssuerSerial>\n'
      '                                                    <ds:X509IssuerName$ds>${_esc(cert.issuer)}</ds:X509IssuerName>\n'
      '                                                    <ds:X509SerialNumber$ds>${cert.serial}</ds:X509SerialNumber>\n'
      '                                                </xades:IssuerSerial>\n'
      '                                            </xades:Cert>\n'
      '                                        </xades:SigningCertificate>\n'
      '                                    </xades:SignedSignatureProperties>\n'
      '                                </xades:SignedProperties>';
}

String _signatureBlock({required String hash, required String sig, required ZCert cert, required String signingTime}) {
  final propsHash = base64.encode(utf8.encode(
      sha256(utf8.encode(_signedProps(signingTime, cert, forHash: true)))
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join()));
  return '<ext:UBLExtensions><ext:UBLExtension>'
      '<ext:ExtensionURI>urn:oasis:names:specification:ubl:dsig:enveloped:xades</ext:ExtensionURI>'
      '<ext:ExtensionContent>'
      '<sig:UBLDocumentSignatures xmlns:sig="urn:oasis:names:specification:ubl:schema:xsd:CommonSignatureComponents-2"'
      ' xmlns:sac="urn:oasis:names:specification:ubl:schema:xsd:SignatureAggregateComponents-2"'
      ' xmlns:sbc="urn:oasis:names:specification:ubl:schema:xsd:SignatureBasicComponents-2">'
      '<sac:SignatureInformation>'
      '<cbc:ID>urn:oasis:names:specification:ubl:signature:1</cbc:ID>'
      '<sbc:ReferencedSignatureID>urn:oasis:names:specification:ubl:signature:Invoice</sbc:ReferencedSignatureID>'
      '<ds:Signature xmlns:ds="http://www.w3.org/2000/09/xmldsig#" Id="signature">'
      '<ds:SignedInfo>'
      '<ds:CanonicalizationMethod Algorithm="http://www.w3.org/2006/12/xml-c14n11"/>'
      '<ds:SignatureMethod Algorithm="http://www.w3.org/2001/04/xmldsig-more#ecdsa-sha256"/>'
      '<ds:Reference Id="invoiceSignedData" URI="">'
      '<ds:Transforms>'
      '<ds:Transform Algorithm="http://www.w3.org/TR/1999/REC-xpath-19991116">'
      '<ds:XPath>not(//ancestor-or-self::ext:UBLExtensions)</ds:XPath></ds:Transform>'
      '<ds:Transform Algorithm="http://www.w3.org/TR/1999/REC-xpath-19991116">'
      '<ds:XPath>not(//ancestor-or-self::cac:Signature)</ds:XPath></ds:Transform>'
      '<ds:Transform Algorithm="http://www.w3.org/TR/1999/REC-xpath-19991116">'
      "<ds:XPath>not(//ancestor-or-self::cac:AdditionalDocumentReference[cbc:ID='QR'])</ds:XPath></ds:Transform>"
      '<ds:Transform Algorithm="http://www.w3.org/2006/12/xml-c14n11"/>'
      '</ds:Transforms>'
      '<ds:DigestMethod Algorithm="http://www.w3.org/2001/04/xmlenc#sha256"/>'
      '<ds:DigestValue>$hash</ds:DigestValue>'
      '</ds:Reference>'
      '<ds:Reference Type="http://uri.etsi.org/01903#SignedProperties" URI="#xadesSignedProperties">'
      '<ds:DigestMethod Algorithm="http://www.w3.org/2001/04/xmlenc#sha256"/>'
      '<ds:DigestValue>$propsHash</ds:DigestValue>'
      '</ds:Reference>'
      '</ds:SignedInfo>'
      '<ds:SignatureValue>$sig</ds:SignatureValue>'
      '<ds:KeyInfo><ds:X509Data><ds:X509Certificate>${cert.b64}</ds:X509Certificate></ds:X509Data></ds:KeyInfo>'
      '<ds:Object>'
      '<xades:QualifyingProperties xmlns:xades="http://uri.etsi.org/01903/v1.3.2#" Target="signature">'
      '${_signedProps(signingTime, cert, forHash: false)}'
      '</xades:QualifyingProperties>'
      '</ds:Object>'
      '</ds:Signature>'
      '</sac:SignatureInformation>'
      '</sig:UBLDocumentSignatures>'
      '</ext:ExtensionContent>'
      '</ext:UBLExtension></ext:UBLExtensions>';
}

/// A random version-4 UUID.
String uuidV4() {
  final r = Uint8List.fromList(List.generate(16, (_) => _rand.nextInt(256)));
  r[6] = (r[6] & 0x0f) | 0x40;
  r[8] = (r[8] & 0x3f) | 0x80;
  final h = r.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

final _rand = math.Random.secure();
