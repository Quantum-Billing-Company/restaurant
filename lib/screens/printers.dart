import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:printing/printing.dart';

import '../app_state.dart';
import '../device.dart';
import '../escpos.dart';
import '../models.dart';
import '../receipt.dart';
import '../widgets.dart';

/// Settings › Printers: the receipt printer at the till (printer 1) and the
/// kitchen printer (printer 2). Each is a network printer (ESC/POS, raw TCP
/// on port 9100), a printer installed on this computer (USB or Bluetooth,
/// printed without a dialog), or the print dialog. They belong to this
/// device: a waiter's phone usually prints on the restaurant server's.
class PrinterScreen extends StatefulWidget {
  const PrinterScreen({super.key, required this.printer});

  /// 1: receipts, bills and counter tickets; 2: kitchen tickets.
  final int printer;

  @override
  State<PrinterScreen> createState() => _PrinterScreenState();
}

class _PrinterScreenState extends State<PrinterScreen> {
  bool get kitchen => widget.printer == 2;
  String get _p => kitchen ? 'kitchen' : 'printer';
  late String _kind = kitchen ? app.kitchenKind : app.printerKind;
  late final _host = TextEditingController(text: kitchen ? app.kitchenHost : app.printerHost);
  late final _port = TextEditingController(text: '${kitchen ? app.kitchenPort : app.printerPort}');
  late String _name = kitchen ? app.kitchenName : app.printerName;
  late String _paper = kitchen ? app.kitchenPaper : app.paperSize;
  List<Printer>? _system;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _list();
  }

  Future<void> _list() async {
    try {
      final info = await Printing.info();
      if (!info.canListPrinters) {
        if (mounted) setState(() => _system = const []);
        return;
      }
      final l = await Printing.listPrinters();
      if (mounted) setState(() => _system = l.where((p) => p.isAvailable).toList());
    } catch (_) {
      if (mounted) setState(() => _system = const []);
    }
  }

  Future<void> _save() async {
    await app.set('${_p}_kind', _kind);
    await app.set('${_p}_host', _host.text.trim());
    await app.set('${_p}_port', '${int.tryParse(_port.text.trim()) ?? 9100}');
    await app.set('${_p}_name', _name);
    await app.set(kitchen ? 'kitchen_paper' : 'paper', _paper);
  }

  Future<void> _test() async {
    setState(() => _busy = true);
    await _save();
    try {
      if (_kind == 'network') {
        await EscPos.test(_host.text.trim(), int.tryParse(_port.text.trim()) ?? 9100);
      } else {
        final demo = Sale(date: DateTime.now(), subtotal: 0, total: 0, paid: 0, id: 0, type: 'takeaway', guestName: tr('test_print'));
        final bytes = await kitchenTicketPdf(demo, [
          SaleItem(name: tr('test_print'), qty: 1, price: 0, cost: 0, station: kitchen ? 'kitchen' : 'counter', note: tr('app')),
        ], station: kitchen ? 'kitchen' : 'counter');
        await printOn(widget.printer, bytes, 'test', format: _paper == '58' ? PdfPageFormat.roll57 : PdfPageFormat.roll80);
      }
      if (mounted) toast(context, tr('printed'));
    } catch (e) {
      if (mounted) toast(context, '${tr('print_failed')}: $e');
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final kinds = ['network', 'system', 'dialog', if (kitchen) 'none'];
    final papers = kitchen ? {'80': '80 mm', '58': '58 mm'} : {'80': '80 mm', '58': '58 mm', 'a4': 'A4'};
    return PopScope(
      onPopInvokedWithResult: (_, __) => _save(),
      child: Scaffold(
        appBar: BlueBar(title: Text(tr(kitchen ? 'printer_kitchen' : 'printer_receipt'))),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Text(tr(kitchen ? 'printer_kitchen_hint' : 'printer_receipt_hint'), style: TextStyle(color: cs.outline)),
          const SizedBox(height: 16),
          for (final k in kinds)
            RadioListTile<String>(
              value: k,
              groupValue: _kind,
              onChanged: (v) => setState(() => _kind = v ?? _kind),
              title: Text(tr('pk_$k')),
              subtitle: Text(tr(k == 'none' ? 'pk_none_hint' : 'pk_${k}_hint')),
            ),
          if (_kind == 'network') ...[
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _host,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(labelText: tr('printer_ip'), hintText: '192.168.1.50', prefixIcon: const Icon(Icons.lan_rounded)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(child: NumField(controller: _port, label: tr('port'))),
            ]),
          ],
          if (_kind == 'system') ...[
            const SizedBox(height: 8),
            if (_system == null)
              const Center(child: CircularProgressIndicator())
            else if (_system!.isEmpty)
              Text(tr('no_system_printers'), style: TextStyle(color: cs.error))
            else
              DropdownButtonFormField<String>(
                initialValue: _system!.any((p) => p.name == _name) ? _name : null,
                decoration: InputDecoration(labelText: tr('system_printer'), prefixIcon: const Icon(Icons.print_rounded)),
                items: [for (final p in _system!) DropdownMenuItem(value: p.name, child: Text(p.name, overflow: TextOverflow.ellipsis))],
                onChanged: (v) => setState(() => _name = v ?? _name),
              ),
          ],
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: papers.containsKey(_paper) ? _paper : '80',
            decoration: InputDecoration(labelText: tr('paper'), prefixIcon: const Icon(Icons.receipt_rounded)),
            items: [for (final e in papers.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => _paper = v ?? _paper),
          ),
          const SizedBox(height: 20),
          if (_kind != 'none')
            OutlinedButton.icon(
              onPressed: _busy ? null : _test,
              icon: const Icon(Icons.print_rounded),
              label: Text(tr('test_print')),
            ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: () async {
              await _save();
              if (context.mounted) Navigator.pop(context);
            },
            icon: const Icon(Icons.check_rounded),
            label: Text(tr('save')),
          ),
          if (Device.isClient)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(tr(Device.printsOnServer ? 'printing_on_server' : 'printing_here'), style: TextStyle(color: cs.outline)),
            ),
        ]),
      ),
    );
  }
}

/// How printer [n] is set, in a few words.
String printerSummary(int n) {
  final kind = n == 2 ? app.kitchenKind : app.printerKind;
  return switch (kind) {
    'network' => '${tr('pk_network')} · ${n == 2 ? app.kitchenHost : app.printerHost}',
    'system' => '${tr('pk_system')} · ${n == 2 ? app.kitchenName : app.printerName}',
    'none' => tr('pk_none'),
    _ => tr('pk_dialog'),
  };
}
