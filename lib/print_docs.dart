import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'app_state.dart';
import 'db.dart';
import 'models.dart';
import 'receipt.dart';
import 'screens/pdf_preview.dart';

/// A4 papers for customers: the statement of their orders and payments.
/// They use the print language from Settings, which can differ from the app's.

pw.Font? _lalezar;
Future<pw.Font> _titleFont(String lang) async => lang == 'ar'
    ? _lalezar ??= pw.Font.ttf(await rootBundle.load('assets/fonts/Lalezar-Regular.ttf'))
    : cairoFont();

const _accent = PdfColor.fromInt(0xFF1B5E3B);
const _line = PdfColor.fromInt(0xFFCFE3EE);
const _shade = PdfColor.fromInt(0xFFEEF7FB);
const _small = pw.TextStyle(fontSize: 9, color: PdfColors.grey700);
const _normal = pw.TextStyle(fontSize: 10.5);
const _bold = pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold);
const _head = pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white, wordSpacing: 1.8);

/// Everything a printout needs about who and when.
class PrintContext {
  final Party? client;
  final DateTime date;
  final String lang;
  PrintContext(this.client, this.date, {String? lang}) : lang = lang ?? app.printLang;

  String t(String key) => app.tIn(lang, key);
  bool get rtl => lang == 'ar';
}

pw.Widget _letterhead(PrintContext c, pw.Font title) {
  final logo = logoImage();
  final store = app.storeName.isEmpty ? c.t('app') : app.storeName;
  return pw.Column(children: [
    pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Expanded(
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text(store, style: pw.TextStyle(font: title, fontSize: 18, color: _accent)),
          if (app.storeNameAlt.isNotEmpty) pw.Text(app.storeNameAlt, style: _bold.copyWith(color: _accent)),
          if (app.storeAddress.isNotEmpty) pw.Text(app.storeAddress, style: _small),
          if (app.storePhone.isNotEmpty) pw.Text(app.storePhone, style: _small),
          if (app.taxNumber.isNotEmpty) pw.Text('${c.t('vat_number')}: ${app.taxNumber}', style: _small),
        ]),
      ),
      if (logo != null) pw.Image(logo, height: 70, width: 120, fit: pw.BoxFit.contain),
    ]),
    pw.SizedBox(height: 10),
    pw.Container(height: 2, color: _accent),
  ]);
}

pw.Widget _titleBand(String text, pw.Font title) => pw.Container(
      margin: const pw.EdgeInsets.symmetric(vertical: 10),
      padding: const pw.EdgeInsets.symmetric(vertical: 5),
      alignment: pw.Alignment.center,
      decoration: pw.BoxDecoration(color: _shade, borderRadius: pw.BorderRadius.circular(4)),
      child: pw.Text(text, style: pw.TextStyle(font: title, fontSize: 17, color: _accent)),
    );

pw.Widget _kv(String k, String v) => pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 3),
      child: pw.Row(mainAxisSize: pw.MainAxisSize.min, children: [
        pw.Text('$k: ', style: _small),
        pw.Flexible(child: pw.Text(v, style: _bold)),
      ]),
    );

/// The customer: who the paper is for.
pw.Widget _clientBox(PrintContext c, {String? number, List<(String, String)> extra = const []}) {
  final p = c.client;
  return pw.Container(
    padding: const pw.EdgeInsets.all(10),
    decoration: pw.BoxDecoration(border: pw.Border.all(color: _line), borderRadius: pw.BorderRadius.circular(4)),
    child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Expanded(
        flex: 3,
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          if (p != null) _kv(c.t('customer'), p.name),
          if ((p?.code ?? '').isNotEmpty) _kv(c.t('client_no'), p!.code!),
          if ((p?.contact ?? '').isNotEmpty) _kv(c.t('contact_person'), p!.contact!),
          if ((p?.vatNo ?? '').isNotEmpty) _kv(c.t('vat_number'), p!.vatNo!),
          if ((p?.phone ?? '').isNotEmpty) _kv(c.t('phone'), p!.phone!),
          if ((p?.address ?? '').isNotEmpty) _kv(c.t('address'), p!.address!),
        ]),
      ),
      pw.Expanded(
        flex: 2,
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          if (number != null) _kv(c.t('number'), number),
          _kv(c.t('date'), app.date(c.date)),
          for (final e in extra) _kv(e.$1, e.$2),
        ]),
      ),
    ]),
  );
}

pw.Widget _signatures(PrintContext c) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 36),
      child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.end, children: [
        pw.Container(
          width: 110,
          height: 70,
          alignment: pw.Alignment.center,
          decoration:
              pw.BoxDecoration(border: pw.Border.all(color: _line), borderRadius: pw.BorderRadius.circular(40)),
          child: pw.Text(c.t('stamp'), style: _small),
        ),
      ]),
    );

