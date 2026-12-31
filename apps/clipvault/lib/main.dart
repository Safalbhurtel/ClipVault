import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:material_ui/material_ui.dart';

import 'editor.dart';
import 'live.dart';
import 'pairing.dart';
import 'picture_io.dart';
import 'tools.dart';
import 'vault.dart';

part 'workspace.dart';
part 'interactions.dart';
part 'library.dart';
part 'preview.dart';

void main() => runApp(const ProviderScope(child: ClipVault()));
final _mode = StateProvider<ThemeMode>((ref) => ThemeMode.system);
final _session = ChangeNotifierProvider<Vault>((ref) => Vault());
final _connection = ChangeNotifierProvider<LiveLink>((ref) => LiveLink());

class ClipVault extends ConsumerWidget {
  const ClipVault({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'ClipVault',
    theme: _theme(false),
    darkTheme: _theme(true),
    themeMode: ref.watch(_mode),
    home: const _Workspace(),
  );
}

ThemeData _theme(bool dark) {
  final primary = Color(dark ? 0xff89b4ff : 0xff1859da);
  final surface = Color(dark ? 0xff181a1f : 0xffffffff);
  final line = Color(dark ? 0xff30343c : 0xffe4e8ee);
  final ink = Color(dark ? 0xfff1f3f6 : 0xff19202d);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: primary,
        brightness: dark ? Brightness.dark : Brightness.light,
      ).copyWith(
        surface: surface,
        onSurface: ink,
        primary: primary,
        onPrimary: dark ? const Color(0xff0c224a) : Colors.white,
        primaryContainer: Color(dark ? 0xff1a3053 : 0xffe8f0ff),
        onPrimaryContainer: primary,
        surfaceContainerLow: Color(dark ? 0xff111318 : 0xfff6f8fb),
        surfaceContainerHighest: Color(dark ? 0xff252931 : 0xffedf0f6),
        onSurfaceVariant: Color(dark ? 0xffaab4c2 : 0xff5f6b80),
        outlineVariant: line,
        outline: Color(dark ? 0xff454b57 : 0xffd5dae4),
      );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(10));
  final outline = OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: BorderSide(color: scheme.outline),
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: surface,
    dividerColor: line,
    splashFactory: NoSplash.splashFactory,
    dividerTheme: DividerThemeData(color: line, space: 1, thickness: 1),
    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: surface,
      shape: shape.copyWith(side: BorderSide(color: line)),
      elevation: 5,
      shadowColor: Colors.black26,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: shape,
      showCloseIcon: true,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      border: outline,
      enabledBorder: outline,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: shape,
        minimumSize: const Size(48, 42),
        padding: const EdgeInsets.symmetric(horizontal: 16),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: shape,
        foregroundColor: ink,
        minimumSize: const Size(48, 42),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        side: BorderSide(color: scheme.outline),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: scheme.onSurfaceVariant,
        iconSize: 20,
        shape: shape,
      ),
    ),
  );
}

extension _Styles on BuildContext {
  ColorScheme get colors => Theme.of(this).colorScheme;
  TextStyle get muted =>
      TextStyle(fontSize: 13, color: colors.onSurfaceVariant);
}

extension _Section on Shelf {
  String get title => switch (this) {
    Shelf.queue => 'Paste queue',
    Shelf.history => 'History',
    _ => name[0].toUpperCase() + name.substring(1),
  };
  IconData get icon => switch (this) {
    Shelf.history => Icons.history_rounded,
    Shelf.pinned => Icons.push_pin_outlined,
    Shelf.favourites => Icons.star_border_rounded,
    Shelf.snippets => Icons.data_object_rounded,
    Shelf.queue => Icons.playlist_play_rounded,
    Shelf.archive => Icons.inventory_2_outlined,
    Shelf.folder => Icons.folder_outlined,
  };
}

extension _Category on Kind {
  String get label => switch (this) {
    Kind.json => 'JSON',
    Kind.color => 'Colour',
    _ => name[0].toUpperCase() + name.substring(1),
  };
  IconData get icon => switch (this) {
    Kind.text => Icons.notes_rounded,
    Kind.link => Icons.link_rounded,
    Kind.email => Icons.alternate_email,
    Kind.phone => Icons.phone_outlined,
    Kind.code => Icons.code,
    Kind.json => Icons.data_object,
    Kind.color => Icons.palette_outlined,
    Kind.image => Icons.image_outlined,
  };
}

class _Workspace extends ConsumerStatefulWidget {
  const _Workspace();
  @override
  ConsumerState<_Workspace> createState() => _Space();
}

