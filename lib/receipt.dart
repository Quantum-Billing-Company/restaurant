import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:intl/intl.dart' show DateFormat;
import 'package:printing/printing.dart';

import 'app_state.dart';
import 'strings.dart';
import 'db.dart';
import 'models.dart';
import 'screens/pdf_preview.dart';
import 'device.dart';
import 'escpos.dart';
import 'restaurant.dart';
import 'server/remote_db.dart';
import 'zatca.dart';

pw.Font? _font;

Future<pw.Font> cairoFont() async => _font ??= pw.Font.ttf(await rootBundle.load('assets/fonts/Cairo.ttf'));

pw.Font? _titleFont;

/// Lalezar for Arabic headings, Cairo otherwise.
Future<pw.Font> _title() async => app.lang == 'ar'
    ? _titleFont ??= pw.Font.ttf(await rootBundle.load('assets/fonts/Lalezar-Regular.ttf'))
    : cairoFont();

PdfPageFormat _format() {
  switch (app.paperSize) {
    case '58':
      return PdfPageFormat.roll57;
    case 'a4':
      return PdfPageFormat.a4;
    default:
      return PdfPageFormat.roll80;
  }
}

pw.MemoryImage? logoImage() {
  if (app.logo.isEmpty) return null;
  try {
    return pw.MemoryImage(base64.decode(app.logo));
  } catch (_) {
    return null;
  }
}

/// A deduction: "- $ 1.00" left to right; "-1.00 ر.س" in Arabic, where a
/// separate minus sign ends up on the wrong side of the amount.
String _minus(double v) => app.rtl ? app.money(-v) : '- ${app.money(v)}';

/// The ticket number as a barcode: scanning it opens the order.
String orderCode(int? id) => 'ORD${id ?? 0}';

/// A line's description: the item and the kitchen note.
String itemText(SaleItem it) => it.name + ((it.note ?? '').isEmpty ? '' : ' (${it.note})');

