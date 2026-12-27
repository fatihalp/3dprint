import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:printer_watch/models.dart';
import 'package:printer_watch/printer_page.dart';
import 'package:printer_watch/relay.dart';
import 'package:printer_watch/theme.dart';

final _pairing = Pairing.parse('printerwatch://pair?url=https%3A%2F%2Frelay.example.com&token=abc')!;
final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

Map<String, dynamic> _state({bool online = true, String verdict = 'ok', bool confirmed = false}) => {
  'name': 'Centauri Carbon 2',
  'online': online,
  'seen_at': '2026-12-27T10:00:00Z',
  'frame': 1,
  'socket': {'key': 'k', 'url': null, 'channel': 'private-printer.x'},
  'status': {
    'phase': 'printing',
    'phase_title': 'Yazdırıyor',
    'active': true,
    'alerts': <String>[],
    'file': 'benchy.gcode',
    'progress': 42,
    'layer': 84,
    'layers': 200,
    'elapsed': 3300,
    'remaining': 4500,
    'nozzle': 220,
    'nozzle_target': 220,
    'ai': {
      'state': 'watching',
      'confirmed': confirmed,
      'checks': [
        {'at': DateTime.now().millisecondsSinceEpoch ~/ 1000 - 130, 'verdict': verdict, 'note': 'Parça tablada duruyor.'},
      ],
    },
  },
};

RelayConnection _relay(Map<String, dynamic> state) => RelayConnection(
  _pairing,
  client: MockClient((request) async => request.method == 'GET' ? http.Response.bytes(_png, 200) : http.Response.bytes(utf8.encode(jsonEncode(state)), 200)),
  connect: (_) => throw const SocketException('no socket'),
);

Future<void> _pump(WidgetTester tester, RelayConnection relay) async {
  tester.view.physicalSize = const Size(390, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: appTheme(),
      home: PrinterPage(relay: relay, onUnpair: () {}),
    ),
  );
  relay.start();
  await tester.pump();
  await tester.pump();
}

void main() {
  test('reads the pairing code of the Mac', () {
    expect(_pairing.token, 'abc');
    expect('${_pairing.api('viewer/watch')}', 'https://relay.example.com/api/viewer/watch');
    expect(Pairing.decode(_pairing.encode())!.server, _pairing.server);
    for (final bad in ['', 'https://example.com', 'printerwatch://pair?url=ftp%3A%2F%2Fx&token=a', 'printerwatch://pair?url=https%3A%2F%2Fx', 'printerwatch://pair?url=%zz&token=a']) {
      expect(Pairing.parse(bad), isNull, reason: bad);
    }
  });

  test('finds the socket on the relay address unless told otherwise', () {
    final info = SocketInfo.fromJson({'key': 'k', 'url': null, 'channel': 'c'}, _pairing.server);
    expect('${info.uri}', startsWith('wss://relay.example.com/app/k?protocol=7'));
    final local = SocketInfo.fromJson({'key': 'k', 'url': 'ws://10.0.0.2:8080', 'channel': 'c'}, _pairing.server);
    expect('${local.uri}', startsWith('ws://10.0.0.2:8080/app/k?'));
  });

  test('a renewed code signs the phone out', () async {
    final relay = RelayConnection(_pairing, client: MockClient((_) async => http.Response('{}', 401)));
    relay.start();
    await Future<void>.delayed(Duration.zero);
    expect(relay.isRejected, isTrue);
    relay.dispose();
  });

  testWidgets('shows the printer and the AI verdict on the camera', (tester) async {
    final relay = _relay(_state());
    await _pump(tester, relay);
    expect(find.text('Yazdırıyor · %42'), findsOneWidget);
    expect(find.text('Sorun yok · 2 dk önce'), findsNWidgets(2));
    expect(find.text('84 / 200'), findsOneWidget);
    relay.dispose();
  });

  testWidgets('separates a suspicion from a confirmed problem', (tester) async {
    var relay = _relay(_state(verdict: 'problem'));
    await _pump(tester, relay);
    expect(find.textContaining('Olası sorun'), findsNWidgets(2));
    relay.dispose();
    relay = _relay(_state(verdict: 'problem', confirmed: true));
    await _pump(tester, relay);
    expect(find.textContaining('Sorun var'), findsNWidgets(2));
    relay.dispose();
  });

  testWidgets('does not show old values when the Mac is offline', (tester) async {
    final relay = _relay(_state(online: false));
    await _pump(tester, relay);
    expect(find.text('Mac çevrimdışı'), findsNWidgets(2));
    expect(find.text('benchy.gcode'), findsNothing);
    expect(find.textContaining('Sorun yok'), findsNothing);
    relay.dispose();
  });
}
