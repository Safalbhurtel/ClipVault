import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clipvault/live.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../server/relay.dart';

const _host = '127.0.0.1';

Future<void> _until(bool Function() ready) async {
  final clock = Stopwatch()..start();
  while (!ready()) {
    if (clock.elapsed > const Duration(seconds: 5)) fail('Live state timeout');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

LiveLink _link() {
  final link = LiveLink();
  addTearDown(link.dispose);
  return link;
}

Future<String> _relay() async {
  final server = await LiveRelay.bind(_host, 0);
  addTearDown(server.close);
  return 'ws://$_host:${server.port}/live';
}

void main() {
  test('invite format, invalid input and safe connection failures', () async {
    final key = LiveLink.newKey();
    expect(key.length, 43);
    expect(base64Url.decode('$key=').length, 32);
    expect(key == LiveLink.newKey(), isFalse);
    final a = _link();
    for (final endpoint in [
      'ws://example.invalid/live',
      'ws://localhost.example.invalid',
      'http://localhost',
      'wss://$key@example.invalid',
      'wss://example.invalid/?invite=$key',
    ]) {
      await a.connect(endpoint, key);
      expect(a.active, isFalse);
      expect(a.status.contains(key), isFalse);
      expect(a.status, contains('wss://'));
    }
    final uri = await _relay();
    for (final invalid in ['', key.substring(1), '${key.substring(0, 42)}B']) {
      await a.connect(uri, invalid);
      expect(a.active, isFalse);
      expect(a.status, 'Invalid invite key');
    }
    await a.connect('$uri/not-supported', key);
    expect(a.active, isFalse);
    expect(a.status.contains(key), isFalse);
    final pending = a.connect(uri, key);
    expect(a.active, isTrue);
    a.disconnect();
    await pending;
    expect(a.active, isFalse);
  });

  test(
    'real relay: only two peers, duplex text, bounds and no history',
    () async {
      final uri = await _relay();
      final key = LiveLink.newKey();
      final a = _link(), b = _link(), third = _link();
      final atA = <String>[], atB = <String>[];
      a.onText = atA.add;
      b.onText = atB.add;
      final clips = List.generate(
        4,
        (i) => '\ufeff$i 🌱\n${LiveLink.newKey()}',
      );
      await a.connect(uri, key);
      expect(a.active, isTrue);
      expect(a.paired, isFalse);
      expect(await a.send(clips.first), isFalse);
      await b.connect(uri, key);
      await _until(() => a.paired && b.paired);
      expect(a.pasteSender, isNull);
      a.setSyncPastes(true);
      final oldSender = a.pasteSender!;
      expect(b.syncPastes, isFalse);
      a.setSyncPastes(false);
      expect(await oldSender('not forwarded'), isFalse);
      await third.connect(uri, key);
      await _until(() => !third.active);
      expect(third.paired, isFalse);
      expect(await a.send(''), isFalse);
      expect(await a.send('é' * 32769), isFalse);
      final sends = await Future.wait([for (final clip in clips) a.send(clip)]);
      expect(sends, everyElement(isTrue));
      final reply = 'é' * 32768;
      expect(await b.send(reply), isTrue);
      await _until(() => atA.isNotEmpty && atB.length == clips.length);
      expect(atA, [reply]);
      expect(atB, clips);
      final cancelled = a.send(clips.first);
      a.disconnect();
      expect(await cancelled, isFalse);
      await _until(() => !b.active);
      expect(await b.send(clips.last), isFalse);

      atB.clear();
      await third.connect(uri, key);
      await b.connect(uri, key);
      await _until(() => third.paired && b.paired);
      expect(b.syncPastes, isFalse);
      third.setSyncPastes(true);
      expect(await third.pasteSender!('new import'), isTrue);
      await _until(() => atB.isNotEmpty);
      expect(atB, ['new import']);
      atB.clear();
      final fresh = LiveLink.newKey();
      expect(await third.send(fresh), isTrue);
      await _until(() => atB.isNotEmpty);
      expect(atB, [fresh]);
    },
  );

  test(
    'relay discards data without a peer and rejects oversized records',
    () async {
      final uri = await _relay();
      final join = <int>[
        1,
        ...base64Url.decode('${LiveLink.newKey()}='),
        ...List.filled(32, 1),
      ];
      final single = await WebSocket.connect(uri);
      single.add(join);
      single.add(<int>[4, ...List.filled(17, 0)]);
      await single.drain<void>().timeout(const Duration(seconds: 3));
      final first = await WebSocket.connect(uri),
          second = await WebSocket.connect(uri);
      first.add(join);
      second.add(join);
      final received = first.toList();
      second.listen((_) => second.add(<int>[4, ...List.filled(65553, 0)]));
      final frames = await received.timeout(const Duration(seconds: 3));
      expect(frames.length, 1);
      expect((frames.single as List<int>).first, 2);
    },
  );

  test(
    'encrypted confirmation is required even if the relay mixes rooms',
    () async {
      final wire = await _Wire.open();
      final a = _link(), b = _link();
      final delivered = <String>[];
      b.onText = delivered.add;
      await wire.match(a, b, LiveLink.newKey(), LiveLink.newKey());
      await _until(() => !a.active && !b.active);
      expect(delivered, isEmpty);
      expect(b.status, contains('verify'));
    },
  );

  test(
    'wire records conceal text and a duplicate is not delivered twice',
    () async {
      final wire = await _Wire.open();
      final a = _link(), b = _link();
      final key = LiveLink.newKey();
      final delivered = <String>[];
      b.onText = delivered.add;
      await wire.match(a, b, key, key);
      await _until(() => a.paired && b.paired);
      final text = LiveLink.newKey();
      expect(await a.send(text), isTrue);
      final packet = await wire.next(0);
      expect(packet.length, text.length + 17);
      expect(latin1.decode(packet).contains(text), isFalse);
      wire.sockets[1].add(packet);
      await _until(() => delivered.isNotEmpty);
      wire.sockets[1].add(packet);
      await _until(() => !b.active);
      expect(delivered, [text]);
      expect(b.status, contains('verify'));

      // Same invite and same record index, but a fresh session must reject it.
      final fresh = await _Wire.open();
      await fresh.match(a, b, key, key);
      await _until(() => a.paired && b.paired);
      fresh.sockets[1].add(packet);
      await _until(() => !b.active);
      expect(delivered, [text]);
      expect(b.status, contains('verify'));
    },
  );
}

// Manually pass only selected binary frames between two real loopback sockets.
class _Wire {
  _Wire(this.uri);
  final String uri;
  final sockets = <WebSocket>[];
  final _frames = <StreamIterator<dynamic>>[];

  static Future<_Wire> open() async {
    final http = await HttpServer.bind(_host, 0);
    final wire = _Wire('ws://$_host:${http.port}/live');
    http.transform(WebSocketTransformer()).listen((socket) {
      wire.sockets.add(socket);
      wire._frames.add(StreamIterator(socket));
    });
    addTearDown(() async {
      for (final socket in wire.sockets) {
        socket.close().ignore();
      }
      for (final frames in wire._frames) {
        await frames.cancel();
      }
      await http.close(force: true);
    });
    return wire;
  }

  Future<List<int>> next(int index) async {
    final frames = _frames[index];
    expect(await frames.moveNext().timeout(const Duration(seconds: 3)), isTrue);
    return frames.current as List<int>;
  }

  Future<void> match(LiveLink a, LiveLink b, String ka, String kb) async {
    await a.connect(uri, ka);
    await b.connect(uri, kb);
    await _until(() => sockets.length == 2);
    final left = await next(0), right = await next(1);
    expect(left.length, 65);
    expect(base64Url.encode(left.sublist(1, 33)) == '$ka=', isFalse);
    sockets[0].add(<int>[2, ...right.skip(33)]);
    sockets[1].add(<int>[2, ...left.skip(33)]);
    final proofA = await next(0), proofB = await next(1);
    expect(a.paired || b.paired, isFalse);
    expect(await a.send(LiveLink.newKey()), isFalse);
    sockets[1].add(proofA);
    sockets[0].add(proofB);
  }
}
