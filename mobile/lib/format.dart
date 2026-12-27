import 'package:material_ui/material_ui.dart';

import 'models.dart';
import 'theme.dart';

String clock(DateTime time) => '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

String duration(int seconds) {
  final hours = seconds ~/ 3600, minutes = seconds % 3600 ~/ 60;
  return hours > 0 ? '$hours sa $minutes dk' : '$minutes dk';
}

String degrees(int? value, int? target) => value == null
    ? '—'
    : (target ?? 0) > 0
    ? '$value / $target°'
    : '$value°';

String ago(DateTime time) {
  final minutes = DateTime.now().difference(time).inMinutes;
  if (minutes < 1) return 'az önce';
  return minutes < 60 ? '$minutes dk önce' : clock(time);
}

/// Headline and colour of the printer, for the badge on the camera.
(String, Color) describePrinter(PrinterState state) {
  final status = state.status;
  if (!state.isOnline || status == null) return ('Mac çevrimdışı', Tone.critical);
  if (status.phase != 'offline' && status.alerts.isNotEmpty) return ('${status.title} · uyarı var', Tone.critical);
  return switch (status.phase) {
    'printing' => (status.progress == null ? status.title : '${status.title} · %${status.progress}', Tone.positive),
    'idle' => (status.title, Tone.positive),
    'paused' => (status.title, Tone.warning),
    'offline' => ('Yazıcı bağlı değil', Tone.critical),
    _ => (status.title, Tone.info),
  };
}

/// Headline and colour of the AI watch, or null when there is nothing to say.
(String, Color)? describeAi(AiWatch ai) {
  if (ai.isOff) return null;
  final latest = ai.latest;
  if (latest == null) {
    if (ai.error != null) return ('Yapay zeka kontrol edemedi', Tone.warning);
    return switch (ai.state) {
      'waiting' => ('Yapay zeka ilk katmanı bekliyor', Tone.info),
      'checking' || 'watching' => ('İlk kontrol yapılıyor', Tone.info),
      _ => null,
    };
  }
  return switch (latest.verdict) {
    Verdict.ok => ('Sorun yok · ${ago(latest.at)}', Tone.positive),
    Verdict.problem when ai.isConfirmed => ('Sorun var · ${ago(latest.at)}', Tone.critical),
    Verdict.problem => ('Olası sorun · ${ago(latest.at)}', Tone.warning),
    Verdict.unclear => ('Görüntü değerlendirilemedi', Tone.neutral),
  };
}
