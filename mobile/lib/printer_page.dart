import 'package:material_ui/material_ui.dart';

import 'camera_view.dart';
import 'format.dart';
import 'models.dart';
import 'relay.dart';
import 'theme.dart';

class PrinterPage extends StatelessWidget {
  const PrinterPage({super.key, required this.relay, required this.onUnpair});

  final RelayConnection relay;
  final VoidCallback onUnpair;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: relay,
    builder: (context, _) {
      // A phone held sideways shows the camera only.
      if (MediaQuery.orientationOf(context) == Orientation.landscape) {
        return Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(child: CameraView(relay: relay)),
        );
      }
      final state = relay.state;
      final status = state?.isOnline == true ? state?.status : null;
      return Scaffold(
        appBar: AppBar(
          title: Text(state?.name.isNotEmpty == true ? state!.name : '3D Print'),
          actions: [
            PopupMenuButton<void>(
              tooltip: 'Diğer',
              itemBuilder: (_) => [PopupMenuItem(onTap: () => _confirmUnpair(context), child: const Text('Bağlantıyı kaldır'))],
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: CameraView(relay: relay),
            ),
            if (relay.hasConnectionProblem)
              const _Notice(icon: Icons.cloud_off, tone: Tone.warning, title: 'Sunucuya ulaşılamıyor', message: 'Yeniden deneniyor. Gösterilen bilgiler eski olabilir.')
            else if (state != null && !state.isOnline)
              _Notice(
                icon: Icons.desktop_access_disabled,
                tone: Tone.critical,
                title: 'Mac çevrimdışı',
                message: '${state.seenAt == null ? 'Henüz veri gelmedi.' : 'Son veri: ${ago(state.seenAt!)}.'} Yazıcının yanındaki Mac açık olmalı ve 3D Print çalışmalı.',
              ),
            if (status != null) ...[
              for (final alert in status.alerts) _Notice(icon: Icons.warning_amber, tone: Tone.critical, title: 'Yazıcı uyarısı', message: alert),
              if (status.isActive) _JobPanel(status) else Panel(child: Text(status.phase == 'offline' ? 'Mac yazıcıya bağlı değil.' : 'Devam eden baskı yok.')),
              _AiPanel(status.ai),
              _TemperaturePanel(status),
            ],
          ],
        ),
      );
    },
  );

  Future<void> _confirmUnpair(BuildContext context) async {
    final isSure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Bağlantı kaldırılsın mı?'),
        content: const Text('Yeniden izlemek için Mac’teki kodu tekrar okutman gerekir.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Vazgeç')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Kaldır')),
        ],
      ),
    );
    if (isSure == true) onUnpair();
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.tone, required this.title, required this.message});

  final IconData icon;
  final Color tone;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) => Panel(
    outline: tone.withValues(alpha: 0.4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: tone, size: 20),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(message, style: const TextStyle(color: Tone.neutral)),
            ],
          ),
        ),
      ],
    ),
  );
}

class _JobPanel extends StatelessWidget {
  const _JobPanel(this.status);

  final PrinterStatus status;

  @override
  Widget build(BuildContext context) {
    final remaining = status.remaining ?? 0;
    final layers = status.layer == null
        ? '—'
        : (status.layers ?? 0) > 0
        ? '${status.layer} / ${status.layers}'
        : '${status.layer}';
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            status.file.isEmpty ? 'Geçerli baskı' : status.file,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(status.progress == null ? '—' : '%${status.progress}', style: Theme.of(context).textTheme.headlineMedium),
              if (remaining > 0) Text('${duration(remaining)} kaldı', style: const TextStyle(color: Tone.neutral)),
            ],
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: (status.progress ?? 0).clamp(0, 100) / 100, minHeight: 6, borderRadius: BorderRadius.circular(3)),
          const SizedBox(height: 16),
          Row(
            children: [
              _Metric('Katman', layers),
              _Metric('Geçen', status.elapsed == null ? '—' : duration(status.elapsed!)),
              _Metric('Bitiş', remaining > 0 ? clock(DateTime.now().add(Duration(seconds: remaining))) : '—'),
            ],
          ),
        ],
      ),
    );
  }
}

class _AiPanel extends StatelessWidget {
  const _AiPanel(this.ai);

  final AiWatch ai;

  @override
  Widget build(BuildContext context) {
    final headline = describeAi(ai);
    final latest = ai.latest;
    const quiet = TextStyle(color: Tone.neutral);
    return Panel(
      outline: latest?.verdict == Verdict.problem ? headline?.$2.withValues(alpha: 0.4) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome, size: 18, color: headline?.$2 ?? Tone.neutral),
              const SizedBox(width: 8),
              Expanded(
                child: Text(headline?.$1 ?? (ai.isOff ? 'Yapay zeka takibi kapalı' : 'Yapay zeka baskıyı bekliyor'), style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            ],
          ),
          if (ai.isOff)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('Mac’teki uygulamadan Gemini API anahtarını girerek aç.', style: quiet),
            ),
          if (latest != null && latest.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(latest.note)),
          if (ai.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(ai.error!, style: const TextStyle(color: Tone.warning)),
            ),
          if (ai.nextAt != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Sonraki kontrol: ${clock(ai.nextAt!)}', style: quiet),
            ),
          if (ai.checks.length > 1) ...[
            const Divider(height: 24),
            for (final check in ai.checks.skip(1))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Icon(
                      Icons.circle,
                      size: 8,
                      color: switch (check.verdict) {
                        Verdict.ok => Tone.positive,
                        Verdict.problem => Tone.warning,
                        Verdict.unclear => Tone.neutral,
                      },
                    ),
                    const SizedBox(width: 8),
                    Text(clock(check.at), style: quiet),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(check.note, maxLines: 1, overflow: TextOverflow.ellipsis, style: quiet),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _TemperaturePanel extends StatelessWidget {
  const _TemperaturePanel(this.status);

  final PrinterStatus status;

  @override
  Widget build(BuildContext context) => Panel(
    child: Row(children: [_Metric('Nozul', degrees(status.nozzle, status.nozzleTarget)), _Metric('Tabla', degrees(status.bed, status.bedTarget)), _Metric('Kabin', degrees(status.chamber, null))]),
  );
}

class _Metric extends StatelessWidget {
  const _Metric(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, fontFeatures: [FontFeature.tabularFigures()]),
        ),
        const SizedBox(height: 2),
        Text(label, style: const TextStyle(fontSize: 12, color: Tone.neutral)),
      ],
    ),
  );
}
