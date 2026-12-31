import 'dart:typed_data';

import 'package:clipvault/vault.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final throwsVaultError = throwsA(isA<VaultError>());

  group('search', () {
    test('combines quoted phrases, metadata, origin and state filters', () {
      final vault = Vault()..addFolder('Design team');
      final clip = vault.put(
        Entry(
            'https://example.org/brief',
            title: 'Autumn launch plan',
            tags: ['In Review'],
            folder: 'Design team',
            origin: Origin.peer,
          )
          ..pinned = true
          ..favourite = true,
      );
      final other = vault.capture('Autumn launch plan', Origin.clipboard);

      expect(vault.search(query: '"AUTUMN launch"'), [other, clip]);
      expect(vault.search(query: '"autumn plan"'), isEmpty);
      expect(vault.search(query: 'brief review design'), [clip]);
      expect(vault.search(query: 'device:local'), [other]);
      expect(
        vault.search(
          query:
              '"launch plan" type:link folder:"design TEAM" '
              'tag:"IN review" device:peer is:pinned is:favorite',
        ),
        [clip],
      );
      for (final filter in [
        'type:text',
        'folder:design',
        'tag:review',
        'device:local',
        'is:snippet',
      ]) {
        expect(vault.search(query: 'brief $filter'), isEmpty, reason: filter);
      }
    });

    test('date bounds are exclusive and use recency, not creation', () {
      final vault = Vault();
      final clip = vault.put(
        Entry('draft', time: DateTime(2023))..recent = DateTime(2025, 5, 2),
      );
      vault.put(Entry('old', time: DateTime(2025, 5, 1)));
      vault.put(Entry('new', time: DateTime(2025, 5, 3)));
      expect(vault.search(query: 'after:2025-05-01 before:2025-05-03'), [clip]);
      expect(vault.search(query: 'before:invalid'), isEmpty);
    });

    test(
      'allows one edit or adjacent swap, but not two edits or short typos',
      () {
        final vault = Vault();
        final clip = vault.capture('Clipboard cat', Origin.share);
        for (final term in [
          'clpboard',
          'clippboard',
          'clipboerd',
          'clipbaord',
        ]) {
          expect(vault.search(query: term), [clip], reason: term);
        }
        for (final term in ['clippboerd', 'cut', 'clipboard missing']) {
          expect(vault.search(query: term), isEmpty, reason: term);
        }
        final long = vault.capture('${'x' * 500} lighthouse', Origin.share);
        expect(vault.search(query: 'lighthouse'), [long]);
        expect(vault.search(query: 'lighthousx'), isEmpty);
      },
    );

    test('shelves exclude archived clips except archive and ordered queue', () {
      final vault = Vault()..addFolder('Saved');
      final old = vault.put(Entry('earlier', folder: 'Saved')..pinned = true);
      final archived = vault.put(
        Entry('hidden', folder: 'Saved')
          ..pinned = true
          ..archived = true,
      );
      final latest = vault.put(Entry('#abcdef')..favourite = true);
      vault
        ..enqueue(old)
        ..enqueue(archived);
      expect(vault.search(oldest: true), [old, latest]);
      expect(vault.search(view: Shelf.pinned), [old]);
      expect(vault.search(view: Shelf.folder, folder: 'Saved'), [old]);
      expect(vault.search(view: Shelf.favourites, kind: Kind.color), [latest]);
      expect(vault.search(view: Shelf.favourites, kind: Kind.text), isEmpty);
      expect(vault.search(view: Shelf.archive), [archived]);
      expect(vault.search(view: Shelf.queue, oldest: true), [old, archived]);
    });
  });

  test('calendar groups respect local week starts and month boundaries', () {
    final now = DateTime(2026, 1, 1, 15); // Thursday
    final dates = ClipDates(now, DateTime.monday);
    expect(dates.group(DateTime(2026)), 'Today');
    expect(dates.group(DateTime(2025, 12, 31, 23)), 'Yesterday');
    expect(dates.group(DateTime(2025, 12, 29).toUtc()), 'This week');
    final sunday = DateTime(2025, 12, 28, 23);
    expect(dates.group(sunday), 'Older');
    expect(ClipDates(now, 0).group(sunday), 'This week');
    expect(ClipDates(DateTime(2025, 12, 29), 1).group(sunday), 'Yesterday');
  });

  test('highlight uses literal phrases and terms, not filters or typos', () {
    final pattern = Query('a.b "a.b C" folder:Team [x] cat').highlight!;
    expect(
      pattern.allMatches('Team A.B c axb a.b [X] cut Cat').map((m) => m[0]),
      ['A.B c', 'a.b', '[X]', 'Cat'],
    );
    expect(Query('type:link is:pinned').highlight, isNull);
  });

  group('multi-selection', () {
    test('select all filters, move and queue in view order, notify once', () {
      final vault = Vault()..addFolder('Work');
      final other = vault.put(Entry('other'));
      final a = vault.put(Entry('keep 1'));
      final b = vault.put(Entry('keep 2'));
      final c = vault.put(Entry('keep 3'));
      vault.enqueue(b);
      var notifications = 0;
      vault.addListener(() => notifications++);
      final filtered = vault.search(query: 'keep');
      vault.selectAll([...filtered, Entry('foreign')]);
      expect(vault.selectionCount, 3);
      expect(vault.isSelected(other), isFalse);
      expect(vault.enqueueSelection(filtered), 2);
      expect(vault.queue, [b, c, a]);
      expect(vault.selecting, isFalse);
      expect(notifications, 1);
      vault
        ..selectAll(vault.entries)
        ..retainSelection(filtered)
        ..toggleSelection(c);
      expect(() => vault.moveSelection('Missing'), throwsVaultError);
      expect(vault.selectionCount, 2);
      expect(notifications, 1);
      vault.moveSelection('Work');
      expect(vault.search(view: Shelf.folder, folder: 'Work'), [b, a]);
      expect(vault.selecting, isFalse);
      expect(notifications, 2);
    });

    test('delete compacts the queue, releases payloads and dedup keys', () {
      final vault = Vault();
      final a = vault.put(Entry('first'));
      final saved = vault.put(Entry('first', snippet: true));
      final image = vault.put(Entry('', png: Uint8List(64)));
      vault
        ..enqueue(image)
        ..enqueue(saved)
        ..enqueue(a)
        ..toggleSelection(image)
        ..toggleSelection(a);
      var notifications = 0;
      vault.addListener(() => notifications++);
      vault.deleteSelection();
      expect(notifications, 1);
      expect(vault.entries, [saved]);
      expect(vault.bytes, saved.size);
      expect(vault.queue, [saved]);
      expect(vault.capture('first', Origin.share), isNot(same(a)));
    });

    test('combine checks UTF-16 and separator limits, excludes non-text', () {
      final vault = Vault();
      final a = vault.put(Entry('a' * 131069));
      final b = vault.put(Entry('🍀'));
      vault.selectAll([a, b]);
      expect(vault.combinedSelection(vault.entries, '\n'), '🍀\n${a.body}');
      expect(
        () => vault.combinedSelection(vault.entries, ', '),
        throwsVaultError,
      );
      for (final invalid in [
        Entry('', png: Uint8List(1)),
        Entry('{{name}}', snippet: true),
      ]) {
        vault.selectAll([b, vault.put(invalid)]);
        expect(
          () => vault.combinedSelection(vault.entries, ''),
          throwsVaultError,
        );
      }
    });

    test(
      'eviction, edits, removal, navigation and clear release selections',
      () {
        final vault = Vault(maxCount: 2);
        final a = vault.put(Entry('a'));
        final b = vault.put(Entry('b'));
        vault.selectAll(vault.entries);
        final revision = vault.selectionRevision;
        final c = vault.put(Entry('c'));
        expect(vault.selectionRevision, isNot(revision));
        expect(vault.isSelected(a), isFalse);
        vault.put(Entry('updated'), replacing: b);
        expect(vault.selectionCount, 0);
        vault
          ..toggleSelection(c)
          ..remove(c)
          ..toggleSelection(c);
        expect(vault.selectionCount, 0);
        var notifications = 0;
        vault.addListener(() => notifications++);
        vault
          ..selectAll(vault.entries)
          ..resetSelection();
        expect(vault.selecting, isFalse);
        expect(notifications, 0);
        vault
          ..selectAll(vault.entries)
          ..clear();
        expect(vault.selecting, isFalse);
        expect(vault.selectionCount, 0);
        expect(notifications, 1);
      },
    );
  });

  group('history and snippets', () {
    test('exact recapture promotes and restores the original without a second charge', () {
      final vault = Vault();
      final first = vault.put(
        Entry('note', title: 'Memo', time: DateTime(2000))
          ..pinned = true
          ..archived = true,
      );
      vault.enqueue(first);
      final spaced = vault.capture('note ', Origin.clipboard);
      final bytes = vault.bytes;
      expect(vault.capture('note', Origin.peer), same(first));
      expect(vault.entries, [first, spaced]);
      expect(vault.queue, [first]);
      expect(first.recent.isAfter(first.created), isTrue);
      expect(first.archived, isFalse);
      expect(first.pinned, isTrue);
      expect(vault.bytes, bytes);
      expect(() => vault.put(Entry('note')), throwsVaultError);
    });

    test('blank and oversized text never enter history', () {
      final vault = Vault();
      expect(() => vault.capture(' \n\t', Origin.clipboard), throwsVaultError);
      expect(() => vault.put(Entry('a' * 131073)), throwsVaultError);
      expect(vault.entries, isEmpty);
      expect(vault.bytes, 0);
    });

    test('snippets sharing text do not shadow or delete a history record', () {
      final vault = Vault();
      final first = vault.put(Entry('Thanks', snippet: true));
      final clip = vault.capture('Thanks', Origin.clipboard);
      final second = vault.put(Entry('Thanks', snippet: true));
      expect(vault.search(view: Shelf.snippets), [second, first]);
      expect(vault.search(query: 'type:snippet'), [second, first]);
      vault.remove(first);
      expect(vault.capture('Thanks', Origin.peer), same(clip));
      expect(vault.entries, [clip, second]);
    });

    test('template fields are distinct; built-ins and literal values expand once', () {
      final template = Template(
        '{{ user.name }} {{user.name}} {{missing}} {{clipboard}} '
        '{{date}} {{time}} {{datetime}} {{uuid}} {{uuid}}',
      );
      expect(template.fields, {'user.name', 'missing'});
      final text = template.expand({
        'user.name': 'Ada',
        'clipboard': '{{date}}',
        'date': 'ignored',
      }, now: DateTime(2025, 2, 3, 4, 5, 6));
      final uuid = text.split(' ').last;
      expect(
        uuid,
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          ),
        ),
      );
      expect(
        text,
        'Ada Ada {{missing}} {{date}} 2025-02-03 04:05:06 2025-02-03 04:05:06 $uuid $uuid',
      );
    });

    test('expanded length limit counts repeated slots', () {
      final template = Template('{{x}}{{x}}');
      expect(template.expand({'x': 'a' * 65536}), hasLength(131072));
      expect(() => template.expand({'x': 'a' * 65537}), throwsVaultError);
    });
  });

  group('queue', () {
    test('ignores foreign, repeated and out-of-bounds moves; removal unlinks clips', () {
      final vault = Vault();
      final a = vault.put(Entry('a'));
      final b = vault.put(Entry('b'));
      vault
        ..enqueue(a)
        ..enqueue(b)
        ..enqueue(a)
        ..enqueue(Entry('other'))
        ..shift(a, -1)
        ..shift(b, 1);
      expect(vault.queue, [a, b]);
      vault.shift(b, -1);
      expect(vault.queue, [b, a]);
      vault
        ..remove(b)
        ..enqueue(b);
      expect(vault.queue, [a]);
      vault.clearQueue();
      expect(vault.queue, isEmpty);
      expect(vault.entries, [a]);
    });

    test(
      'edits preserve queue position and flags and replace the dedup key',
      () {
        final vault = Vault();
        final a = vault.put(
          Entry('first')
            ..pinned = true
            ..favourite = true
            ..archived = true,
        );
        final b = vault.put(Entry('second'));
        vault
          ..enqueue(a)
          ..enqueue(b);
        expect(
          () => vault.put(Entry('second'), replacing: a),
          throwsVaultError,
        );
        expect(vault.queue, [a, b]);
        final edited = vault.put(Entry('edited'), replacing: a);
        expect(vault.queue, [edited, b]);
        expect(edited.pinned && edited.favourite && edited.archived, isTrue);
        expect(vault.capture('edited', Origin.clipboard), same(edited));
        expect(vault.capture('first', Origin.clipboard), isNot(same(a)));
        expect(vault.entries, hasLength(3));
        expect(() => vault.put(Entry('stale'), replacing: a), throwsVaultError);
      },
    );
  });

  group('capacity', () {
    test(
      'evicts the least recent unprotected clip and releases its dedup key',
      () {
        final vault = Vault(maxCount: 10)..addFolder('Work');
        final saved = [
          Entry('pin')..pinned = true,
          Entry('star')..favourite = true,
          Entry('archive')..archived = true,
          Entry('snippet', snippet: true),
          Entry('folder', folder: 'Work'),
          Entry('tag', tags: ['keep']),
          Entry('queued'),
        ];
        for (final clip in saved) {
          vault.put(clip);
        }
        vault.enqueue(saved.last);
        final a = vault.put(Entry('a'));
        final b = vault.put(Entry('b'));
        final c = vault.put(Entry('c'));
        vault.capture('a', Origin.clipboard);
        final d = vault.put(Entry('d'));
        expect(vault.entries, [d, a, c, ...saved.reversed]);
        final next = vault.capture('b', Origin.clipboard);
        expect(next, isNot(same(b)));
        expect(vault.entries, [next, d, a, ...saved.reversed]);
      },
    );

    test('byte budget includes image bytes and metadata and may evict multiple clips', () {
      final vault = Vault(maxBytes: 12);
      vault
        ..put(Entry('aa'))
        ..put(Entry('bb'));
      final image = vault.put(
        Entry('', png: Uint8List(6), title: 'AB', tags: ['C']),
      );
      expect(vault.entries, [image]);
      expect(vault.bytes, 12);
      vault.remove(image);
      expect(vault.bytes, 0);
    });

    test(
      'failed growth does not partially evict or corrupt queue or index',
      () {
        final vault = Vault(maxBytes: 12);
        final first = vault.put(Entry('aa'));
        final saved = vault.put(Entry('bb')..pinned = true);
        final last = vault.put(Entry('cc'));
        vault.enqueue(last);
        expect(
          () => vault.put(Entry('12345'), replacing: last),
          throwsVaultError,
        );
        expect(vault.entries, [last, saved, first]);
        expect(vault.queue, [last]);
        expect(vault.bytes, 12);
        expect(vault.capture('aa', Origin.share), same(first));
        final edit = vault.put(Entry('1234'), replacing: last);
        expect(vault.entries, [edit, saved]);
        expect(vault.queue, [edit]);
        expect(vault.bytes, 12);
      },
    );
  });

  test('classifies structured clips and rejects malformed lookalikes', () {
    const cases = {
      ' #Fa0 ': Kind.color,
      '#abcdz': Kind.text,
      '+1 (555) 123-4567': Kind.phone,
      'a+b@example.org': Kind.email,
      'HTTPS://example.org/page?q=1': Kind.link,
      'https:///path': Kind.text,
      '[{"count": 2}]': Kind.json,
      '{oops}': Kind.text,
      'const n = 42;': Kind.code,
      'ordinary sentence': Kind.text,
    };
    cases.forEach((text, kind) => expect(classify(text), kind, reason: text));
    expect(Entry('#fff', png: Uint8List(2)).kind, Kind.image);
  });

  test(
    'passive privacy heuristic flags sensitive patterns, not ordinary prose',
    () {
      for (final text in [
        ' 123456 ',
        '4111 1111 1111 1111',
        'API_KEY = demo',
        'Password: example',
        'Your verification code is ready',
        'Bearer demo',
        '-----BEGIN PRIVATE KEY-----',
        'x' * 43,
      ]) {
        expect(sensitive(text), isTrue, reason: text);
      }
      for (final text in [
        '123',
        'hotpot recipe',
        'reset your password',
        'https://example.org',
      ]) {
        expect(sensitive(text), isFalse, reason: text);
      }
    },
  );

  group('folders and session', () {
    test(
      'routing respects explicit folders and follows rename and deletion',
      () {
        final vault = Vault()
          ..addFolder(' Links ')
          ..addFolder('Other')
          ..route(Kind.link, 'Links');
        expect(() => vault.addFolder('links'), throwsVaultError);
        expect(
          () => vault.put(Entry('note', folder: 'Missing')),
          throwsVaultError,
        );
        final auto = vault.capture('https://a.example', Origin.clipboard);
        final manual = vault.capture(
          'https://b.example',
          Origin.share,
          folder: 'Other',
        );
        expect(auto.folder, 'Links');
        vault.addFolder('Reading', replacing: 'Links');
        expect(vault.folders, ['Reading', 'Other']);
        expect(vault.rule(Kind.link), 'Reading');
        expect(auto.folder, 'Reading');
        expect(
          vault.capture('https://c.example', Origin.peer).folder,
          'Reading',
        );
        vault.removeFolder('Reading');
        expect(vault.rule(Kind.link), isNull);
        expect(auto.folder, isNull);
        expect(manual.folder, 'Other');
        expect(vault.entries, hasLength(3));
      },
    );

    test(
      'clear resets protected clips, queue, rules, bytes and dedup state',
      () {
        final vault = Vault()
          ..addFolder('Saved')
          ..route(Kind.text, 'Saved');
        final clip = vault.capture('memo', Origin.clipboard);
        vault
          ..enqueue(clip)
          ..put(Entry('template', snippet: true))
          ..clear();
        expect(vault.entries, isEmpty);
        expect(vault.queue, isEmpty);
        expect(vault.folders, isEmpty);
        expect(vault.rule(Kind.text), isNull);
        expect(vault.bytes, 0);
        final fresh = vault.capture('memo', Origin.peer);
        expect(fresh, isNot(same(clip)));
        expect(fresh.folder, isNull);
        expect(vault.bytes, 8);
      },
    );
  });
}
