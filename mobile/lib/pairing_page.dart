import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'models.dart';
import 'theme.dart';

class PairingPage extends StatefulWidget {
  const PairingPage({super.key, required this.onPaired, this.wasRejected = false});

  final void Function(Pairing) onPaired;
  final bool wasRejected;

  @override
  State<PairingPage> createState() => _PairingPageState();
}

class _PairingPageState extends State<PairingPage> {
  final _code = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _use(String text) {
    final pairing = Pairing.parse(text);
    if (pairing == null) {
      setState(() => _error = 'Bu bir 3D Print kodu değil.');
    } else {
      widget.onPaired(pairing);
    }
  }

  Future<void> _scan() async {
    final text = await Navigator.of(context).push(MaterialPageRoute<String>(builder: (_) => const _ScannerPage()));
    if (text != null && mounted) _use(text);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.qr_code_scanner, size: 56, color: Tone.info),
                const SizedBox(height: 16),
                Text('Yazıcıyı bağla', style: text.headlineSmall, textAlign: TextAlign.center),
                const SizedBox(height: 8),
                Text(
                  widget.wasRejected ? 'Bu telefonun erişimi kaldırılmış. Mac’teki yeni kodu okut.' : 'Mac’te 3D Print’i aç, … menüsünden “Telefon ve yapay zeka takibi”ni seç ve oradaki kodu okut.',
                  textAlign: TextAlign.center,
                  style: text.bodyMedium?.copyWith(color: widget.wasRejected ? Tone.warning : Tone.neutral),
                ),
                const SizedBox(height: 24),
                FilledButton.icon(onPressed: _scan, icon: const Icon(Icons.camera_alt_outlined), label: const Text('Kodu okut')),
                const SizedBox(height: 24),
                TextField(
                  controller: _code,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: 'ya da kodu yapıştır',
                    errorText: _error,
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(tooltip: 'Bağlan', icon: const Icon(Icons.arrow_forward), onPressed: () => _use(_code.text)),
                  ),
                  onSubmitted: _use,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ScannerPage extends StatefulWidget {
  const _ScannerPage();

  @override
  State<_ScannerPage> createState() => _ScannerPageState();
}

class _ScannerPageState extends State<_ScannerPage> {
  bool _isDone = false;

  void _detect(BarcodeCapture capture) {
    final text = capture.barcodes.map((code) => code.rawValue).nonNulls.firstOrNull;
    if (text == null || _isDone) return;
    _isDone = true;
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Mac’teki kodu okut')),
    body: MobileScanner(
      onDetect: _detect,
      errorBuilder: (_, _) => const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('Kamera açılamadı. Ayarlardan izin ver ya da kodu yapıştır.', textAlign: TextAlign.center),
        ),
      ),
    ),
  );
}
