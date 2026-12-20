import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:pdf/widgets.dart' as pw show Barcode, BarcodeBar;

import '../app_state.dart';
import '../db.dart';
import '../device.dart';
import '../server/discovery.dart';
import '../server/protocol.dart';
import '../server/remote_db.dart';
import '../server/shop_server.dart';
import '../restaurant.dart';
import '../widgets.dart';
import 'home.dart';
import 'tables.dart';
import 'scanner.dart';

/// A QR code drawn on screen (for pairing devices).
class QrView extends StatelessWidget {
  const QrView(this.data, {super.key, this.size = 200});
  final String data;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        color: Colors.white,
        padding: const EdgeInsets.all(10),
        child: CustomPaint(size: Size.square(size), painter: _QrPainter(data)),
      );
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.data);
  final String data;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = Colors.black;
    for (final e in pw.Barcode.qrCode().make(data, width: size.width, height: size.height)) {
      if (e is pw.BarcodeBar && e.black) canvas.drawRect(Rect.fromLTWH(e.left, e.top, e.width + 0.3, e.height + 0.3), p);
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter old) => old.data != data;
}

/// Settings › Restaurant server: run the server on this PC or tablet (it
/// also serves the guests' QR menu), or connect this device to it.
class ServerScreen extends StatefulWidget {
  const ServerScreen({super.key});

  @override
  State<ServerScreen> createState() => _ServerScreenState();
}