/// Builds the guest's bill or receipt as a PDF sized for the chosen paper.
/// Before the bill is final it prints as the bill to check ("not a tax
/// invoice"); after, as the receipt with the ZATCA QR code. [copies] prints
/// it again for the restaurant, marked as such.
Future<Uint8List> receiptPdf(Sale s, {int copies = 1}) async {
  if (app.paperSize == 'a4') return invoiceA4Pdf(s);
  final font = await cairoFont();
  final title = await _title();
  final fmt = _format();
  final dir = app.rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr;
  const small = pw.TextStyle(fontSize: 8);
  final bold = pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold);
  final doc = pw.Document(theme: pw.ThemeData.withFont(base: font, bold: font));
  final logo = logoImage();
  final finalBill = s.billed;
  // Phase 2: the QR signed when the bill was paid; otherwise Phase 1.
  final signed = s.id == null || !app.zatcaEnabled || !finalBill ? null : await Db.zatcaDoc(s.id!, '388');
  final qr = !finalBill
      ? null
      : signed?['qr'] as String? ??
          (app.zatcaEnabled ? zatcaQr(seller: app.storeName, vatNumber: app.taxNumber, sale: s) : null);
  // The guest's own link: the order's progress and its bill on their phone.
  final link = s.voided ? null : orderLink(s);

  pw.Widget row(String k, String v, {pw.TextStyle? st}) => pw.Row(children: [
        pw.Expanded(child: pw.Text(k, style: st ?? small)),
        pw.Text(v, style: st ?? small),
      ]);

  for (var copy = 0; copy < copies; copy++) {
    doc.addPage(pw.Page(
      pageFormat: fmt.copyWith(marginLeft: 6, marginRight: 6, marginTop: 8, marginBottom: 8),
      textDirection: dir,
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        if (logo != null)
          pw.Center(
            child: pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 4),
              child: pw.Image(logo, height: 48, fit: pw.BoxFit.contain),
            ),
          ),
        pw.Text(app.storeName.isEmpty ? tr('app') : app.storeName,
            textAlign: pw.TextAlign.center, style: pw.TextStyle(font: title, fontSize: 14)),
        if (app.storeAddress.isNotEmpty) pw.Text(app.storeAddress, textAlign: pw.TextAlign.center, style: small),
        if (app.storePhone.isNotEmpty) pw.Text(app.storePhone, textAlign: pw.TextAlign.center, style: small),
        if (app.taxNumber.isNotEmpty)
          pw.Text('${tr('tax_number')}: ${app.taxNumber}', textAlign: pw.TextAlign.center, style: small),
        if (finalBill && app.zatcaEnabled)
          pw.Text(tr('simplified_tax_invoice'), textAlign: pw.TextAlign.center, style: bold),
        if (!finalBill) ...[
          pw.Text(tr('the_bill'), textAlign: pw.TextAlign.center, style: bold),
          pw.Text(tr('not_tax_invoice'), textAlign: pw.TextAlign.center, style: small),
        ],
        if (copies > 1)
          pw.Text(tr(copy == 0 ? 'customer_copy' : 'shop_copy'), textAlign: pw.TextAlign.center, style: small),
        pw.SizedBox(height: 4),
        // The order number, big: a takeaway guest shows it to collect.
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(vertical: 3),
          decoration: pw.BoxDecoration(border: pw.Border.all(width: 1.2), borderRadius: pw.BorderRadius.circular(4)),
          child: pw.Column(children: [
            pw.Text(orderPlace(s), style: bold),
            pw.Text('#${s.ticket}', style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold)),
          ]),
        ),
        pw.SizedBox(height: 4),
        row(app.dateTime(s.date), typeName(s.type)),
        if (s.partyName != null) row(tr('customer'), s.partyName!, st: bold),
        if ((s.partyPhone ?? '').isNotEmpty) row(tr('phone'), s.partyPhone!),
        if (s.delivery && (s.address ?? '').isNotEmpty) row(tr('address'), s.address!),
        if (s.staffName != null && app.multiStaff) row(tr('served_by'), s.staffName!),
        if (s.voided) pw.Text(tr('voided'), textAlign: pw.TextAlign.center, style: bold),
        pw.Divider(thickness: 0.5),
        for (final it in s.items) ...[
          pw.Text(itemText(it), style: bold),
          row('${app.number(it.qty)} × ${app.money(it.price)}', app.money(it.total)),
        ],
        pw.Divider(thickness: 0.5),
        row(tr('subtotal'), app.money(s.subtotal)),
        if (s.discount > 0) row(tr('discount'), _minus(s.discount)),
        if (s.service > 0) row(tr('service'), app.money(s.service)),
        if (s.tax > 0) row(tr('tax'), app.money(s.tax)),
        row(tr('total'), app.money(s.total), st: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
        if (s.paid > 0) row('${tr('paid')} (${tr(s.method)})', app.money(s.paid)),
        if (s.due > 0.004) row(tr(s.billed ? 'on_account' : 'due'), app.money(s.due), st: bold),
        if ((s.note ?? '').isNotEmpty) ...[pw.SizedBox(height: 4), pw.Text(s.note!, style: small)],
        if (app.receiptFooter.isNotEmpty) ...[
          pw.SizedBox(height: 8),
          pw.Text(app.receiptFooter, textAlign: pw.TextAlign.center, style: small),
        ],
        pw.SizedBox(height: 6),
        pw.BarcodeWidget(barcode: pw.Barcode.code128(), data: orderCode(s.id), height: 26, drawText: false),
        if (qr != null) ...[
          pw.SizedBox(height: 6),
          pw.Center(
            child: pw.BarcodeWidget(
              barcode: pw.Barcode.qrCode(),
              data: qr,
              // The signed Phase 2 code holds much more data: print it larger.
              width: signed != null ? 130 : 90,
              height: signed != null ? 130 : 90,
            ),
          ),
        ],
        if (link != null && !s.dineIn && s.open) ...[
          pw.SizedBox(height: 6),
          pw.Text(tr('scan_to_follow'), textAlign: pw.TextAlign.center, style: small),
          pw.Center(child: pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: link, width: 70, height: 70)),
        ],
      ]),
    ));
  }
  return doc.save();
}

