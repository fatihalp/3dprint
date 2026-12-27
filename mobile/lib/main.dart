import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

import 'models.dart';
import 'pairing_page.dart';
import 'printer_page.dart';
import 'relay.dart';
import 'theme.dart';

const _storage = FlutterSecureStorage();
const _pairingKey = 'pairing';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Pairing? pairing;
  try {
    pairing = Pairing.decode(await _storage.read(key: _pairingKey));
  } catch (_) {
    // Unreadable after a restore to another phone: pair again.
  }
  runApp(PrinterWatchApp(pairing: pairing));
}

class PrinterWatchApp extends StatefulWidget {
  const PrinterWatchApp({super.key, this.pairing});

  final Pairing? pairing;

  @override
  State<PrinterWatchApp> createState() => _PrinterWatchAppState();
}

class _PrinterWatchAppState extends State<PrinterWatchApp> {
  RelayConnection? _relay;
  bool _wasRejected = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // In the background the phone stops watching, so the Mac stops sending pictures.
    _lifecycle = AppLifecycleListener(onShow: () => _relay?.start(), onHide: () => _relay?.stop());
    if (widget.pairing != null) _open(widget.pairing!);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _relay?.dispose();
    super.dispose();
  }

  void _open(Pairing pairing) {
    final relay = RelayConnection(pairing);
    relay.addListener(() {
      if (relay.isRejected && identical(relay, _relay)) _unpair(wasRejected: true);
    });
    _relay = relay..start();
  }

  void _pair(Pairing pairing) {
    _storage.write(key: _pairingKey, value: pairing.encode()).ignore();
    setState(() => _open(pairing));
  }

  void _unpair({bool wasRejected = false}) {
    final relay = _relay;
    _storage.delete(key: _pairingKey).ignore();
    setState(() {
      _relay = null;
      _wasRejected = wasRejected;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => relay?.dispose());
  }

  @override
  Widget build(BuildContext context) {
    final relay = _relay;
    return MaterialApp(
      title: '3D Print',
      debugShowCheckedModeBanner: false,
      theme: appTheme(),
      home: relay == null ? PairingPage(onPaired: _pair, wasRejected: _wasRejected) : PrinterPage(relay: relay, onUnpair: _unpair),
    );
  }
}
