import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

enum Shelf { history, pinned, favourites, snippets, queue, archive, folder }

enum Kind { text, link, email, phone, code, json, color, image }

enum Origin { clipboard, editor, share, peer }

final _hex = RegExp(r'^#(?:[\da-fA-F]{3}|[\da-fA-F]{6}|[\da-fA-F]{8})$');
final _mail = RegExp(r'^[^\s@:/{}\[\]<>"]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$');
final _phone = RegExp(r'^\+?[\d(][\d(). -]{5,20}\d$');
final _code = RegExp(
  r'(^|\n)\s*(?:class |def |import |const |let |var |function |SELECT |#include|<\w+[^>]*>)|=>|;\s*\n',
);
Kind classify(String value) {
  final t = value.trim();
  if (_hex.hasMatch(t)) return Kind.color;
  if (_phone.hasMatch(t)) return Kind.phone;
  if (t.length < 8192) {
    if (_mail.hasMatch(t)) return Kind.email;
    if (RegExp(r'^https?://\S+$', caseSensitive: false).hasMatch(t) &&
        (Uri.tryParse(t)?.host.isNotEmpty ?? false)) {
      return Kind.link;
    }
  }
  if (t.startsWith('{') || t.startsWith('[')) {
    try {
      jsonDecode(t);
      return Kind.json;
    } on FormatException {
      /* Could still be code. */
    }
  }
  return _code.hasMatch(t.length > 4096 ? t.substring(0, 4096) : t)
      ? Kind.code
      : Kind.text;
}

// Conservative heuristic for passive capture only. Never a security guarantee.
bool sensitive(String text) => RegExp(
  r'^(?:\d{4,8}|[\w-]{43}|(?:\d[ -]?){13,19})$|-----BEGIN .*PRIVATE KEY-----|\b(?:password|token|secret|api[_ -]?key)\s*[:=]|\b(?:otp|verification code|one[ -]time code)\b|\bBearer\s+\S+',
  caseSensitive: false,
).hasMatch(text.trim());

class Entry {
  Entry(
    this.body, {
    this.title = '',
    this.folder,
    this.tags = const [],
    this.snippet = false,
    this.origin = Origin.editor,
    this.png,
    DateTime? time,
  }) : created = time ?? DateTime.now(),
       kind = png == null ? classify(body) : Kind.image;
  final String body, title;
  final List<String> tags;
  final Kind kind;
  final Origin origin;
  final Uint8List? png;
  final DateTime created;
  late DateTime recent = created;
  String? folder;
  bool pinned = false, favourite = false, archived = false;
  final bool snippet;
  bool get protected =>
      pinned ||
      favourite ||
      archived ||
      snippet ||
      folder != null ||
      tags.isNotEmpty;
  int get size =>
      (png?.length ?? 0) +
      2 * (body.length + title.length + tags.join().length);
  String get label => title.isNotEmpty
      ? title
      : png != null
      ? 'Clipboard image'
      : body.substring(0, body.length.clamp(0, 140)).trim().split('\n').first;
  late final String index = '$title\n${tags.join(' ')}\n$body'.toLowerCase();
}

class VaultError implements Exception {
  const VaultError(this.message);
  final String message;
}

class Vault extends ChangeNotifier {
  Vault({this.maxCount = 10000, this.maxBytes = 16 * 1024 * 1024});
  final int maxCount, maxBytes;
  int _bytes = 0;
  int get bytes => _bytes;
  final _entries = <Entry>[];
  final _queue = <Entry>[];
  final _folders = <String>[];
  final _byText = <String, Entry>{};
  final _rules = <Kind, String>{};
  late final entries = UnmodifiableListView(_entries.reversed);
  late final queue = UnmodifiableListView(_queue);
  late final folders = UnmodifiableListView(_folders);
  String? rule(Kind kind) => _rules[kind];
  void route(Kind kind, String? folder) {
    if (folder == null) {
      _rules.remove(kind);
    } else if (_folders.contains(folder)) {
      _rules[kind] = folder;
    }
    notifyListeners();
  }

  void addFolder(String name, {String? replacing}) {
    name = name.trim();
    if (name.isEmpty || name.length > 48) {
      throw const VaultError('Use 1–48 characters.');
    }
    if (_folders.any(
      (f) => f != replacing && f.toLowerCase() == name.toLowerCase(),
    )) {
      throw const VaultError('That folder already exists.');
    }
    if (replacing == null) {
      if (_folders.length >= 100) {
        throw const VaultError('Folder limit reached.');
      }
      _folders.add(name);
    } else {
      final i = _folders.indexOf(replacing);
      if (i < 0) return;
      _folders[i] = name;
      _rename(replacing, name);
    }
    notifyListeners();
  }

  void _rename(String old, String? next) {
    for (final e in entries) {
      if (e.folder == old) e.folder = next;
    }
    for (final k in Kind.values) {
      if (rule(k) == old) _routeSilently(k, next);
    }
  }

