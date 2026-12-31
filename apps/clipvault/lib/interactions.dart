part of 'main.dart';

extension _Actions on _Space {
  Future<bool> confirm(
    String title,
    String info,
    String action, {
    bool danger = false,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(info),
        scrollable: true,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: danger
                ? FilledButton.styleFrom(
                    backgroundColor: context.colors.error,
                    foregroundColor: context.colors.onError,
                  )
                : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return mounted && result == true;
  }

  Future<void> startShare() async {
    final epoch = generation;
    try {
      final text = await bridge.invokeMethod<String>('takeShared');
      if (mounted && epoch == generation && text != null) {
        receive(text, Origin.share);
      }
    } on PlatformException {
      message('Unable to receive shared text.');
    } on MissingPluginException {
      return;
    }
  }

  void receive(String text, Origin origin) {
    if (!mounted) return;
    try {
      final e = vault.capture(text, origin);
      if (origin == Origin.share) reveal(e);
      if (origin == Origin.peer) message('Received text from paired device.');
    } on VaultError catch (error) {
      message(error.message);
    }
  }

  Future<void> paste({bool passive = false}) async {
    final epoch = generation;
    final ticket = ++passiveRead;
    final submit = passive ? null : link.pasteSender;
    try {
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (!mounted || epoch != generation) return;
      if (passive &&
          (!watching ||
              ticket != passiveRead ||
              text == null ||
              text.length > 131072 ||
              text.trim().isEmpty ||
              sensitive(text) ||
              text.hashCode == ownWrite && ownAge.elapsedMilliseconds < 1600)) {
        return;
      }
      if (text == null || text.trim().isEmpty) {
        message('No text available. Try pasting into New clip.');
        return;
      }
      final e = vault.capture(
        text,
        Origin.clipboard,
        folder: passive ? null : folder,
      );
      if (!passive) {
        reveal(e);
        if (submit == null) {
          message('Added to this session');
        } else if (sensitive(text)) {
          message('Looks sensitive. Kept local only.');
        } else {
          final sent = await submit(text);
          if (mounted && generation == epoch) {
            message(
              sent
                  ? 'Added and sent to relay'
                  : 'Kept local. Check pairing and the 64 KiB limit.',
            );
          }
        }
      }
    } on VaultError catch (error) {
      message(error.message);
    } catch (_) {
      if (!passive) {
        message('Clipboard access denied. Paste into New clip instead.');
      }
    }
  }

  Future<void> pastePicture() async {
    final epoch = generation;
    try {
      final png = await PictureIO.read();
      if (!mounted || epoch != generation) return;
      if (png == null) {
        message('No PNG on the clipboard.');
        return;
      }
      reveal(
        vault.put(
          Entry('', png: png, folder: folder, origin: Origin.clipboard),
        ),
      );
    } on VaultError catch (error) {
      message(error.message);
    } catch (_) {
      message('Could not read PNG. Check permissions and the 4 MiB limit.');
    }
  }

  Future<bool> write(String text) async {
    try {
      if (text.length > 131072) {
        throw const VaultError('Result is too long to copy.');
      }
      if (watching) {
        ownWrite = text.hashCode;
        ownAge
          ..reset()
          ..start();
      }
      await Clipboard.setData(ClipboardData(text: text));
      message('Copied to clipboard');
      return true;
    } on VaultError catch (error) {
      message(error.message);
    } catch (_) {
      message('Unable to copy. Check clipboard permissions.');
    }
    return false;
  }

  Future<void> copy(Entry e, {bool advance = false}) async {
    final epoch = generation;
    final image = e.png;
    if (image != null) {
      try {
        await PictureIO.write(image);
        message('Image copied');
      } catch (_) {
        message('Could not copy the image.');
        return;
      }
    } else {
      final text = e.snippet ? await fillSnippet(context, e) : e.body;
      if (text == null ||
          !mounted ||
          epoch != generation ||
          !await write(text)) {
        return;
      }
    }
    if (advance && mounted && epoch == generation) vault.dequeue(e);
  }

  Future<void> edit([Entry? e]) async {
    final result = await editClip(
      context,
      vault,
      entry: e,
      folder: folder,
      snippet: view == Shelf.snippets,
    );
    if (result != null && mounted) reveal(result);
  }

  Future<void> joinQueue() async {
    final separator = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Combine with'),
        children: [
          for (final sep in {
            'New line': '\n',
            'Blank line': '\n\n',
            'Space': ' ',
            'Comma': ', ',
            'Nothing': '',
          }.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, sep.value),
              child: Text(sep.key),
            ),
        ],
      ),
    );
    if (!mounted || separator == null) return;
    if (vault.queue.fold<int>(
              0,
              (n, e) => n + e.body.length + separator.length,
            ) -
            separator.length >
        131072) {
      message('Combined text is too long.');
      return;
    }
    await write(vault.queue.map((e) => e.body).join(separator));
  }

  Future<String?> folderEditor([String? old]) async {
    var value = old ?? '';
    String? error;
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          void save() {
            try {
              vault.addFolder(value, replacing: old);
              Navigator.pop(ctx, value.trim());
            } on VaultError catch (err) {
              refresh(() => error = err.message);
            }
          }

          return AlertDialog(
            scrollable: true,
            title: Text(old == null ? 'Create folder' : 'Rename folder'),
            content: TextFormField(
              initialValue: old,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              decoration: InputDecoration(
                labelText: 'Folder name',
                errorText: error,
              ),
              maxLength: 48,
              onChanged: (v) => value = v,
              onFieldSubmitted: (_) => save(),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: save,
                child: Text(old == null ? 'Create' : 'Rename'),
              ),
            ],
          );
        },
      ),
    );
    if (result != null && mounted) go(Shelf.folder, name: result);
    return result;
  }

  Future<void> removeFolder() async {
    final name = folder;
    if (name != null &&
        await confirm(
          'Remove folder?',
          'Clips will be kept. Rules for this folder will be removed.',
          'Remove',
          danger: true,
        )) {
      vault.removeFolder(name);
      go(Shelf.history);
    }
  }

  Future<void> toggleWatch() async {
    if (busy) return;
    if (!watching &&
        !await confirm(
          'Capture new copies?',
          'While ClipVault is open, it will read new text copies, even when minimised. Common codes and keys are skipped, but sensitive text can still be captured. Automatic captures stay on this device.',
          'Enable capture',
        )) {
      return;
    }
    if (!mounted) return;
    await nativeSwitch('watch', !watching);
  }

  Future<void> nativeSwitch(String key, bool enabled) async {
    if (busy) return;
    update(() => busy = true);
    if (!enabled && key == 'watch') {
      passiveRead++;
      watching = false;
    }
    try {
      if (await bridge.invokeMethod<bool>(key, enabled) != true) {
        throw StateError('Unavailable');
      }
      if (key == 'watch') {
        watching = enabled;
      } else if (key == 'tray') {
        tray = enabled;
      } else {
        hotkey = enabled;
      }
    } catch (_) {
      message(
        'System action unavailable. Check permissions or shortcut conflicts.',
      );
    } finally {
      update(() => busy = false);
    }
  }

  Future<void> clear() async {
    if (busy ||
        !await confirm(
          'Clear this session?',
          'Erase clips, snippets, folders and rules, stop capture and disconnect. Your system clipboard and any copies on other devices are not cleared.',
          'Clear session',
          danger: true,
        )) {
      return;
    }
    generation++;
    watching = false;
    ownWrite = null;
    link.disconnect();
    selected = null;
    vault.clear();
    go(Shelf.history);
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        await const MethodChannel('clipvault/picture')
            .invokeMethod<void>('clear');
      } on MissingPluginException {
        /* No native provider in widget tests. */
      } on PlatformException {
        message(
          'Session cleared. Android image grant may remain until expiry.',
        );
        return;
      }
    }
    if (!mounted) return;
    if (tray) await nativeSwitch('tray', false);
    if (desktop && mounted) await nativeSwitch('watch', false);
    if (hotkey && mounted) await nativeSwitch('hotkey', false);
    message('Session cleared');
  }

  void pair() => showPairing(context, link);
  void help() => showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: const Text('Search clips'),
      content: const Text(
        'Combine words and filters. Use quotes around phrases or folder names with spaces.\n\ntype:link   type:code   type:snippet\nis:pinned   is:favourite\nfolder:"name"   tag:name\ndevice:local   device:peer\nafter:YYYY-MM-DD   before:YYYY-MM-DD\n\nSearch looks inside text, names, tags and folders. Words with four or more characters also match one typo near the start of a clip.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Done'),
        ),
      ],
    ),
  );
  void settings() {
    showDialog<void>(
      context: context,
      builder: (ctx) => Consumer(
        builder: (ctx, ref, _) {
          final mode = ref.watch(_mode);
          ref.watch(_session);
          void close() => Navigator.pop(ctx);
          return AlertDialog(
            insetPadding: const EdgeInsets.all(14),
            scrollable: true,
            title: const Text('Preferences'),
            content: SizedBox(
              width: 416,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Session only',
                    style: TextStyle(
                      color: ctx.colors.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'No database or backups. Closing or reloading clears the workspace. The system clipboard and its history are managed separately.',
                    style: ctx.muted,
                  ),
                  const SizedBox(height: 14),
                  LinearProgressIndicator(value: vault.bytes / vault.maxBytes),
                  const SizedBox(height: 6),
                  Text(
                    '${vault.entries.length} / ${vault.maxCount} items  ·  ${(vault.bytes / 1048576).toStringAsFixed(2)} / 16 MiB payload',
                    style: ctx.muted,
                  ),
                  const SizedBox(height: 5),
                  Text(
                    'At capacity, the oldest unsaved clips go first.',
                    style: ctx.muted,
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<ThemeMode>(
                    initialValue: mode,
                    decoration: const InputDecoration(labelText: 'Appearance'),
                    items: [
                      for (final m in ThemeMode.values)
                        DropdownMenuItem(
                          value: m,
                          child: Text(
                            m.name[0].toUpperCase() + m.name.substring(1),
                          ),
                        ),
                    ],
                    onChanged: (m) {
                      if (m != null) ref.read(_mode.notifier).state = m;
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: dense,
                    title: const Text('Compact rows'),
                    onChanged: (v) {
                      update(() => dense = v);
                      close();
                    },
                  ),
                  if (desktop)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: watching,
                      title: const Text('Automatic text capture'),
                      onChanged: busy
                          ? null
                          : (_) {
                              close();
                              toggleWatch();
                            },
                    ),
                  if (hasTray)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: tray,
                      title: Text(
                        windows
                            ? 'Minimise to system tray'
                            : 'Show in menu bar',
                      ),
                      subtitle: const Text(
                        'Closing the window still ends the session.',
                      ),
                      onChanged: busy
                          ? null
                          : (v) {
                              close();
                              nativeSwitch('tray', v);
                            },
                    ),
                  if (windows)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: hotkey,
                      title: const Text('Global Ctrl + Alt + V'),
                      subtitle: const Text('Open Quick access'),
                      onChanged: busy
                          ? null
                          : (v) {
                              close();
                              nativeSwitch('hotkey', v);
                            },
                    ),
                  const Divider(),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.rule_folder_outlined),
                    title: const Text('Auto-file by type'),
                    subtitle: const Text('Route new clips to folders'),
                    onTap: () {
                      close();
                      rules();
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.manage_search_rounded),
                    title: const Text('Search syntax'),
                    onTap: () {
                      close();
                      help();
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.delete_sweep_outlined,
                      color: ctx.colors.error,
                    ),
                    title: Text(
                      'Clear session',
                      style: TextStyle(color: ctx.colors.error),
                    ),
                    onTap: () {
                      close();
                      clear();
                    },
                  ),
                ],
              ),
            ),
            actions: [TextButton(onPressed: close, child: const Text('Done'))],
          );
        },
      ),
    );
  }

  void rules() {
    if (vault.folders.isEmpty) {
      message('Create a folder first.');
      return;
    }
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Auto-file new clips'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Only applies when no folder was selected.',
                style: ctx.muted,
              ),
              for (final k in Kind.values)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: DropdownButtonFormField<String>(
                    decoration: InputDecoration(labelText: k.label),
                    isExpanded: true,
                    initialValue: vault.rule(k) ?? '',
                    items: [
                      const DropdownMenuItem(value: '', child: Text('Off')),
                      for (final f in vault.folders)
                        DropdownMenuItem(
                          value: f,
                          child: Text(f, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (value) =>
                        vault.route(k, value == '' ? null : value),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  Future<void> quick() async {
    final chosen = await showDialog<Entry>(
      context: context,
      builder: (_) => _Quick(vault),
    );
    if (chosen != null && mounted && vault.entries.contains(chosen)) {
      await copy(chosen);
    }
  }
}

class _Quick extends StatefulWidget {
  const _Quick(this.vault);
  final Vault vault;
  @override
  State<_Quick> createState() => _QuickState();
}

class _QuickState extends State<_Quick> {
  String query = '';
  int cursor = 0;
  final scroll = ScrollController();
  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.vault,
    builder: (ctx, _) {
      final all = widget.vault.search(query: query);
      final hits = [
        ...all.where((e) => e.pinned),
        ...all.where((e) => !e.pinned),
      ];
      void step(int d) {
        if (hits.isEmpty) return;
        setState(() => cursor = (cursor + d) % hits.length);
        scroll.jumpTo(
          (cursor * 56.0 - 84).clamp(0, scroll.position.maxScrollExtent),
        );
      }

      return Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: SizedBox(
          width: 500,
          height: 400,
          child: Column(
            children: [
              CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                      step(-1),
                  const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                      step(1),
                },
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: TextField(
                    autofocus: true,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    autocorrect: false,
                    inputFormatters: [LengthLimitingTextInputFormatter(200)],
                    decoration: const InputDecoration(
                      hintText: 'Quick access · Enter to copy',
                      prefixIcon: Icon(Icons.bolt_rounded),
                    ),
                    onSubmitted: (_) {
                      if (cursor < hits.length) {
                        Navigator.pop(ctx, hits[cursor]);
                      }
                    },
                    onChanged: (v) {
                      if (scroll.hasClients) scroll.jumpTo(0);
                      setState(() {
                        cursor = 0;
                        query = v;
                      });
                    },
                  ),
                ),
              ),
              Expanded(
                child: hits.isEmpty
                    ? const Center(child: Text('No matching clips'))
                    : ListView.builder(
                        controller: scroll,
                        itemExtent: 56,
                        itemCount: hits.length,
                        itemBuilder: (_, i) {
                          final e = hits[i];
                          return ListTile(
                            selected: i == cursor,
                            selectedTileColor: ctx.colors.primaryContainer,
                            leading: Icon(
                              e.pinned ? Icons.push_pin_outlined : e.kind.icon,
                            ),
                            title: Text(
                              e.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => Navigator.pop(ctx, e),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
