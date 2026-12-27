import 'dart:convert';

/// What the QR code on the Mac holds: `printerwatch://pair?url=…&token=…`.
class Pairing {
  const Pairing(this.server, this.token);

  final Uri server;
  final String token;

  static Pairing? parse(String text) {
    try {
      final code = Uri.parse(text.trim());
      if (!code.isScheme('printerwatch') || code.host != 'pair') return null;
      final server = Uri.parse(code.queryParameters['url'] ?? '');
      final token = code.queryParameters['token'] ?? '';
      if (!server.isScheme('https') && !server.isScheme('http')) return null;
      return server.host.isEmpty || token.isEmpty ? null : Pairing(server, token);
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  String encode() => jsonEncode({'url': '$server', 'token': token});

  static Pairing? decode(String? text) {
    if (text == null) return null;
    final json = jsonDecode(text) as Map<String, dynamic>;
    return Pairing(Uri.parse(json['url'] as String), json['token'] as String);
  }

  Uri api(String path) => server.replace(path: '${server.path}/api/$path');
}

class SocketInfo {
  SocketInfo.fromJson(Map<String, dynamic> json, Uri server) : channel = json['channel'] as String, uri = _uri(json, server);

  final String channel;
  final Uri uri;

  static Uri _uri(Map<String, dynamic> json, Uri server) {
    final custom = json['url'] as String?;
    final base = custom == null || custom.isEmpty ? server.replace(scheme: server.isScheme('https') ? 'wss' : 'ws') : Uri.parse(custom);
    return base.replace(path: '${base.path}/app/${json['key']}', queryParameters: {'protocol': '7', 'client': 'printer-watch', 'version': '1.0'});
  }
}

enum Verdict { ok, problem, unclear }

class PrintCheck {
  PrintCheck.fromJson(Map<String, dynamic> json) : at = _time(json['at'])!, verdict = Verdict.values.asNameMap()[json['verdict']] ?? Verdict.unclear, note = json['note'] as String? ?? '';

  final DateTime at;
  final Verdict verdict;
  final String note;
}

class AiWatch {
  AiWatch.fromJson(Map<String, dynamic> json)
    : state = json['state'] as String? ?? 'off',
      isConfirmed = json['confirmed'] == true,
      nextAt = _time(json['next']),
      error = json['error'] as String?,
      checks = [for (final check in json['checks'] as List? ?? []) PrintCheck.fromJson(check as Map<String, dynamic>)];

  final String state;
  final bool isConfirmed;
  final DateTime? nextAt;
  final String? error;
  final List<PrintCheck> checks;

  bool get isOff => state == 'off';
  PrintCheck? get latest => checks.firstOrNull;
}

class PrinterStatus {
  PrinterStatus.fromJson(Map<String, dynamic> json)
    : phase = json['phase'] as String? ?? 'unknown',
      title = json['phase_title'] as String? ?? '',
      isActive = json['active'] == true,
      alerts = [...?(json['alerts'] as List?)?.cast<String>()],
      file = json['file'] as String? ?? '',
      progress = _int(json['progress']),
      layer = _int(json['layer']),
      layers = _int(json['layers']),
      elapsed = _int(json['elapsed']),
      remaining = _int(json['remaining']),
      nozzle = _int(json['nozzle']),
      nozzleTarget = _int(json['nozzle_target']),
      bed = _int(json['bed']),
      bedTarget = _int(json['bed_target']),
      chamber = _int(json['chamber']),
      ai = AiWatch.fromJson(json['ai'] as Map<String, dynamic>? ?? {});

  final String phase;
  final String title;
  final bool isActive;
  final List<String> alerts;
  final String file;
  final int? progress, layer, layers, elapsed, remaining;
  final int? nozzle, nozzleTarget, bed, bedTarget, chamber;
  final AiWatch ai;
}

/// One answer or broadcast of the relay server.
class PrinterState {
  PrinterState.fromJson(Map<String, dynamic> json)
    : name = json['name'] as String? ?? '',
      isOnline = json['online'] == true,
      seenAt = DateTime.tryParse(json['seen_at'] as String? ?? '')?.toLocal(),
      frame = _int(json['frame']),
      status = json['status'] is Map<String, dynamic> ? PrinterStatus.fromJson(json['status'] as Map<String, dynamic>) : null;

  final String name;

  /// Whether the Mac next to the printer is reachable.
  final bool isOnline;
  final DateTime? seenAt;
  final int? frame;
  final PrinterStatus? status;
}

int? _int(Object? value) => (value as num?)?.round();

DateTime? _time(Object? seconds) => seconds is num ? DateTime.fromMillisecondsSinceEpoch(seconds.toInt() * 1000) : null;
