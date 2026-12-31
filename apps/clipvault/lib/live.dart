import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

const _join = 1, _peer = 2, _full = 3, _record = 4;
const _maxText = 65536, _tagLength = 16, _maxPending = 8;
final _cipher = AesGcm.with256bits();
final _kdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
final _confirmation = ascii.encode('ClipVault/live/1/confirm');

Uint8List _random32() {
  final random = Random.secure();
  return Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)));
}

String _encode(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

Uri? _endpoint(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.authority.contains('@') ||
      uri.hasQuery ||
      uri.hasFragment ||
      value.contains('\\') ||
      uri.port > 65535 ||
      (uri.hasPort && uri.port == 0)) {
    return null;
  }
  const local = {'localhost', '127.0.0.1', '::1'};
  if (uri.scheme == 'wss' || uri.scheme == 'ws' && local.contains(uri.host)) {
    return uri;
  }
  return null;
}

/// An explicit, single-use live pairing. No offline queue or automatic retry.
class LiveLink extends ChangeNotifier {
  static String newKey() => _encode(_random32());

  _Session? _current;
  bool _disposed = false;
  String _status = 'Disconnected';
  String get status => _status;
  bool get active => _current != null;
  bool get paired => _current?.confirmed ?? false;
  void Function(String text)? onText;

  // Consent is directional and belongs to this authenticated session only.
  bool get syncPastes => paired && _current!.syncPastes;
  void setSyncPastes(bool enabled) {
    if (!paired || syncPastes == enabled) return;
    _current!.syncPastes = enabled;
    notifyListeners();
  }

  // Capture the session identity before an asynchronous clipboard read. A
  // reconnect while reading must never route that text to a different peer.
  Future<bool> Function(String)? get pasteSender {
    if (!syncPastes) return null;
    final expected = _current;
    return (text) =>
        expected == _current && syncPastes ? send(text) : Future.value(false);
  }

  void _show(String label) {
    _status = label;
    notifyListeners();
  }

  void _end(_Session session, String label) {
    if (_current != session) return;
    _current = null;
    session.close();
    _show(label);
  }

  void _deadline(_Session session, Duration duration, String label) {
    session.timer?.cancel();
    session.timer = Timer(duration, () => _end(session, label));
  }

  /// Completes after submitting the join or failing. Observe [paired] for
  /// authenticated readiness; [active] includes the wait for a second device.
  Future<void> connect(String endpoint, String key) async {
    if (_disposed) return;
    _current?.close();
    _current = null;
    final uri = _endpoint(endpoint.trim());
    if (uri == null) {
      _show('Use wss:// or a local ws:// relay');
      return;
    }
    final invite = key.trim();
    if (!RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(invite)) {
      _show('Invalid invite key');
      return;
    }
    final _Session session;
    try {
      final bytes = base64Url.decode('$invite=');
      session = _Session(SecretKeyData(bytes, overwriteWhenDestroyed: true));
    } on FormatException {
      _show('Invalid invite key');
      return;
    } catch (_) {
      _show('Could not start secure session');
      return;
    }
    _current = session;
    _show('Connecting');
    if (_current != session) return;
    try {
      final room = await Hmac.sha256().calculateMac(
        ascii.encode('ClipVault/live/1/room'),
        secretKey: session.invite,
      );
      if (_current != session) return;
      final channel = WebSocketChannel.connect(uri);
      session.channel = channel;
      channel.stream.listen(
        (data) => _enqueue(session, data),
        onError: (Object _) => _end(session, 'Relay connection failed'),
        onDone: () => _end(session, 'Connection closed'),
      );
      await channel.ready.timeout(const Duration(seconds: 12));
      if (_current != session) return;
      channel.sink.add(
        Uint8List.fromList([_join, ...room.bytes, ...session.challenge]),
      );
      session.joined = true;
      _deadline(session, const Duration(minutes: 5), 'Pairing timed out');
      _show('Waiting for peer');
    } catch (_) {
      _end(session, 'Relay connection failed');
    }
  }

  void _enqueue(_Session session, dynamic data) {
    if (_current != session) return;
    if (!session.joined ||
        data is! List<int> ||
        data.isEmpty ||
        data.length > 1 + _maxText + _tagLength ||
        session.reads >= _maxPending) {
      _end(session, 'Invalid relay traffic');
      return;
    }
    // Verify in wire order even when the crypto provider is asynchronous.
    session.reads++;
    session.reading = session.reading.then((_) async {
      try {
        if (_current == session) await _receive(session, data);
      } catch (_) {
        _end(session, 'Could not verify peer or clip');
      } finally {
        session.reads--;
      }
    });
  }

