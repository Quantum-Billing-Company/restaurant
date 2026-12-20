import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:mailer/mailer.dart' as m;
import 'package:mailer/smtp_server.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_state.dart';
import 'db.dart';
import 'models.dart';
import 'receipt.dart';
import 'restaurant.dart';
import 'save_file.dart';
import 'widgets.dart';

const _secure = FlutterSecureStorage();
const _smtpPasswordKey = 'smtp_password';

Future<String?> smtpPassword() => _secure.read(key: _smtpPasswordKey);
Future<void> setSmtpPassword(String v) => _secure.write(key: _smtpPasswordKey, value: v);

bool get _desktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

/// The PDF format last chosen for sending: 'a4' or 'receipt'.
bool get sendA4 => app.get('send_format', 'receipt') == 'a4';

Future<File> _invoiceFile(Sale s, bool a4) async {
  final f = File(p.join((await getTemporaryDirectory()).path, 'invoice-${s.id}${a4 ? '-a4' : ''}.pdf'));
  return f.writeAsBytes(a4 ? await invoiceA4Pdf(s) : await receiptPdf(s));
}

String invoiceSummary(Sale s) {
  final store = app.storeName.isEmpty ? tr('app') : app.storeName;
  return [
    '$store - ${tr('order')} #${s.ticket}',
    app.dateTime(s.date),
    orderPlace(s),
    '${tr('total')}: ${app.money(s.total)}',
    if (s.due > 0.004) '${tr('due')}: ${app.money(s.due)}',
    if (orderLink(s) != null && s.open) orderLink(s)!,
  ].join('\n');
}

/// Android share sheet with the PDF: WhatsApp, Gmail, Telegram, Drive, ...
/// On a computer the PDF is saved where the user chooses, then opened.
Future<void> shareInvoice(Sale s, {bool? a4}) async {
  final f = await _invoiceFile(s, a4 ?? sendA4);
  if (_desktop) {
    final target = await saveBytesAs(p.basename(f.path), await f.readAsBytes());
    if (target != null) await launchUrl(Uri.file(target));
    return;
  }
  await SharePlus.instance.share(ShareParams(
    files: [XFile(f.path, mimeType: 'application/pdf')],
    text: invoiceSummary(s),
    subject: '${tr('invoice')} #${s.id}',
  ));
}

/// Digits only, with the country's dialling code when the number is local.
String waNumber(String phone) {
  var d = phone.replaceAll(RegExp(r'[^0-9+]'), '');
  if (d.startsWith('+')) return d.substring(1);
  if (d.startsWith('00')) return d.substring(2);
  const codes = {'SA': '966', 'EG': '20', 'AE': '971', 'KW': '965', 'QA': '974', 'BH': '973', 'OM': '968',
    'JO': '962', 'YE': '967', 'IQ': '964', 'MA': '212', 'DZ': '213', 'TN': '216', 'US': '1', 'GB': '44',
    'ES': '34', 'FR': '33', 'IT': '39', 'CN': '86'};
  final cc = codes[app.country];
  if (cc != null && d.startsWith('0')) d = cc + d.substring(1);
  return d;
}

/// Opens the customer's WhatsApp chat with the invoice summary as text.
Future<bool> whatsappText(String phone, Sale s) => whatsapp(phone, invoiceSummary(s));

/// Opens a WhatsApp chat with [phone], [text] ready to send.
Future<bool> whatsapp(String phone, String text) => launchUrl(
      Uri.parse('https://wa.me/${waNumber(phone)}?text=${Uri.encodeComponent(text)}'),
      mode: LaunchMode.externalApplication,
    );

bool get smtpConfigured => app.get('smtp_host').isNotEmpty && app.get('smtp_user').isNotEmpty;

/// Sends [file] by SMTP using the settings; throws on failure.
Future<void> smtpSend({required String to, required String subject, required String body, File? file}) async {
  final host = app.get('smtp_host');
  final port = int.tryParse(app.get('smtp_port')) ?? 465;
  final user = app.get('smtp_user');
  final pass = await smtpPassword() ?? '';
  final security = app.get('smtp_security', 'ssl');
  final server = SmtpServer(
    host,
    port: port,
    ssl: security == 'ssl',
    allowInsecure: security == 'none',
    username: user,
    password: pass,
  );
  final from = app.get('smtp_from_name', app.storeName);
  final msg = m.Message()
    ..from = m.Address(user, from.isEmpty ? null : from)
    ..recipients.add(to)
    ..subject = subject
    ..text = body;
  if (file != null) msg.attachments = [m.FileAttachment(file, contentType: 'application/pdf')];
  await m.send(msg, server, timeout: const Duration(seconds: 30));
}

/// Bottom sheet with every way to send an invoice.
Future<void> showSendSheet(BuildContext context, Sale s) async {
  final customer = s.partyId == null ? null : await Db.party(s.partyId!);
  if (!context.mounted) return;
  final phone = customer?.phone ?? '';
  final email = customer?.email ?? '';
  await showModalBottomSheet(
    context: context,
    builder: (ctx) => SafeArea(
      child: StatefulBuilder(builder: (ctx, setSheet) => Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(children: [
            Expanded(child: Text(tr('pdf_format'))),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, icon: const Icon(Icons.receipt_long_rounded), label: Text(tr('receipt_pdf'))),
                ButtonSegment(value: true, icon: const Icon(Icons.description_rounded), label: Text(tr('a4_invoice'))),
              ],
              selected: {sendA4},
              showSelectedIcon: false,
              onSelectionChanged: (v) async {
                await app.set('send_format', v.first ? 'a4' : 'receipt');
                setSheet(() {});
              },
            ),
          ]),
        ),
        ListTile(
          leading: Icon(_desktop ? Icons.save_alt_rounded : Icons.share_rounded),
          title: Text(tr(_desktop ? 'save_pdf' : 'send_pdf')),
          subtitle: _desktop ? null : Text(tr('send_pdf_hint')),
          onTap: () {
            Navigator.pop(ctx);
            shareInvoice(s);
          },
        ),
        ListTile(
          leading: const Icon(Icons.chat_rounded, color: Color(0xFF25D366)),
          title: Text(tr('whatsapp_chat')),
          subtitle: Text(phone.isEmpty ? tr('no_phone') : phone),
          enabled: phone.isNotEmpty,
          onTap: () {
            Navigator.pop(ctx);
            whatsappText(phone, s);
          },
        ),
        ListTile(
          leading: const Icon(Icons.alternate_email_rounded),
          title: Text(tr('email_smtp')),
          subtitle: Text(!smtpConfigured ? tr('smtp_not_set') : (email.isEmpty ? tr('no_email') : email)),
          enabled: smtpConfigured,
          onTap: () async {
            Navigator.pop(ctx);
            final to = await askEmail(context, email);
            if (to == null || !context.mounted) return;
            toast(context, tr('sending'));
            try {
              await smtpSend(
                to: to,
                subject: '${app.storeName.isEmpty ? tr('app') : app.storeName} - ${tr('invoice')} #${s.id}',
                body: invoiceSummary(s),
                file: await _invoiceFile(s, sendA4),
              );
              if (context.mounted) toast(context, tr('sent'));
            } catch (e) {
              if (context.mounted) toast(context, '${tr('send_failed')}: $e');
            }
          },
        ),
      ])),
    ),
  );
}

Future<String?> askEmail(BuildContext context, String initial) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('email')),
      content: TextField(controller: c, autofocus: true, keyboardType: TextInputType.emailAddress),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('cancel'))),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, c.text.trim().contains('@') ? c.text.trim() : null),
          child: Text(tr('send')),
        ),
      ],
    ),
  );
}