PdfPageFormat _kitchenFormat() => app.kitchenPaper == '58' ? PdfPageFormat.roll57 : PdfPageFormat.roll80;

/// The ticket of one round for the kitchen or the counter: the order
/// number and where it goes, big; each item with its quantity and note.
/// [cancel] prints the lines taken off the order, so they aren't made.
Future<Uint8List> kitchenTicketPdf(Sale s, List<SaleItem> items, {String station = 'kitchen', bool cancel = false}) async {
  final font = await cairoFont();
  final lang = app.printLang;
  String t(String k) => app.tIn(lang, k);
  final dir = S.rtl.contains(lang) ? pw.TextDirection.rtl : pw.TextDirection.ltr;
  final fmt = (station == 'kitchen' ? _kitchenFormat() : _format() == PdfPageFormat.a4 ? PdfPageFormat.roll80 : _format())
      .copyWith(marginLeft: 6, marginRight: 6, marginTop: 6, marginBottom: 10);
  final doc = pw.Document(theme: pw.ThemeData.withFont(base: font, bold: font));
  final round = items.isEmpty ? 0 : items.first.round;
  final when = items.isEmpty || items.first.sentAt == null ? DateTime.now() : items.first.sentAt!;
  const big = pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold);
  doc.addPage(pw.Page(
    pageFormat: fmt,
    textDirection: dir,
    build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
      pw.Container(
        color: cancel ? PdfColors.black : null,
        padding: const pw.EdgeInsets.symmetric(vertical: 2),
        child: pw.Text(t(cancel ? 'ticket_cancel' : 'station_$station'),
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: cancel ? PdfColors.white : null)),
      ),
      pw.Text(orderPlace(s, t: t), textAlign: pw.TextAlign.center, style: big),
      pw.Row(children: [
        pw.Text('#${s.ticket}', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
        pw.Spacer(),
        if (round > 1) pw.Text('${t('round')} $round  ', style: const pw.TextStyle(fontSize: 10)),
        pw.Text(DateFormat('HH:mm', 'en').format(when), style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
      ]),
      if (s.staffName != null && app.multiStaff) pw.Text(s.staffName!, style: const pw.TextStyle(fontSize: 9)),
      if (s.source == 'qr') pw.Text(t('qr_order'), style: const pw.TextStyle(fontSize: 9)),
      pw.Divider(thickness: 1.2),
      for (final it in items) ...[
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.SizedBox(
            width: 34,
            child: pw.Text('${app.number(it.qty)}×', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
          ),
          pw.Expanded(
            child: pw.Text(it.name,
                style: pw.TextStyle(
                    fontSize: 15,
                    fontWeight: pw.FontWeight.bold,
                    decoration: cancel ? pw.TextDecoration.lineThrough : null)),
          ),
        ]),
        if ((it.note ?? '').isNotEmpty)
          pw.Padding(
            padding: const pw.EdgeInsetsDirectional.only(start: 34, bottom: 2),
            child: pw.Text('» ${it.note}', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
          ),
        pw.SizedBox(height: 3),
      ],
      pw.Divider(thickness: 1.2),
      if ((s.note ?? '').isNotEmpty) pw.Text(s.note!, style: const pw.TextStyle(fontSize: 11)),
    ]),
  ));
  return doc.save();
}

