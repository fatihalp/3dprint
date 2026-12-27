import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import 'models.dart';

/// Follows one printer through the relay server.
///
/// The regular request keeps the camera streaming and is enough on its own; the Reverb socket makes updates instant.
class RelayConnection extends ChangeNotifier {
  RelayConnection(this.pairing, {http.Client? client, WebSocketChannel Function(Uri)? connect}) : _client = client ?? http.Client(), _connect = connect ?? WebSocketChannel.connect;

  static const _pollInterval = Duration(seconds: 10);
  static const _pollIntervalWithoutSocket = Duration(seconds: 3);
  static const _timeout = Duration(seconds: 12);
  static const _liveFor = Duration(seconds: 15);

  final Pairing pairing;
  final http.Client _client;
  final WebSocketChannel Function(Uri) _connect;

  PrinterState? state;
  Uint8List? picture;

  /// The code was renewed on the Mac, so this phone has to be paired again.
  bool isRejected = false;
  bool hasConnectionProblem = false;

  bool _isRunning = false;
  bool _isDisposed = false;
  int _session = 0;
  Timer? _pollTimer;
  Timer? _liveTimer;
  WebSocketChannel? _socket;
  bool _isSubscribed = false;
  int? _shownFrame;
  int? _wantedFrame;
  bool _isLoadingFrame = false;
  bool _isLive = false;

  bool get isLive => _isLive && !hasConnectionProblem;
  Map<String, String> get _headers => {'Authorization': 'Bearer ${pairing.token}', 'Accept': 'application/json'};

  void start() {
    if (_isRunning || _isDisposed) return;
    _isRunning = true;
    _poll(++_session);
  }

  void stop() {
    _isRunning = false;
    _session++;
    _pollTimer?.cancel();
    _liveTimer?.cancel();
    _isLive = false;
    _closeSocket();
  }

  @override
  void dispose() {
    _isDisposed = true;
    stop();
    _client.close();
    super.dispose();
  }

  bool _isCurrent(int session) => _isRunning && session == _session;

  Future<void> _poll(int session) async {
    try {
      final response = await _client.post(pairing.api('viewer/watch'), headers: _headers).timeout(_timeout);
      if (!_isCurrent(session)) return;
      if (response.statusCode == 401) {
        stop();
        isRejected = true;
        notifyListeners();
        return;
      }
      if (response.statusCode != 200) throw http.ClientException('${response.statusCode}');
      final json = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      hasConnectionProblem = false;
      _show(PrinterState.fromJson(json));
      if (_socket == null) unawaited(_openSocket(SocketInfo.fromJson(json['socket'] as Map<String, dynamic>, pairing.server)));
    } catch (_) {
      if (!_isCurrent(session)) return;
      hasConnectionProblem = true;
      notifyListeners();
    }
    if (_isCurrent(session)) _pollTimer = Timer(_isSubscribed ? _pollInterval : _pollIntervalWithoutSocket, () => _poll(session));
  }

  void _show(PrinterState next) {
    state = next;
    notifyListeners();
    _want(next.frame);
  }

  Future<void> _openSocket(SocketInfo info) async {
    final WebSocketChannel socket;
    try {
      socket = _connect(info.uri);
    } catch (_) {
      return;
    }
    _socket = socket;
    socket.stream.listen((message) => unawaited(_receive(socket, info, message)), onError: (_) => _lost(socket), onDone: () => _lost(socket), cancelOnError: true);
    // Failures arrive on the stream too; this keeps them from being reported twice.
    socket.ready.ignore();
  }

  Future<void> _receive(WebSocketChannel socket, SocketInfo info, Object? message) async {
    if (!identical(socket, _socket) || message is! String) return;
    try {
      final event = jsonDecode(message) as Map<String, dynamic>;
      final raw = event['data'];
      final data = raw is String && raw.isNotEmpty ? jsonDecode(raw) : raw;
      switch (event['event']) {
        case 'pusher:connection_established':
          final auth = await _authorize((data as Map)['socket_id'] as String, info.channel);
          if (identical(socket, _socket)) _send(socket, 'pusher:subscribe', {'channel': info.channel, 'auth': auth});
        case 'pusher_internal:subscription_succeeded':
          _isSubscribed = true;
        case 'pusher:ping':
          _send(socket, 'pusher:pong', const {});
        case 'status':
          _show(PrinterState.fromJson(data as Map<String, dynamic>));
        case 'frame':
          _want((data as Map)['frame'] as int?);
      }
    } catch (_) {
      // The next regular request opens a new socket.
      _lost(socket);
    }
  }

  Future<String> _authorize(String socketId, String channel) async {
    final response = await _client.post(pairing.api('broadcasting/auth'), headers: _headers, body: {'socket_id': socketId, 'channel_name': channel}).timeout(_timeout);
    return (jsonDecode(response.body) as Map<String, dynamic>)['auth'] as String;
  }

  void _send(WebSocketChannel socket, String event, Object data) => socket.sink.add(jsonEncode({'event': event, 'data': data}));

  void _lost(WebSocketChannel socket) {
    if (identical(socket, _socket)) _closeSocket();
  }

  void _closeSocket() {
    final socket = _socket;
    _socket = null;
    _isSubscribed = false;
    socket?.sink.close().ignore();
  }

  void _want(int? frame) {
    if (frame == null || frame == _shownFrame) return;
    _wantedFrame = frame;
    if (!_isLoadingFrame) unawaited(_loadFrames());
  }

  /// One picture at a time. Pictures that arrive meanwhile are skipped in favour of the newest one.
  Future<void> _loadFrames() async {
    _isLoadingFrame = true;
    final session = _session;
    while (_wantedFrame != null && _isCurrent(session)) {
      final frame = _wantedFrame;
      _wantedFrame = null;
      try {
        final response = await _client.get(pairing.api('viewer/frame'), headers: _headers).timeout(_timeout);
        if (!_isCurrent(session) || response.statusCode != 200) break;
        // The first picture may be an old one; only a picture that follows another one is live.
        if (_shownFrame != null) _markLive();
        _shownFrame = frame;
        picture = response.bodyBytes;
        notifyListeners();
      } catch (_) {
        break;
      }
    }
    _isLoadingFrame = false;
    if (_wantedFrame != null && _isRunning) unawaited(_loadFrames());
  }

  void _markLive() {
    _isLive = true;
    _liveTimer?.cancel();
    _liveTimer = Timer(_liveFor, () {
      _isLive = false;
      notifyListeners();
    });
  }
}