class _Space extends ConsumerState<_Workspace> {
  final scaffold = GlobalKey<ScaffoldState>();
  final search = TextEditingController();
  final focus = FocusNode();
  final scroll = ScrollController();
  late final Vault vault = ref.read(_session);
  late final LiveLink link = ref.read(_connection);
  final bridge = const MethodChannel('clipvault/native');
  Timer? debounce;
  int generation = 0, passiveRead = 0;
  int? ownWrite;
  final ownAge = Stopwatch();
  bool watching = false,
      tray = false,
      hotkey = false,
      busy = false,
      oldest = false,
      dense = false;
  String? folder;
  Shelf view = Shelf.history;
  Kind? kind;
  Entry? selected;
  String query = '';
  late List<Entry> results;
  bool get apple =>
      !kIsWeb &&
      const [
        TargetPlatform.iOS,
        TargetPlatform.macOS,
      ].contains(defaultTargetPlatform);
  bool get hasTray => windows || apple && desktop;
  bool get windows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
  bool get desktop =>
      !kIsWeb &&
      const [
        TargetPlatform.windows,
        TargetPlatform.linux,
        TargetPlatform.macOS,
      ].contains(defaultTargetPlatform);
  bool get mac =>
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.iOS;
  bool get wide => MediaQuery.sizeOf(context).width >= 1050;
  bool get rail => MediaQuery.sizeOf(context).width >= 780;
  bool get filtered => kind != null || query.isNotEmpty;
  @override
  void initState() {
    super.initState();
    link.onText = (text) => receive(text, Origin.peer);
    if (!kIsWeb) {
      bridge.setMethodCallHandler((call) async {
        if (!mounted) return;
        switch (call.method) {
          case 'changed':
            if (watching) await paste(passive: true);
          case 'quick':
            if (hotkey && ModalRoute.of(context)?.isCurrent == true) quick();
          case 'shared':
            receive(call.arguments as String, Origin.share);
        }
      });
      if (defaultTargetPlatform == TargetPlatform.android) startShare();
    }
  }

  @override
  void dispose() {
    generation++;
    debounce?.cancel();
    focus.dispose();
    search.dispose();
    scroll.dispose();
    link.onText = null;
    if (!kIsWeb) {
      bridge.setMethodCallHandler(null);
      if (watching) bridge.invokeMethod<bool>('watch', false).ignore();
      if (tray) bridge.invokeMethod<bool>('tray', false).ignore();
      if (hotkey) bridge.invokeMethod<bool>('hotkey', false).ignore();
    }
    super.dispose();
  }

  void update(VoidCallback f) {
    if (mounted) setState(f);
  }

  void message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          width: rail ? 360 : null,
          content: Text(text),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  void go(Shelf next, {String? name, Entry? entry}) {
    vault.resetSelection();
    debounce?.cancel();
    search.clear();
    focus.unfocus();
    if (scroll.hasClients) scroll.jumpTo(0);
    update(() {
      view = next;
      folder = name;
      selected = entry;
      query = '';
      kind = null;
    });
  }

  void reveal(Entry e) {
    if (!mounted) return;
    if (!vault.search(view: view, folder: folder).contains(e)) {
      go(e.archived ? Shelf.archive : Shelf.history, entry: e);
    } else {
      go(view, name: folder, entry: e);
    }
  }

  void find() {
    focus.requestFocus();
    search.selection = TextSelection(
      baseOffset: 0,
      extentOffset: search.text.length,
    );
  }

  void filter(String text) {
    debounce?.cancel();
    debounce = Timer(const Duration(milliseconds: 85), () {
      if (scroll.hasClients) scroll.jumpTo(0);
      update(() {
        query = text.trim();
        selected = null;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(_session);
    ref.watch(_connection);
    results = vault.search(
      view: view,
      folder: folder,
      kind: kind,
      query: query,
      oldest: oldest,
    );
    final current = results.contains(selected) ? selected : results.firstOrNull;
    return CallbackShortcuts(
      bindings: {
        SingleActivator(LogicalKeyboardKey.keyF, control: !mac, meta: mac):
            find,
        SingleActivator(LogicalKeyboardKey.keyK, control: !mac, meta: mac):
            quick,
        SingleActivator(
          LogicalKeyboardKey.keyN,
          control: !mac,
          meta: mac,
        ): () =>
            edit(),
        if (!focus.hasFocus)
          SingleActivator(
            LogicalKeyboardKey.keyV,
            control: !mac,
            meta: mac,
          ): () =>
              paste(),
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            go(view, name: folder),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          key: scaffold,
          drawer: rail
              ? null
              : Drawer(
                  backgroundColor: context.colors.surfaceContainerLow,
                  child: SafeArea(child: sidebar(true)),
                ),
          body: SafeArea(
            child: Row(
              children: [
                if (rail) ...[
                  SizedBox(width: 222, child: sidebar(false)),
                  const VerticalDivider(width: 1),
                ],
                Expanded(
                  child: Column(
                    children: [
                      header(),
                      Expanded(
                        child: Row(
                          children: [
                            Expanded(child: library(current)),
                            if (wide && current != null) ...[
                              const VerticalDivider(width: 1),
                              SizedBox(
                                width: (MediaQuery.sizeOf(context).width * .32)
                                    .clamp(330, 580),
                                child: preview(current, false),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          bottomNavigationBar: rail || MediaQuery.sizeOf(context).height < 520
              ? null
              : bottom(),
        ),
      ),
    );
  }
}