/// A4 sheets of table cards, six to a page: the table's name and its QR
/// code, which guests scan to see the menu and order. [takeaway] adds the
/// counter's card for takeaway orders.
Future<Uint8List> tableCardsPdf(List<DiningTable> tables, String base, {bool takeaway = false}) async {
  final font = await cairoFont();
  final title = await _title();
  final logo = logoImage();
  final store = app.storeName.isEmpty ? tr('app') : app.storeName;
  final cards = <(String, String)>[
    for (final t in tables) (t.name, tableLink(base, t)),
    if (takeaway) (tr('type_takeaway'), takeawayLink(base)),
  ];
  const brand = PdfColor.fromInt(0xFF1B7F4B);
  final doc = pw.Document(theme: pw.ThemeData.withFont(base: font, bold: font));
  pw.Widget card((String, String) c) => pw.Container(
        margin: const pw.EdgeInsets.all(6),
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: brand, width: 2),
          borderRadius: pw.BorderRadius.circular(12),
        ),
        child: pw.Column(children: [
          if (logo != null) pw.Image(logo, height: 34, fit: pw.BoxFit.contain),
          pw.Text(store, style: pw.TextStyle(font: title, fontSize: 14, color: brand), textAlign: pw.TextAlign.center),
          pw.SizedBox(height: 4),
          pw.Text(c.$1, style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold), textAlign: pw.TextAlign.center),
          pw.SizedBox(height: 6),
          pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: c.$2, width: 130, height: 130, drawText: false),
          pw.SizedBox(height: 6),
          pw.Text(tr('scan_to_order'), style: const pw.TextStyle(fontSize: 11), textAlign: pw.TextAlign.center),
          pw.Text(tr('scan_wifi'), style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700), textAlign: pw.TextAlign.center),
        ]),
      );
  for (var i = 0; i < cards.length; i += 6) {
    final page = cards.sublist(i, i + 6 > cards.length ? cards.length : i + 6);
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(24),
      textDirection: app.rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
      build: (_) => pw.GridView(crossAxisCount: 2, childAspectRatio: 1.18, children: [for (final c in page) card(c)]),
    ));
  }
  return doc.save();
}

