// Run via flutter test --no-pub benchmark/search.dart. Not bundled with the app.
import 'dart:math';

import 'package:clipvault/vault.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('warm 10k-clip model timings (diagnostic, not a release benchmark)', () {
    final rng = Random(21);
    final items = List.generate(
      10000,
      (n) =>
          '$n ${List.generate(10, (_) => rng.nextInt(1 << 30).toRadixString(36)).join(' ')}',
    );
    final store = Vault();
    final watch = Stopwatch()..start();
    for (final line in items) {
      store.capture(line, Origin.clipboard);
    }
    final insertMs = watch.elapsedMilliseconds;
    expect(store.entries.length, 10000);
    final durations = <String, int>{};
    for (final term in ['type:text', '27', 'inexist', 'folder:missing']) {
      final timings = <int>[];
      for (var i = 0; i < 31; i++) {
        watch.reset();
        final matches = store.search(query: term);
        timings.add(watch.elapsedMicroseconds);
        if (term == 'type:text') expect(matches.length, 10000);
      }
      timings.sort();
      durations[term] = timings[29];
    }
    // ignore: avoid_print
    print(
      '10k imports: $insertMs ms. Model search p95, microseconds: $durations',
    );
  });
}
