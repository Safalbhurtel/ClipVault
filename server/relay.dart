// Run directly with `dart server/relay.dart [port] [bind-address]`.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

const _join = 1, _peer = 2, _full = 3, _record = 4;
const _maxSockets = 64;
const _maxRecord = 1 + 65536 + 16;

Future<void> main(List<String> args) async {
  final port = args.isEmpty ? 8787 : int.parse(args.first);
  final host = args.length < 2 ? '127.0.0.1' : args[1];
  await LiveRelay.bind(host, port);
}

/// One process, no storage. A room always belongs to its first socket. Once
/// matched, neither socket can be replaced: loss of either ends the room.
class LiveRelay {
  LiveRelay._(this._server) {
    _server.idleTimeout = const Duration(seconds: 10);
    _server.listen(_upgrade, onError: (Object _) {});
  }

  static Future<LiveRelay> bind(String host, int port) async =>
      LiveRelay._(await HttpServer.bind(host, port));

  int get port => _server.port;
  final HttpServer _server;
  final _members = <_Member>{};
  final _rooms = <String, _Member>{};
  int _upgrading = 0;
  bool _closed = false;

  Future<void> _upgrade(HttpRequest request) async {
    final uri = request.uri;
    final valid =
        request.method == 'GET' &&
        (uri.path == '/' || uri.path == '/live') &&
        !uri.hasQuery &&
        WebSocketTransformer.isUpgradeRequest(request);
    if (!valid || _closed || _members.length + _upgrading >= _maxSockets) {
      request.response.statusCode = valid ? 503 : 400;
      request.response.close().ignore();
      return;
    }
    _upgrading++;
    try {
      final socket = await WebSocketTransformer.upgrade(
        request,
        compression: CompressionOptions.compressionOff,
      );
      if (_closed) {
        socket.close().ignore();
        return;
      }
      final member = _Member(socket);
      _members.add(member);
      socket.pingInterval = const Duration(seconds: 30);
      member.timer = Timer(const Duration(seconds: 10), () => _leave(member));
      socket.listen(
        (data) => _receive(member, data),
        onDone: () => _leave(member),
        onError: (Object _) => _leave(member),
      );
    } catch (_) {
      // Malformed upgrade or disconnected client. Don't log requests.
    } finally {
      _upgrading--;
    }
  }

  void _receive(_Member sender, dynamic data) {
    if (!_members.contains(sender)) return;
    if (data is! List<int> || data.isEmpty) return _leave(sender);
    try {
      if (sender.room == null) {
        if (data.length != 65 || data.first != _join) return _leave(sender);
        final room = base64Url.encode(data.sublist(1, 33));
        final first = _rooms[room];
        if (first?.other != null) {
          sender.socket.add(<int>[_full]);
          return _leave(sender);
        }
        sender.room = room;
        sender.timer.cancel();
        if (first == null) {
          _rooms[room] = sender;
          sender.challenge = data.sublist(33);
          sender.timer = Timer(
            const Duration(minutes: 5),
            () => _leave(sender),
          );
          return;
        }
        first.other = sender;
        sender.other = first;
        first.timer.cancel();
        first.timer = Timer(const Duration(hours: 1), () => _leave(first));
        first.socket.add(<int>[_peer, ...data.skip(33)]);
        sender.socket.add(<int>[_peer, ...first.challenge!]);
        first.challenge = null;
        return;
      }

      final target = sender.other;
      if (target == null ||
          data.first != _record ||
          data.length < 18 ||
          data.length > _maxRecord ||
          !sender.accept(data.length)) {
        return _leave(sender);
      }
      target.socket.add(data);
    } catch (_) {
      _leave(sender);
    }
  }

  void _leave(_Member member) {
    if (!_members.remove(member)) return;
    _rooms.remove(member.room);
    member.timer.cancel();
    member.socket.close().ignore();
    final other = member.other;
    if (other != null) _leave(other);
  }

  Future<void> close() async {
    _closed = true;
    for (final member in _members.toList()) {
      _leave(member);
    }
    await _server.close(force: true);
  }
}

class _Member {
  _Member(this.socket);
  final WebSocket socket;
  late Timer timer;
  String? room;
  List<int>? challenge;
  _Member? other;

  // Bound traffic even if the recipient stops reading its socket.
  final _window = Stopwatch()..start();
  int _count = 0;
  int _remaining = 4 * 1024 * 1024;

  bool accept(int size) {
    if (_window.elapsedMilliseconds >= 1000) {
      _window.reset();
      _count = 0;
    }
    _remaining -= size;
    return ++_count <= 16 && _remaining >= 0;
  }
}
