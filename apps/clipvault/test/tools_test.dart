import 'dart:convert';

import 'package:clipvault/tools.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

Future<Future<String?> Function()> _open(
  WidgetTester tester,
  String source, {
  bool dark = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? ThemeData.dark() : ThemeData.light(),
      home: const Scaffold(body: SizedBox()),
    ),
  );
  final result = textTools(tester.element(find.byType(Scaffold)), source);
  await tester.pumpAndSettle();
  return () => result;
}

String _preview(WidgetTester tester) =>
    tester.widget<SelectableText>(find.byType(SelectableText)).data!;

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'chains text operations, resets and returns only on confirmation',
    (tester) async {
      const text = '  Bee\r\nant\r\nBee\r\n';
      final result = await _open(tester, text);
      await _tap(tester, 'Trim');
      await _tap(tester, 'Lowercase');
      await _tap(tester, 'Remove duplicates');
      expect(_preview(tester), 'bee\r\nant');
      await _tap(tester, 'Reset');
      expect(_preview(tester), text);
      await _tap(tester, 'Uppercase');
      await _tap(tester, 'Sort lines');
      await _tap(tester, 'Copy result');
      expect(await result(), '  BEE\r\nANT\r\nBEE\r\n');
    },
  );

  testWidgets('literal case-sensitive replacement and null on dismissal', (
    tester,
  ) async {
    final result = await _open(tester, 'a.* A.* a.*');
    await _tap(tester, 'Replace');
    await _tap(tester, 'Replace all');
    expect(find.text('Enter text to find.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'a.*');
    await tester.enterText(find.byType(TextField).last, r'$1');
    await _tap(tester, 'Replace all');
    expect(_preview(tester), r'$1 A.* $1');
    final close = find.byTooltip('Close');
    await tester.ensureVisible(close);
    await tester.pumpAndSettle();
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(await result(), isNull);
  });

  testWidgets(
    'bounds replacements, leaves preview intact and returns full text',
    (tester) async {
      final text = 'a' * 5000;
      final result = await _open(tester, text);
      expect(find.textContaining('Preview shortened'), findsOneWidget);
      await _tap(tester, 'Replace');
      await tester.enterText(find.byType(TextField).first, 'a');
      await tester.enterText(find.byType(TextField).last, 'b' * 100);
      await _tap(tester, 'Replace all');
      expect(find.textContaining('exceeds'), findsOneWidget);
      expect(_preview(tester), 'a' * 4096);
      await _tap(tester, 'Reset');
      await _tap(tester, 'Text');
      await _tap(tester, 'Uppercase');
      await _tap(tester, 'Copy result');
      expect(await result(), text.toUpperCase());
    },
  );

  testWidgets(
    'JSON whitespace tools preserve escape sequences, repeated keys and numbers',
    (tester) async {
      const compact =
          r'{"x":[{},[],1.000e+20,"a \" , : [ ]"],"x":123456789012345678901}';
      await _open(tester, compact);
      await _tap(tester, 'JSON');
      await _tap(tester, 'Validate');
      expect(find.text('Valid JSON'), findsOneWidget);
      await _tap(tester, 'Format');
      expect(_preview(tester), startsWith('{\n  "x": [\n    {},\n    [],'));
      expect(jsonDecode(_preview(tester)), jsonDecode(compact));
      await _tap(tester, 'Minify');
      expect(_preview(tester), compact);
    },
  );

  testWidgets('invalid JSON reports an error without returning stale output', (
    tester,
  ) async {
    await _open(tester, 'not json');
    await _tap(tester, 'JSON');
    await _tap(tester, 'Format');
    expect(find.textContaining('Invalid JSON'), findsOneWidget);
    expect(_preview(tester), 'not json');
    await _tap(tester, 'Copy result');
    expect(find.byType(Dialog), findsOneWidget);
  });

  testWidgets('URL cleanup retains untouched query pairs, escapes and fragment', (
    tester,
  ) async {
    const url =
        'https://Example.org/x?UTM_source=app&x=a+b&gclid=A&x=%2f&flag&%66bclid=B#?utm_id=t';
    const clean = 'https://Example.org/x?x=a+b&x=%2f&flag#?utm_id=t';
    await _open(tester, url);
    await _tap(tester, 'URL');
    await _tap(tester, 'Clean URL');
    expect(_preview(tester), clean);
    await _tap(tester, 'Encode component');
    expect(_preview(tester), Uri.encodeComponent(clean));
    await _tap(tester, 'Decode component');
    expect(_preview(tester), clean);
  });

  testWidgets('oversized clips do not render a preview or enable copying', (
    tester,
  ) async {
    await _open(tester, 'x' * 131073);
    expect(find.textContaining('131,072'), findsOneWidget);
    expect(find.byType(SelectableText), findsNothing);
    expect(find.text('Copy result'), findsNothing);
  });

  testWidgets(
    'formatting has a depth budget and preserves the original on error',
    (tester) async {
      final text = '${'[' * 65}0${']' * 65}';
      await _open(tester, text);
      await _tap(tester, 'JSON');
      await _tap(tester, 'Format');
      expect(find.textContaining('64 nested levels'), findsOneWidget);
      expect(_preview(tester), text);
    },
  );

  testWidgets('binary Base64 is not treated as UTF-8 text', (tester) async {
    await _open(tester, '/w==');
    await _tap(tester, 'Base64');
    await _tap(tester, 'Decode UTF-8');
    expect(find.textContaining('Use valid Base64'), findsOneWidget);
    expect(_preview(tester), '/w==');
  });

  testWidgets('malformed URL and Base64 fail clearly', (tester) async {
    await _open(tester, '%FF');
    await _tap(tester, 'URL');
    await _tap(tester, 'Decode component');
    expect(find.textContaining('Invalid URL encoding'), findsOneWidget);
    await _tap(tester, 'Clean URL');
    expect(find.textContaining('HTTP or HTTPS'), findsOneWidget);
    await _tap(tester, 'Base64');
    await _tap(tester, 'Decode UTF-8');
    expect(find.textContaining('Use valid Base64'), findsOneWidget);
    expect(_preview(tester), '%FF');
  });

  testWidgets('UTF-8 round trip and QR preview fit a narrow dark dialog', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const text = '\ufeffé 🌱';
    await _open(tester, text, dark: true);
    expect(find.textContaining('2 words · 1 line · 10 bytes'), findsOneWidget);
    await _tap(tester, 'Base64');
    await _tap(tester, 'Encode UTF-8');
    expect(_preview(tester), base64Encode(utf8.encode(text)));
    await _tap(tester, 'Decode UTF-8');
    expect(_preview(tester), text);
    await _tap(tester, 'QR');
    expect(find.byType(QrImageView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('QR budget is measured in bytes, not characters', (tester) async {
    await _open(tester, 'é' * 257);
    await _tap(tester, 'QR');
    expect(find.byType(QrImageView), findsNothing);
    expect(find.textContaining('512 bytes'), findsOneWidget);
  });
}