Future<Uint8List> _page(PrintContext c, String heading, List<pw.Widget> Function(pw.Font title) body,
    {String? number, List<(String, String)> extra = const [], pw.Widget? signatures}) async {
  final font = await cairoFont();
  final title = await _titleFont(c.lang);
  final doc = pw.Document(theme: pw.ThemeData.withFont(base: font, bold: font), title: heading);
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(36, 32, 36, 28),
    textDirection: c.rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
    header: (ctx) => ctx.pageNumber == 1
        ? pw.SizedBox()
        : pw.Text('${c.client?.name ?? ''}  •  $heading', style: _small),
    footer: (ctx) => pw.Container(
      padding: const pw.EdgeInsets.only(top: 6),
      decoration: const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(color: _line, width: 0.5))),
      child: pw.Row(children: [
        pw.Expanded(child: pw.Text(app.receiptFooter, style: _small)),
        pw.Text(c.t('page'), style: _small),
        pw.SizedBox(width: 4),
        pw.Text('${ctx.pageNumber} / ${ctx.pagesCount}', style: _small, textDirection: pw.TextDirection.ltr),
      ]),
    ),
    build: (_) => [
      _letterhead(c, title),
      _titleBand(heading, title),
      _clientBox(c, number: number, extra: extra),
      pw.SizedBox(height: 12),
      ...body(title),
      signatures ?? _signatures(c),
    ],
  ));
  return doc.save();
}

pw.Widget _cell(String text, {int flex = 2, pw.TextStyle? style, bool num = false}) => pw.Expanded(
      flex: flex,
      child: pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: pw.Text(text, style: style ?? _normal, textAlign: num ? pw.TextAlign.end : pw.TextAlign.start),
      ),
    );

pw.Widget _total(String k, String v, {bool strong = false}) => pw.Container(
      padding: pw.EdgeInsets.symmetric(horizontal: 8, vertical: strong ? 6 : 3),
      color: strong ? _accent : null,
      child: pw.Row(children: [
        pw.Expanded(child: pw.Text(k, style: strong ? _head.copyWith(fontSize: 11) : _normal)),
        pw.Text(v, style: strong ? _head.copyWith(fontSize: 11) : _normal),
      ]),
    );

/// A customer's statement: their orders, what was paid, and payments and
/// prepaid credit on account, with the balance.
Future<Uint8List> statementPdf(Party p) async {
  final c = PrintContext(p, DateTime.now());
  final rows = (await Db.partyLedger(p)).reversed.toList();
  final head = _head;
  return _page(
    c,
    c.t('customer_statement'),
    extra: [(c.t('balance'), app.money(p.balance))],
    signatures: _signatures(c),
    (title) => [
      pw.Container(
        color: _accent,
        child: pw.Row(children: [
          _cell(c.t('date'), flex: 3, style: head),
          _cell(c.t('description'), flex: 5, style: head),
          _cell(c.t('total'), flex: 3, style: head, num: true),
          _cell(c.t('paid'), flex: 3, style: head, num: true),
        ]),
      ),
      for (var i = 0; i < rows.length; i++)
        pw.Container(
          decoration: pw.BoxDecoration(
            color: i.isOdd ? _shade : null,
            border: const pw.Border(bottom: pw.BorderSide(color: _line, width: 0.5)),
          ),
          child: pw.Row(children: [
            _cell(app.date(DateTime.parse(rows[i]['date'] as String)), flex: 3),
            _cell(
                switch (rows[i]['type']) {
                  'sale' => '${c.t('order')} #${ticketOf(rows[i]['id'] as int)}',
                  'topup' => c.t('top_up'),
                  'bonus' => c.t('top_up_bonus'),
                  _ => c.t('payment'),
                },
                flex: 5),
            _cell(rows[i]['type'] == 'sale' ? app.money((rows[i]['amount'] as num).toDouble()) : '', flex: 3, num: true),
            _cell(
                app.money(((rows[i]['type'] == 'sale' ? rows[i]['paid'] : rows[i]['amount']) as num?)?.toDouble() ?? 0),
                flex: 3,
                num: true),
          ]),
        ),
      pw.SizedBox(height: 14),
      pw.Row(children: [
        pw.Expanded(child: pw.SizedBox()),
        pw.SizedBox(
          width: 230,
          child: _total(p.balance >= 0 ? c.t('client_owes') : c.t('credit_balance'), app.money(p.balance.abs()), strong: true),
        ),
      ]),
    ],
  );
}

/// Opens a customer's statement in the preview, to print or share.
Future<void> printStatement(Party p) async =>
    previewPdf(await statementPdf(p), 'statement-${p.code ?? p.id}', title: tr('customer_statement'));

/// Every paper opens in the preview first; print or share from there.
Future<void> printPdf(Uint8List bytes, String name, {String? title}) => previewPdf(bytes, name, title: title);

Future<void> sharePdf(Uint8List bytes, String name) => Printing.sharePdf(bytes: bytes, filename: '$name.pdf');