/// The full invoice on an A4 page, whatever the receipt paper: store and
/// customer details, an items table, totals and the ZATCA QR code.
Future<Uint8List> invoiceA4Pdf(Sale s) async {
  final font = await cairoFont();
  final title = await _title();
  final logo = logoImage();
  final customer = s.partyId == null ? null : await Db.party(s.partyId!);
  final signed = s.id == null || !app.zatcaEnabled || !s.billed ? null : await Db.zatcaDoc(s.id!, '388');
  final qr = !s.billed
      ? null
      : signed?['qr'] as String? ??
          (app.zatcaEnabled ? zatcaQr(seller: app.storeName, vatNumber: app.taxNumber, sale: s) : null);
  final heading = !s.billed
      ? tr('the_bill')
      : app.zatcaEnabled
          ? tr('simplified_tax_invoice')
          : (s.tax > 0 ? tr('tax_invoice') : tr('invoice'));

  const accent = PdfColor.fromInt(0xFF1B5E3B);
  const line = PdfColor.fromInt(0xFFD5DCE4);
  const shade = PdfColor.fromInt(0xFFF3F6F9);
  const small = pw.TextStyle(fontSize: 9, color: PdfColors.grey700);
  const normal = pw.TextStyle(fontSize: 10);
  const bold = pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold);
  // Wider word gaps: Arabic words such as "سعر الوحدة" otherwise run together.
  const head = pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white, wordSpacing: 1.8);

  pw.Widget cell(String text, {int flex = 2, pw.TextStyle? style, bool num = false}) => pw.Expanded(
        flex: flex,
        child: pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
          child: pw.Text(text, style: style ?? normal, textAlign: num ? pw.TextAlign.end : pw.TextAlign.start),
        ),
      );

  pw.Widget itemRow(List<String> c, {pw.TextStyle? style, PdfColor? color}) => pw.Container(
        decoration: pw.BoxDecoration(
          color: color,
          border: const pw.Border(bottom: pw.BorderSide(color: line, width: 0.5)),
        ),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          cell(c[0], flex: 1, style: style),
          cell(c[1], flex: 8, style: style),
          cell(c[2], flex: 2, style: style, num: true),
          cell(c[3], flex: 3, style: style, num: true),
          cell(c[4], flex: 3, style: style, num: true),
        ]),
      );

  pw.Widget total(String k, String v, {bool strong = false}) => pw.Container(
        padding: pw.EdgeInsets.symmetric(horizontal: 8, vertical: strong ? 6 : 3),
        color: strong ? accent : null,
        child: pw.Row(children: [
          pw.Expanded(child: pw.Text(k, style: strong ? head.copyWith(fontSize: 11, wordSpacing: 1) : normal)),
          pw.Text(v, style: strong ? head.copyWith(fontSize: 11, wordSpacing: 1) : normal),
        ]),
      );

  pw.Widget info(String k, String v) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 2),
        child: pw.Row(mainAxisSize: pw.MainAxisSize.min, children: [
          pw.Text('$k: ', style: small),
          pw.Text(v, style: bold),
        ]),
      );

  final store = app.storeName.isEmpty ? tr('app') : app.storeName;
  final doc = pw.Document(theme: pw.ThemeData.withFont(base: font, bold: font), title: '$heading ${s.id}');
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(36, 36, 36, 30),
    textDirection: app.rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
    footer: (ctx) => pw.Container(
      padding: const pw.EdgeInsets.only(top: 6),
      decoration: const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(color: line, width: 0.5))),
      child: pw.Row(children: [
        pw.Expanded(child: pw.Text(app.receiptFooter, style: small)),
        // Word and numbers apart: mixed in one Arabic text, the spaces collapse.
        pw.Text(tr('page'), style: small),
        pw.SizedBox(width: 4),
        pw.Text('${ctx.pageNumber} / ${ctx.pagesCount}', style: small, textDirection: pw.TextDirection.ltr),
      ]),
    ),
    build: (_) => [
      // Store on one side, the invoice title and number on the other, and
      // the logo centred between them.
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Expanded(
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(store, style: pw.TextStyle(font: title, fontSize: 20, color: accent)),
            if (app.storeNameAlt.isNotEmpty) pw.Text(app.storeNameAlt, style: bold.copyWith(color: accent)),
            if (app.storeAddress.isNotEmpty) pw.Text(app.storeAddress, style: small),
            if (app.storePhone.isNotEmpty) pw.Text(app.storePhone, style: small),
            if (app.taxNumber.isNotEmpty) pw.Text('${tr('tax_number')}: ${app.taxNumber}', style: small),
          ]),
        ),
        if (logo != null)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 12),
            child: pw.Image(logo, height: 80, width: 140, fit: pw.BoxFit.contain),
          )
        else
          pw.SizedBox(width: 20),
        pw.Expanded(
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
            pw.Text(heading, style: pw.TextStyle(font: title, fontSize: 22, color: accent)),
            pw.SizedBox(height: 6),
            info(tr('invoice'), '#${s.id}'),
            info(tr('date'), app.dateTime(s.date)),
            info(tr('method'), tr(s.method)),
            info(tr('order_type'), orderPlace(s)),
            if (s.staffName != null && app.multiStaff) info(tr('served_by'), s.staffName!),
            if (s.voided)
              pw.Container(
                margin: const pw.EdgeInsets.only(top: 6),
                padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.red, width: 1.5)),
                child: pw.Text(tr('voided'), style: pw.TextStyle(fontSize: 14, color: PdfColors.red)),
              ),
          ]),
        ),
      ]),
      pw.SizedBox(height: 14),
      pw.Container(height: 2, color: accent),
      pw.SizedBox(height: 12),
      // Bill to.
      pw.Container(
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(color: shade, borderRadius: pw.BorderRadius.circular(4)),
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text(tr('bill_to'), style: small),
          pw.Text(customer?.name ?? s.partyName ?? tr('walk_in'), style: bold.copyWith(fontSize: 12)),
          if ((customer?.vatNo ?? '').isNotEmpty) pw.Text('${tr('vat_number')}: ${customer!.vatNo}', style: normal),
          if ((customer?.crNo ?? '').isNotEmpty) pw.Text('${tr('cr_no')}: ${customer!.crNo}', style: normal),
          if ((customer?.contact ?? '').isNotEmpty)
            pw.Text('${tr('contact_person')}: ${customer!.contact}', style: normal),
          if ((customer?.phone ?? '').isNotEmpty) pw.Text('${tr('phone')}: ${customer!.phone}', style: normal),
          if ((customer?.email ?? '').isNotEmpty) pw.Text('${tr('email')}: ${customer!.email}', style: normal),
          if ((customer?.address ?? '').isNotEmpty) pw.Text('${tr('address')}: ${customer!.address}', style: normal),
        ]),
      ),
      pw.SizedBox(height: 14),
      // Items: rows of a Row, since pw.Table does not follow right-to-left.
      itemRow(['#', tr('description'), tr('qty'), tr('unit_price'), tr('total')], style: head, color: accent),
      for (var i = 0; i < s.items.length; i++)
        itemRow([
          '${i + 1}',
          itemText(s.items[i]),
          app.number(s.items[i].qty),
          app.money(s.items[i].price),
          app.money(s.items[i].total),
        ], color: i.isOdd ? shade : null),
      pw.SizedBox(height: 14),
      // Note and QR on one side, totals on the other.
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Expanded(
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            if ((s.note ?? '').isNotEmpty) ...[
              pw.Text(tr('note'), style: small),
              pw.Text(s.note!, style: normal),
              pw.SizedBox(height: 10),
            ],
            if (qr != null)
              pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: qr, width: 120, height: 120)
            else
              pw.BarcodeWidget(
                  barcode: pw.Barcode.code128(), data: orderCode(s.id), width: 140, height: 32, drawText: false),
          ]),
        ),
        pw.SizedBox(width: 20),
        pw.SizedBox(
          width: 230,
          child: pw.Column(children: [
            total(tr('subtotal'), app.money(s.subtotal)),
            if (s.discount > 0) total(tr('discount'), _minus(s.discount)),
            if (s.service > 0) total(tr('service'), app.money(s.service)),
            if (s.tax > 0)
              total(app.taxRate > 0 ? '${tr('tax')} (${app.number(app.taxRate)}%)' : tr('tax'), app.money(s.tax)),
            pw.SizedBox(height: 4),
            total(tr('total'), app.money(s.total), strong: true),
            pw.SizedBox(height: 4),
            total('${tr('paid')} (${tr(s.method)})', app.money(s.paid)),
            if (s.due > 0.004) total(tr(s.billed ? 'on_account' : 'due'), app.money(s.due)),
          ]),
        ),
      ]),
    ],
  ));
  return doc.save();
}

