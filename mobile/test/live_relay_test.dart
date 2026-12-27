import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printer_watch/models.dart';
import 'package:printer_watch/relay.dart';

/// Against a running relay server with a Mac that publishes to it: RELAY_CODE='printerwatch://pair?…' flutter test
void main() {
  final code = Platform.environment['RELAY_CODE'];
  test('follows a real relay server over the socket', () async {
    final relay = RelayConnection(Pairing.parse(code!)!);
    final pictures = <Uint8List>{};
    relay.addListener(() {
      if (relay.picture != null) pictures.add(relay.picture!);
    });
    relay.start();
    await Future<void>.delayed(const Duration(seconds: 12));
    debugPrint('${pictures.length} pictures in 12 seconds');
    // Without the socket there would be one picture every three seconds at most.
    expect(pictures.length, greaterThan(6));
    expect(relay.isLive, isTrue);
    expect(relay.state!.status, isNotNull);
    relay.dispose();
  }, skip: code == null ? 'RELAY_CODE is not set' : false);
}
