import 'package:clipvault/main.dart';
import 'package:clipvault/vault.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> launch(WidgetTester t, Size size) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(() {
    t.view.resetPhysicalSize();
    t.view.resetDevicePixelRatio();
  });
  await t.pumpWidget(const ProviderScope(child: ClipVault()));
  await t.pumpAndSettle();
}

Future<void> press(WidgetTester t, Finder f) async {
  await t.ensureVisible(f.first);
  await t.tap(f.first);
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late String system;
  int reads = 0;
  setUp(() {
    reads = 0;
    system = 'Session input';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (m) async {
          if (m.method == 'Clipboard.getData') {
            reads++;
            return {'text': system};
          }
          if (m.method == 'Clipboard.setData') {
            system = (m.arguments as Map)['text'] as String;
          }
          return null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });
  testWidgets('wide: manual capture, pin, favourite, queue, search and reset', (
    t,
  ) async {
    await launch(t, const Size(1280, 830));
    expect(reads, 0);
    await press(t, find.text('Paste text'));
    expect(reads, 1);
    await press(t, find.byTooltip('Pin'));
    await press(t, find.byTooltip('Add favourite'));
    await press(t, find.text('Add to paste queue'));
    await press(t, find.text('Pinned'));
    expect(find.text('Session input'), findsWidgets);
    await t.enterText(find.byType(TextField).first, 'type:link');
    await t.pump(const Duration(milliseconds: 120));
    await t.pumpAndSettle();
    expect(find.text('No matching clips'), findsOneWidget);
    await press(t, find.text('Paste queue'));
    system = '';
    await press(t, find.text('Copy next'));
    expect(system, 'Session input');
    await press(t, find.text('Favourites'));
    await press(t, find.byTooltip('Clear session'));
    await press(t, find.text('Clear session'));
    expect(find.text('Your clipboard, for this session'), findsOneWidget);
    expect(system, 'Session input');
  });
  testWidgets('phone: write, preview and copy, navigate to folders', (t) async {
    await launch(t, const Size(360, 732));
    await press(t, find.text('Write a clip'));
    await t.enterText(
      find
          .descendant(of: find.byType(Dialog), matching: find.byType(TextField))
          .at(1),
      'Typed on mobile',
    );
    await press(t, find.text('Save'));
    await press(t, find.text('Typed on mobile'));
    await press(t, find.text('Copy to clipboard'));
    expect(system, 'Typed on mobile');
    expect(reads, 0);
    await press(t, find.text('More'));
    await press(t, find.text('Create folder'));
    await t.enterText(find.byType(TextField).last, 'Folder A');
    await press(t, find.text('Create'));
    expect(find.text('Folder A'), findsOneWidget);
  });
  testWidgets('small display: fill a custom snippet', (t) async {
    await launch(t, const Size(320, 630));
    await press(t, find.text('Snippets'));
    await press(t, find.text('Create snippet'));
    await t.enterText(
      find
          .descendant(of: find.byType(Dialog), matching: find.byType(TextField))
          .at(1),
      'Hello {{recipient}}!',
    );
    await press(t, find.text('Save'));
    await press(t, find.byTooltip('Use snippet'));
    await t.enterText(find.byType(TextField).last, 'world');
    await t.pumpAndSettle();
    expect(find.text('Hello world!'), findsOneWidget);
    await press(t, find.text('Use snippet'));
    expect(system, 'Hello world!');
  });
  testWidgets('pairing never reads clipboard and does not connect by default', (
    t,
  ) async {
    await launch(t, const Size(800, 700));
    await press(t, find.text('Pair device'));
    expect(find.text('Disconnected'), findsOneWidget);
    await press(t, find.text('Generate invite'));
    expect(reads, 0);
    expect(system, 'Session input');
  });
  testWidgets(
    'quick access: arrow selection and enter copy without a new capture',
    (t) async {
      await launch(t, const Size(1280, 840));
      await press(t, find.text('Paste text'));
      system = 'Next clip';
      await press(t, find.text('Paste'));
      await press(t, find.textContaining('Quick access'));
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pumpAndSettle();
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(system, 'Session input');
      expect(reads, 2);
    },
  );
  testWidgets('disposing the session does not recover history on next launch', (
    t,
  ) async {
    await launch(t, const Size(385, 710));
    await press(t, find.text('Paste text'));
    expect(find.text('Session input'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await t.pumpWidget(const ProviderScope(child: ClipVault()));
    await t.pumpAndSettle();
    expect(find.text('Session input'), findsNothing);
    expect(reads, 1);
  });
  test('URLs and structured content containing emails keep type', () {
    expect(classify('https://example.org/a@b.com'), Kind.link);
    expect(classify('{"email":"a@example.org"}'), Kind.json);
  });
  test(
    'same object update preserves queue, expansion measured at final size',
    () {
      final v = Vault();
      final e = v.put(Entry('one'));
      v.enqueue(e);
      v.put(e, replacing: e);
      expect(v.queue, [e]);
      expect(
        Template('{{a}}{{b}}').expand({'a': 'z' * 131072, 'b': ''}).length,
        131072,
      );
    },
  );
}