class _ServerScreenState extends State<ServerScreen> {
  List<String> _ips = [];
  String _code = '';
  final _url = TextEditingController(text: Device.serverUrl.replaceFirst('http://', ''));
  final _pair = TextEditingController(text: Device.serverToken);
  final _port = TextEditingController(text: '${Device.port}');
  List<FoundServer>? _found;
  bool _busy = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _load();
    // The list of devices seen refreshes while the screen is open.
    _tick = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted && ShopServer.running) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final ips = await ShopServer.addresses();
    final code = Device.isClient ? '' : await ShopServer.code();
    if (mounted) {
      setState(() {
        _ips = ips;
        _code = code;
      });
    }
  }

  Future<void> _serve(bool on) async {
    setState(() => _busy = true);
    try {
      if (on) {
        final port = int.tryParse(_port.text.trim()) ?? Device.defaultPort;
        await Device.set('server_port', '$port');
        await ShopServer.start(port: port);
      } else {
        await ShopServer.stop();
      }
      await Device.set('serve', on ? '1' : '0');
    } catch (e) {
      if (mounted) toast(context, '${tr('server_failed')}: $e');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _find() async {
    setState(() {
      _busy = true;
      _found = null;
    });
    final f = await findServers();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _found = f;
    });
    if (f.isEmpty) toast(context, tr('no_servers_found'));
    if (f.length == 1) _url.text = f.first.url.replaceFirst('http://', '');
  }

  Future<void> _scan() async {
    final code = await scanBarcode(context);
    if (code == null) return;
    final p = parsePairing(code);
    if (p == null) {
      if (mounted) toast(context, tr('connect_failed'));
      return;
    }
    _url.text = p.$1.replaceFirst('http://', '');
    _pair.text = p.$2;
    await _connect();
  }

  Future<void> _connect() async {
    final url = normalizeServerUrl(_url.text, Device.defaultPort);
    final code = _pair.text.trim().toUpperCase();
    if (url.isEmpty || code.isEmpty) {
      toast(context, tr('required'));
      return;
    }
    setState(() => _busy = true);
    final c = ServerClient(url, code);
    try {
      await c.ping();
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        toast(context, '${tr('connect_failed')}: $e');
      }
      return;
    } finally {
      c.close();
    }
    if (ShopServer.running) await ShopServer.stop();
    await Device.set('serve', '0');
    await Device.set('server_url', url);
    await Device.set('server_token', code);
    await Device.set('mode', 'client');
    await _restart();
  }

  Future<void> _disconnect() async {
    if (!await confirm(context, tr('disconnect_confirm'))) return;
    await Device.set('mode', 'local');
    await _restart();
  }

  /// Opens the database again (local or on the server) and starts over.
  Future<void> _restart() async {
    try {
      await Db.reopen();
      await app.load();
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        toast(context, '${tr('connect_failed')}: $e');
      }
      await Device.set('mode', 'local');
      await Db.reopen();
      await app.load();
      return;
    }
    if (!mounted) return;
    toast(context, tr(Device.isClient ? 'connected' : 'saved'));
    Navigator.pushAndRemoveUntil(context, MaterialPageRoute(builder: (_) => const HomeScreen()), (_) => false);
  }

  Widget _head(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text(t, style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.bold)),
      );

  /// The guests' QR menu, served by the restaurant server.
  List<Widget> _guestMenu(int port) {
    final host = app.menuHost.isNotEmpty ? app.menuHost : (Device.isClient ? '' : '${_ips.firstOrNull ?? ''}:$port');
    final base = Device.isClient && app.menuHost.isEmpty ? Device.serverUrl : 'http://$host';
    return [
      _head(tr('qr_menu')),
      SwitchListTile(
        secondary: const Icon(Icons.qr_code_2_rounded),
        title: Text(tr('qr_menu_on')),
        subtitle: Text(tr('qr_menu_hint')),
        value: app.qrMenuOn,
        onChanged: (v) async {
          await app.set('qr_menu', v ? '1' : '0');
          setState(() {});
        },
      ),
      if (app.qrMenuOn) ...[
        SwitchListTile(
          secondary: const Icon(Icons.soup_kitchen_rounded),
          title: Text(tr('qr_auto')),
          subtitle: Text(tr(app.qrAutoAccept ? 'qr_auto_on' : 'qr_auto_off')),
          value: app.qrAutoAccept,
          onChanged: (v) async {
            await app.set('qr_auto', v ? '1' : '0');
            setState(() {});
          },
        ),
        SwitchListTile(
          secondary: const Icon(Icons.takeout_dining_rounded),
          title: Text(tr('qr_takeaway')),
          subtitle: Text(tr('qr_takeaway_hint')),
          value: app.qrTakeaway,
          onChanged: (v) async {
            await app.set('qr_takeaway', v ? '1' : '0');
            setState(() {});
          },
        ),
        if (!Device.isClient && _ips.length > 1)
          ListTile(
            leading: const Icon(Icons.lan_rounded),
            title: Text(tr('menu_address')),
            subtitle: Text(tr('menu_address_hint')),
            trailing: DropdownButton<String>(
              value: _ips.map((i) => '$i:$port').contains(app.menuHost) ? app.menuHost : '${_ips.first}:$port',
              items: [for (final i in _ips) DropdownMenuItem(value: '$i:$port', child: Text('$i:$port'))],
              onChanged: (v) async {
                await app.set('menu_host', v ?? '');
                await refreshMenuBase();
                setState(() {});
              },
            ),
          ),
        ListTile(
          leading: const Icon(Icons.open_in_browser_rounded),
          title: Text(tr('qr_menu_open')),
          subtitle: Text(takeawayLink(base)),
          onTap: () => launchUrl(Uri.parse(takeawayLink(base)), mode: LaunchMode.externalApplication),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: FilledButton.tonalIcon(
            onPressed: () async {
              final t = await Db.tables();
              if (mounted) await printTableCards(context, t);
            },
            icon: const Icon(Icons.print_rounded),
            label: Text(tr('print_table_qr')),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(tr('qr_wifi_hint'), style: TextStyle(color: Theme.of(context).colorScheme.outline)),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final serving = ShopServer.running;
    final port = ShopServer.port ?? Device.port;
    final ip = _ips.firstOrNull ?? '';
    return Scaffold(
      appBar: BlueBar(title: Text(tr('server'))),
      body: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
        if (Device.canServe && !Device.isClient) ...[
          _head(tr('server_run')),
          SwitchListTile(
            secondary: Icon(Icons.router_rounded, color: serving ? Colors.green.shade700 : null),
            title: Text(tr(serving ? 'server_running' : 'server_stopped')),
            subtitle: Text(tr('server_run_hint')),
            value: serving,
            onChanged: _busy ? null : _serve,
          ),
          if (!serving)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SizedBox(width: 160, child: NumField(controller: _port, label: tr('server_port'))),
            ),
          if (serving) ...[
            ListTile(
              leading: const Icon(Icons.lan_rounded),
              title: Text(tr('server_address')),
              subtitle: Text(_ips.isEmpty ? '-' : _ips.map((i) => '$i:$port').join('\n')),
            ),
            ListTile(
              leading: const Icon(Icons.key_rounded),
              title: Text(tr('server_code')),
              subtitle: SelectableText(_code, style: const TextStyle(fontSize: 22, letterSpacing: 3, fontWeight: FontWeight.bold)),
              trailing: TextButton(
                onPressed: () async {
                  if (!await confirm(context, tr('server_new_code_hint'))) return;
                  await ShopServer.stop();
                  final c = await ShopServer.newCode();
                  await ShopServer.start(port: port);
                  if (mounted) setState(() => _code = c);
                },
                child: Text(tr('server_new_code')),
              ),
            ),
            if (ip.isNotEmpty)
              Center(
                child: Column(children: [
                  QrView(pairingLink(ip, port, _code), size: 200),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(tr('server_scan_hint'), textAlign: TextAlign.center),
                  ),
                ]),
              ),
            ListTile(
              leading: const Icon(Icons.devices_rounded),
              title: Text(tr('server_devices')),
              subtitle: Text(ShopServer.clients.isEmpty
                  ? '-'
                  : ShopServer.clients.entries.map((e) => '${e.key}  ·  ${app.dateTime(e.value)}').join('\n')),
            ),
            ListTile(
              leading: const Icon(Icons.shield_outlined),
              subtitle: Text(tr('server_firewall')),
            ),
          ],
        ],
        if (serving || Device.isClient) ..._guestMenu(port),
        _head(tr('connect_server')),
        if (Device.isClient) ...[
          ListTile(
            leading: Icon(Icons.cloud_done_rounded, color: Colors.green.shade700),
            title: Text(tr('connected_to').replaceAll('{url}', Device.serverUrl)),
            subtitle: Text(app.storeName),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.print_rounded),
            title: Text(tr('print_on_server')),
            subtitle: Text(tr('print_on_server_hint')),
            value: Device.get('print_here') != '1',
            onChanged: (v) async {
              await Device.set('print_here', v ? '0' : '1');
              setState(() {});
            },
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _disconnect,
              icon: const Icon(Icons.link_off_rounded),
              label: Text(tr('disconnect')),
            ),
          ),
        ] else ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(tr('connect_server_hint'), style: TextStyle(color: cs.outline)),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(spacing: 8, runSpacing: 8, children: [
                if (hasCameraScan)
                  FilledButton.tonalIcon(
                    onPressed: _busy ? null : _scan,
                    icon: const Icon(Icons.qr_code_scanner_rounded),
                    label: Text(tr('scan_pairing')),
                  ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _find,
                  icon: const Icon(Icons.wifi_find_rounded),
                  label: Text(tr('find_servers')),
                ),
              ]),
              for (final f in _found ?? const <FoundServer>[])
                ListTile(
                  leading: const Icon(Icons.router_rounded),
                  title: Text(f.store.isEmpty ? f.url : f.store),
                  subtitle: Text(f.url),
                  onTap: () => setState(() => _url.text = f.url.replaceFirst('http://', '')),
                ),
              const SizedBox(height: 12),
              TextField(
                controller: _url,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(labelText: tr('server_url'), prefixIcon: const Icon(Icons.lan_rounded)),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _pair,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(labelText: tr('server_code'), prefixIcon: const Icon(Icons.key_rounded)),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _busy ? null : _connect,
                icon: _busy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.link_rounded),
                label: Text(tr('connect')),
              ),
            ]),
          ),
        ],
      ]),
    );
  }
}