  Future<void> _receive(_Session session, List<int> frame) async {
    if (session.rx == null) {
      if (frame.length == 1 && frame.first == _full) {
        _end(session, 'Room already full');
        return;
      }
      if (frame.first != _peer || frame.length != 33) {
        throw const FormatException();
      }
      final remote = frame.sublist(1);
      if (listEquals(remote, session.challenge)) throw const FormatException();
      _deadline(session, const Duration(seconds: 12), 'Verification timed out');
      _show('Verifying peer');
      await session.deriveKeys(remote);
      if (_current == session) await session.write(_confirmation);
      return;
    }
    if (frame.first != _record || frame.length <= 1 + _tagLength) {
      throw const FormatException();
    }
    final split = frame.length - _tagLength;
    final box = SecretBox(
      frame.sublist(1, split),
      nonce: _nonce(session.received++),
      mac: Mac(frame.sublist(split)),
    );
    final clear = await _cipher.decrypt(box, secretKey: session.rx!);
    if (_current != session) return;
    if (!session.confirmed) {
      if (!listEquals(clear, _confirmation)) throw const FormatException();
      session.confirmed = true;
      _deadline(session, const Duration(hours: 1), 'Session expired');
      _show('Paired');
      return;
    }
    // utf8.decode strips an initial BOM; for a clip it is part of the text.
    final bom =
        clear.length >= 3 &&
        clear[0] == 0xef &&
        clear[1] == 0xbb &&
        clear[2] == 0xbf;
    final text = utf8.decode(clear);
    onText?.call(bom ? '\ufeff$text' : text);
  }

  /// True means handed to the live socket, not acknowledged by the peer.
  Future<bool> send(String text) {
    final session = _current;
    if (session == null ||
        !session.confirmed ||
        text.isEmpty ||
        text.length > _maxText ||
        session.writes >= _maxPending) {
      return Future.value(false);
    }
    final bytes = utf8.encode(text);
    if (bytes.length > _maxText) return Future.value(false);
    session.writes++;
    final result = session.writing.then((_) async {
      try {
        if (_current != session) return false;
        await session.write(bytes);
        return _current == session;
      } catch (_) {
        _end(session, 'Could not send clip');
        return false;
      } finally {
        session.writes--;
      }
    });
    session.writing = result.then<void>((_) {});
    return result;
  }

  void disconnect() {
    if (_disposed) return;
    final session = _current;
    if (session != null) {
      _end(session, 'Disconnected');
    } else if (_status != 'Disconnected') {
      _show('Disconnected');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _current?.close();
    _current = null;
    onText = null;
    super.dispose();
  }
}

// Sequence numbers are implicit on ordered WebSockets. Record zero is always
// the proof of key possession. No skipped, reordered or repeated records.
Uint8List _nonce(int sequence) {
  if (sequence > 0xffffffff) throw StateError('Session exhausted');
  return (ByteData(12)..setUint32(8, sequence)).buffer.asUint8List();
}

class _Session {
  _Session(this.invite);
  final SecretKey invite;
  final challenge = _random32();
  WebSocketChannel? channel;
  Timer? timer;
  bool joined = false, confirmed = false, syncPastes = false;
  SecretKey? tx, rx;
  int sent = 0, received = 0;
  int reads = 0, writes = 0;
  Future<void> reading = Future.value(), writing = Future.value();

  // Different keys per direction, bound to both fresh challenges. A reflected
  // proof or a record from a previous connection cannot authenticate.
  Future<void> deriveKeys(List<int> remote) async {
    Future<SecretKey> derive(List<int> sender, List<int> receiver) =>
        _kdf.deriveKey(
          secretKey: invite,
          nonce: [...sender, ...receiver],
          info: ascii.encode('ClipVault/live/1/aes256gcm'),
        );
    final outbound = await derive(challenge, remote);
    if (channel == null) return outbound.destroy();
    tx = outbound;
    final inbound = await derive(remote, challenge);
    if (channel == null) return inbound.destroy();
    rx = inbound;
    invite.destroy();
  }

  Future<void> write(List<int> bytes) async {
    final box = await _cipher.encrypt(
      bytes,
      secretKey: tx!,
      nonce: _nonce(sent++),
    );
    channel?.sink.add(
      Uint8List.fromList([_record, ...box.cipherText, ...box.mac.bytes]),
    );
  }

  void close() {
    timer?.cancel();
    channel?.sink.close().ignore();
    channel = null;
    if (!invite.isDestroyed) invite.destroy();
    tx?.destroy();
    rx?.destroy();
  }
}