  void _routeSilently(Kind kind, String? value) {
    if (value == null) {
      _rules.remove(kind);
    } else {
      _rules[kind] = value;
    }
  }

  void removeFolder(String folder) {
    _folders.remove(folder);
    _rename(folder, null);
    notifyListeners();
  }

  Entry capture(String body, Origin origin, {String? folder}) {
    _check(body);
    final hit = _byText[body];
    if (hit != null) {
      _entries.remove(hit);
      _entries.add(hit);
      hit.recent = DateTime.now();
      hit.archived = false;
      if (folder != null && folders.contains(folder)) hit.folder = folder;
      notifyListeners();
      return hit;
    }
    return put(Entry(body, origin: origin, folder: folder));
  }

  static void _check(String text) {
    if (text.length > 131072) {
      throw const VaultError('Text exceeds 131,072 characters.');
    }
    if (text.trim().isEmpty) {
      throw const VaultError('Nothing to add. Paste or enter some text.');
    }
  }

  Entry put(Entry next, {Entry? replacing}) {
    if (identical(next, replacing) && entries.contains(next)) return next;
    if (next.png == null) _check(next.body);
    if (next.title.length > 100 || next.tags.join(',').length > 256) {
      throw const VaultError('Shorten the name or tags.');
    }
    if (replacing != null && !_entries.contains(replacing)) {
      throw const VaultError('That clip is no longer available.');
    }
    if (next.folder != null && !folders.contains(next.folder)) {
      throw const VaultError('Choose an existing folder.');
    }
    if (next.png == null && !next.snippet) {
      final duplicate = _byText[next.body];
      if (duplicate != null && duplicate != replacing) {
        throw const VaultError('This text already exists in history.');
      }
    }
    if (replacing != null) {
      next
        ..pinned = replacing.pinned
        ..favourite = replacing.favourite
        ..archived = replacing.archived;
    } else {
      next.folder ??= rule(next.kind);
    }
    // Plan eviction first so a failed insert never removes existing clips.
    int count = entries.length + (replacing == null ? 1 : 0),
        cost = _bytes + next.size - (replacing?.size ?? 0);
    final victims = <Entry>{};
    Set<Entry>? queued;
    for (final e in _entries) {
      if (count <= maxCount && cost <= maxBytes) break;
      if (e == replacing ||
          e.protected ||
          (queued ??= _queue.toSet()).contains(e)) {
        continue;
      }
      victims.add(e);
      cost -= e.size;
      count--;
    }
    if (count > maxCount || cost > maxBytes) {
      throw const VaultError('Session full. Remove some saved items first.');
    }
    if (victims.isNotEmpty) {
      // A large import can replace thousands of small clips. Compact once.
      _entries.removeWhere(victims.contains);
      for (final e in victims) {
        _unindex(e);
      }
    }
    if (replacing != null) {
      final i = _queue.indexOf(replacing);
      if (i >= 0) _queue[i] = next;
      _drop(replacing);
    }
    _entries.add(next);
    _bytes += next.size;
    if (next.png == null && !next.snippet) _byText[next.body] = next;
    notifyListeners();
    return next;
  }

  void _drop(Entry e) {
    if (!_entries.remove(e)) return;
    _queue.remove(e);
    _unindex(e);
  }

  void _unindex(Entry e) {
    _bytes -= e.size;
    if (_byText[e.body] == e) _byText.remove(e.body);
  }

  void remove(Entry e) {
    _drop(e);
    notifyListeners();
  }

  void change(Entry e, void Function(Entry) update) {
    if (!_entries.contains(e)) return;
    update(e);
    notifyListeners();
  }

  void enqueue(Entry e) {
    if (_entries.contains(e) && !_queue.contains(e)) {
      _queue.add(e);
      notifyListeners();
    }
  }

  void dequeue(Entry e) {
    if (_queue.remove(e)) notifyListeners();
  }

  void clearQueue() {
    _queue.clear();
    notifyListeners();
  }

  void shift(Entry e, int by) {
    final i = _queue.indexOf(e);
    if (i < 0 || i + by < 0 || i + by >= _queue.length) return;
    _queue.removeAt(i);
    _queue.insert(i + by, e);
    notifyListeners();
  }

  void clear() {
    _entries.clear();
    _byText.clear();
    _queue.clear();
    _folders.clear();
    _rules.clear();
    _bytes = 0;
    notifyListeners();
  }

  List<Entry> search({
    Shelf view = Shelf.history,
    String? folder,
    Kind? kind,
    String query = '',
    bool oldest = false,
  }) {
    final filter = Query(query);
    final source = view == Shelf.queue ? _queue : _entries.reversed;
    final result = source.where((e) {
      if (kind != null && e.kind != kind) return false;
      if (e.archived && view != Shelf.archive && view != Shelf.queue) {
        return false;
      }
      final inView = switch (view) {
        Shelf.pinned => e.pinned,
        Shelf.favourites => e.favourite,
        Shelf.snippets => e.snippet,
        Shelf.archive => e.archived,
        Shelf.folder => e.folder == folder,
        _ => true,
      };
      return inView && filter.matches(e);
    });
    final list = result.toList();
    return oldest && view != Shelf.queue ? list.reversed.toList() : list;
  }
}