Future<void> printInvoiceA4(Sale s) async {
  await previewPdf(await invoiceA4Pdf(s), 'invoice-${s.id}', title: '${tr('invoice')} #${s.id}');
}

/// Shares a generic A4 report.
/// Opens a generic A4 report in the preview, to print or share.
Future<void> sharePdfReport(String title, List<(String, List<(String, String)>)> sections) async {
  await previewPdf(await reportPdf(title, sections), 'report', title: title);
}

/// A generic A4 report: a title and sections of (label, value) rows.
Future<Uint8List> reportPdf(String title, List<(String, List<(String, String)>)> sections) async {
  final font = await cairoFont();
  final titleFont = await _title();
  final doc = pw.Document(theme: pw.ThemeData.withFont(base: font, bold: font));
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    textDirection: app.rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
    header: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Text(app.storeName.isEmpty ? tr('app') : app.storeName,
          style: pw.TextStyle(font: titleFont, fontSize: 18)),
      pw.Text(title, style: const pw.TextStyle(fontSize: 12)),
      pw.SizedBox(height: 8),
    ]),
    build: (_) => [
      for (final s in sections) ...[
        pw.Container(
          color: PdfColors.blue50,
          padding: const pw.EdgeInsets.all(4),
          child: pw.Text(s.$1, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
        ),
        for (final r in s.$2)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 2, horizontal: 4),
            child: pw.Row(children: [pw.Expanded(child: pw.Text(r.$1)), pw.Text(r.$2)]),
          ),
        pw.SizedBox(height: 10),
      ],
    ],
  ));
  return doc.save();
}

