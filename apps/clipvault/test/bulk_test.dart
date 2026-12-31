import 'package:clipvault/main.dart';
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

Future<void> press(WidgetTester t, Finder target) async {
  await t.tap(target);
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late String clipboard;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, (m) async {
      if (m.method == 'Clipboard.getData') return {'text': clipboard};
      if (m.method == 'Clipboard.setData') {
        clipboard = (m.arguments as Map)['text'] as String;
      }
      return null;
    });
  });
  tearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );

  testWidgets(
    'phone: highlight, combine filtered results and confirm deletion',
    (t) async {
      await launch(t, const Size(320, 640));
      for (final text in ['Unrelated', 'One cat', 'Two CAT']) {
        clipboard = text;
        await press(t, find.byTooltip('Paste text'));
      }
      expect(find.text('Today'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, 'cat');
      await t.pump(const Duration(milliseconds: 120));
      await t.pumpAndSettle();
      final label = t.widget<Text>(find.text('Two CAT'));
      final spans = (label.textSpan! as TextSpan).children!;
      expect(spans.last.toPlainText(), 'CAT');
      expect(spans.last.style!.backgroundColor, isNotNull);
      await press(t, find.text('Select'));
      await press(t, find.text('Select all'));
      expect(find.text('2 selected'), findsOneWidget);
      await press(t, find.byTooltip('Selection actions'));
      await press(t, find.text('Combine and copy'));
      await press(t, find.text('New line'));
      expect(clipboard, 'Two CAT\nOne cat');
      await t.longPress(find.text('One cat'));
      await t.pumpAndSettle();
      await press(t, find.text('Two CAT'));
      await press(t, find.byTooltip('Selection actions'));
      await press(t, find.text('Delete selected'));
      await press(t, find.text('Cancel'));
      expect(find.text('2 selected'), findsOneWidget);
      await press(t, find.byTooltip('Selection actions'));
      await press(t, find.text('Delete selected'));
      await press(t, find.text('Delete'));
      await press(t, find.text('Reset filters'));
      expect(find.text('Unrelated'), findsOneWidget);
      expect(find.text('One cat'), findsNothing);
      expect(find.text('Two CAT'), findsNothing);
    },
  );

  testWidgets('desktop: move to folder, enqueue, then reorder normally', (
    t,
  ) async {
    await launch(t, const Size(1280, 840));
    await press(t, find.text('Create folder'));
    await t.enterText(find.byType(TextField).last, 'Project');
    await press(t, find.text('Create'));
    await press(t, find.text('History'));
    for (final text in ['First clip', 'Second clip']) {
      clipboard = text;
      await press(t, find.text('Paste'));
    }
    await press(t, find.text('Select'));
    await press(t, find.text('Select all'));
    await press(t, find.byTooltip('Move to folder'));
    await press(
      t,
      find.descendant(
        of: find.byType(SimpleDialog),
        matching: find.text('Project'),
      ),
    );
    await press(t, find.text('Select'));
    await press(t, find.text('Select all'));
    await press(t, find.byTooltip('Add to paste queue'));
    await press(t, find.text('Paste queue'));
    expect(find.text('Today'), findsNothing);
    await press(t, find.byTooltip('Move up'));
    await press(t, find.text('Copy next'));
    expect(clipboard, 'First clip');
    await press(t, find.text('Copy next'));
    expect(clipboard, 'Second clip');
  });
}