class Query {
  Query(String text) {
    for (final m in RegExp(
      r'(?:[^\s"]|"[^"]*")+',
    ).allMatches(text.toLowerCase()).take(20)) {
      final token = m[0]!.replaceAll('"', '');
      final split = token.indexOf(':');
      if (split > 0 &&
          const {
            'type',
            'is',
            'folder',
            'tag',
            'after',
            'before',
            'device',
          }.contains(token.substring(0, split))) {
        filters.add(
          MapEntry(token.substring(0, split), token.substring(split + 1)),
        );
      } else if (token.isNotEmpty) {
        terms.add(_Term(token));
      }
    }
  }
  final terms = <_Term>[];
  final filters = <MapEntry<String, String>>[];
  final _dates = <String, DateTime?>{};
  DateTime? _date(String term) =>
      _dates.putIfAbsent(term, () => DateTime.tryParse(term));
  bool matches(Entry e) {
    for (final f in filters) {
      final v = f.value;
      final pass = switch (f.key) {
        'type' => v == e.kind.name || v == 'snippet' && e.snippet,
        'is' => switch (v) {
          'pinned' => e.pinned,
          'favorite' || 'favourite' => e.favourite,
          'snippet' => e.snippet,
          _ => false,
        },
        'folder' => e.folder?.toLowerCase() == v,
        'tag' => e.tags.any((t) => t.toLowerCase() == v),
        'device' => v == (e.origin == Origin.peer ? 'peer' : 'local'),
        'after' => _date(v)?.isBefore(e.recent) ?? false,
        'before' => _date(v)?.isAfter(e.recent) ?? false,
        _ => false,
      };
      if (!pass) return false;
    }
    for (final t in terms) {
      if (e.index.contains(t.text) ||
          (e.folder?.toLowerCase().contains(t.text) ?? false)) {
        continue;
      }
      if (!t.approximate(e.index)) return false;
    }
    return true;
  }
}

// A single typo (including a transposition) leaves at least one of two
// disjoint fragments intact if we skip the middle character. Check those
// first, then scan word boundaries without allocating regex matches per word.
class _Term {
  _Term(this.text);
  final String text;
  late final String left = text.substring(0, text.length ~/ 2);
  late final String right = text.substring(text.length ~/ 2 + 1);
  static bool _word(int v) =>
      (v >= 97 && v <= 122) || (v >= 48 && v <= 57) || v == 95;
  bool approximate(String index) {
    if (text.length < 4 || text.length > 40) return false;
    final end = index.length.clamp(0, 350);
    bool startsNearTop(String part) {
      final offset = index.indexOf(part);
      return offset >= 0 && offset < end;
    }

    if (!startsNearTop(left) && !startsNearTop(right)) return false;
    int pos = 0;
    while (pos < end) {
      if (!_word(index.codeUnitAt(pos))) {
        pos++;
        continue;
      }
      final start = pos;
      do {
        pos++;
      } while (pos < end && _word(index.codeUnitAt(pos)));
      final width = pos - start;
      if ((text.length - width).abs() > 1) continue;
      int i = 0, j = start, errors = 0;
      while (i < text.length && j < pos) {
        if (text.codeUnitAt(i) == index.codeUnitAt(j)) {
          i++;
          j++;
          continue;
        }
        if (++errors > 1) break;
        if (text.length == width &&
            i + 1 < text.length &&
            text.codeUnitAt(i) == index.codeUnitAt(j + 1) &&
            text.codeUnitAt(i + 1) == index.codeUnitAt(j)) {
          i += 2;
          j += 2;
          continue;
        }
        if (text.length >= width) i++;
        if (width >= text.length) j++;
      }
      if (errors + text.length - i + pos - j <= 1) return true;
    }
    return false;
  }
}

class Template {
  Template(this.source);
  final String source;
  static final _slot = RegExp(r'\{\{\s*([\w.-]{1,48})\s*\}\}');
  late final names = _slot.allMatches(source).map((m) => m[1]!).toSet();
  late final fields = names.difference({
    'date',
    'time',
    'datetime',
    'uuid',
    'clipboard',
  });
  String expand(Map<String, String> values, {DateTime? now}) {
    final iso = (now ?? DateTime.now()).toIso8601String();
    final vars = {
      ...values,
      'date': iso.substring(0, 10),
      'time': iso.substring(11, 19),
      'datetime': iso.substring(0, 19).replaceFirst('T', ' '),
      'uuid': const Uuid().v4(),
    };
    int length = source.length;
    for (final m in _slot.allMatches(source)) {
      length += (vars[m[1]] ?? m[0]!).length - m[0]!.length;
    }
    if (length > 131072) throw const VaultError('Expanded snippet too long.');
    return source.replaceAllMapped(_slot, (m) => vars[m[1]] ?? m[0]!);
  }
}