/// Opens the bill or receipt in the preview; [direct] sends it straight to
/// the receipt printer (printer 1). A device connected to the restaurant
/// server prints on the server's printer.
Future<void> printReceipt(Sale s, {bool direct = false}) async {
  if (direct && Device.printsOnServer && s.id != null) {
    if (await _onServer({'what': 'receipt', 'sale': s.id})) return;
  }
  final copies = direct && s.billed ? app.printCopies : 1;
  final bytes = await receiptPdf(s, copies: copies);
  if (direct) {
    await printOn(1, bytes, 'order-${s.id}',
        format: _format(), drawer: s.billed && s.method == 'cash' && s.paid > 0);
    return;
  }
  await previewPdf(bytes, 'order-${s.id}', title: '${tr(s.billed ? 'receipt' : 'the_bill')} #${s.ticket}', format: _format());
}

/// Prints a round's tickets: the kitchen's lines on the kitchen printer
/// (printer 2, or printer 1 when there is none), the counter's lines on the
/// receipt printer. [cancel]: lines taken off after they were sent.
Future<void> printRound(Sale s, List<SaleItem> items, {bool cancel = false}) async {
  final cooked = items.where((i) => i.cooked).toList();
  if (cooked.isEmpty || !app.printTickets) return;
  if (Device.printsOnServer && s.id != null) {
    final sent = await _onServer({
      'what': 'round',
      'sale': s.id,
      'cancel': cancel,
      'items': [for (final i in cooked) i.toMap()],
    });
    if (sent) return;
  }
  for (final station in ['kitchen', 'counter']) {
    final lines = cooked.where((i) => i.station == station).toList();
    if (lines.isEmpty) continue;
    final bytes = await kitchenTicketPdf(s, lines, station: station, cancel: cancel);
    final printer = station == 'kitchen' && app.kitchenKind != 'none' ? 2 : 1;
    await printOn(printer, bytes, 'ticket-${s.id}-$station',
        format: printer == 2 ? _kitchenFormat() : (_format() == PdfPageFormat.a4 ? PdfPageFormat.roll80 : _format()));
  }
}

/// Asks the restaurant server to print [job] on its printers. False when
/// this device is not connected (then it prints here).
Future<bool> _onServer(Map<String, Object?> job) async {
  final db = await Db.db;
  if (db is! RemoteDatabase) return false;
  await db.client.call('print', job, timeout: const Duration(seconds: 40));
  return true;
}

/// Sends [bytes] to printer 1 (the receipt printer) or 2 (the kitchen):
/// a network printer (ESC/POS), a printer installed on this computer
/// without a dialog, or the print dialog.
Future<void> printOn(int printer, Uint8List bytes, String name,
    {required PdfPageFormat format, bool drawer = false}) async {
  final kitchen = printer == 2;
  final kind = kitchen ? app.kitchenKind : app.printerKind;
  final paper = kitchen ? app.kitchenPaper : app.paperSize;
  if (kind == 'network' && paper != 'a4') {
    await EscPos.printPdf(bytes,
        host: kitchen ? app.kitchenHost : app.printerHost,
        port: kitchen ? app.kitchenPort : app.printerPort,
        dots: paper == '58' ? 384 : 576,
        openDrawer: drawer && app.get('cash_drawer') == '1');
    return;
  }
  if (kind == 'system') {
    final want = kitchen ? app.kitchenName : app.printerName;
    try {
      final list = await Printing.listPrinters();
      final p = list.where((x) => x.name == want || x.url == want).firstOrNull;
      if (p != null) {
        await Printing.directPrintPdf(printer: p, onLayout: (_) async => bytes, name: name, format: format);
        return;
      }
    } catch (_) {
      // This platform can't list printers: ask with the dialog instead.
    }
  }
  await Printing.layoutPdf(onLayout: (_) async => bytes, name: name, format: format);
}

Future<void> shareReceipt(Sale s) async {
  await Printing.sharePdf(bytes: await receiptPdf(s), filename: 'order-${s.id}.pdf');
}
