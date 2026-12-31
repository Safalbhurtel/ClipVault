part of 'main.dart';

extension _Preview on _Space {
  void open(Entry e) {
    if (wide) {
      update(() => selected = e);
    } else {
      showPreview(e);
    }
  }

  void showPreview(Entry e) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: context.colors.surface,
      showDragHandle: true,
      builder: (sheet) => FractionallySizedBox(
        heightFactor: .85,
        child: SafeArea(
          child: ListenableBuilder(
            listenable: Listenable.merge([vault, link]),
            builder: (_, _) => vault.entries.contains(e)
                ? preview(e, true)
                : Center(
                    child: TextButton(
                      onPressed: () => Navigator.pop(sheet),
                      child: const Text('Close preview'),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget preview(Entry e, bool modal) {
    final c = context.colors;
    final image = e.png;
    final queued = vault.queue.contains(e);
    void leave() {
      if (modal) Navigator.pop(context);
    }

    Widget action(
      IconData icon,
      String name,
      VoidCallback call, {
      Color? color,
    }) => ListTile(
      leading: Icon(icon, color: color, size: 20),
      textColor: color,
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: const EdgeInsets.symmetric(horizontal: 6),
      title: Text(name, style: const TextStyle(fontSize: 14)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      onTap: call,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(21, 4, 10, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  e.snippet ? 'Snippet' : e.kind.label,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                tooltip: e.pinned ? 'Unpin' : 'Pin',
                onPressed: () => vault.change(e, (e) => e.pinned = !e.pinned),
                icon: Icon(
                  e.pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                  color: e.pinned ? c.primary : null,
                ),
              ),
              IconButton(
                tooltip: e.favourite ? 'Remove favourite' : 'Add favourite',
                onPressed: () =>
                    vault.change(e, (e) => e.favourite = !e.favourite),
                icon: Icon(
                  e.favourite ? Icons.star_rounded : Icons.star_border_rounded,
                  color: e.favourite ? const Color(0xffe9a126) : null,
                ),
              ),
              IconButton(
                tooltip: 'Edit',
                onPressed: () {
                  leave();
                  edit(e);
                },
                icon: const Icon(Icons.edit_outlined),
              ),
              if (modal)
                IconButton(
                  tooltip: 'Close preview',
                  onPressed: leave,
                  icon: const Icon(Icons.close),
                ),
            ],
          ),
        ),
        const Divider(),
        Expanded(
          child: ListView(
            key: ObjectKey(e),
            padding: const EdgeInsets.fromLTRB(21, 18, 21, 12),
            children: [
              if (e.title.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    e.title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              if (image == null)
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: c.surfaceContainerLow,
                    border: Border.all(color: c.outlineVariant),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * .36,
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      e.body,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.55,
                        fontFamily: e.kind == Kind.code || e.kind == Kind.json
                            ? 'monospace'
                            : null,
                      ),
                    ),
                  ),
                )
              else
                SizedBox(
                  height: 230,
                  child: InteractiveViewer(
                    child: Image.memory(
                      image,
                      cacheWidth: 740,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) =>
                          const Center(child: Text('Could not decode image')),
                    ),
                  ),
                ),
              const SizedBox(height: 11),
              Text(
                '${switch (e.origin) {
                  Origin.clipboard => 'Clipboard',
                  Origin.peer => 'Paired device',
                  Origin.editor => 'Editor',
                  Origin.share => 'Android share',
                }}  ·  ${stamp(e.recent)}  ·  ${image == null ? '${e.body.length} chars' : '${(image.length / 1024).ceil()} KB'}',
                style: context.muted,
              ),
              if (e.tags.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 9),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      for (final t in e.tags)
                        Text('#$t', style: TextStyle(color: c.primary)),
                    ],
                  ),
                ),
              const SizedBox(height: 14),
              const Divider(),
              const SizedBox(height: 7),
              if (image != null && (windows || apple))
                action(
                  Icons.document_scanner_outlined,
                  'Extract text locally',
                  () {
                    leave();
                    recognize(e, image);
                  },
                ),
              if (image == null)
                action(Icons.auto_fix_high_outlined, 'Text tools & QR', () {
                  leave();
                  transform(e);
                }),
              action(
                Icons.folder_open_rounded,
                e.folder ?? 'Move to folder',
                () {
                  leave();
                  move(e);
                },
              ),
              action(
                queued
                    ? Icons.playlist_remove_rounded
                    : Icons.playlist_add_rounded,
                queued ? 'Remove from queue' : 'Add to paste queue',
                () => queued ? vault.dequeue(e) : vault.enqueue(e),
              ),
              if (image == null)
                action(
                  Icons.send_outlined,
                  link.paired ? 'Send to device' : 'Pair device to send',
                  () {
                    leave();
                    if (link.paired) {
                      send(e);
                    } else {
                      pair();
                    }
                  },
                ),
              action(
                e.archived ? Icons.unarchive_outlined : Icons.archive_outlined,
                e.archived ? 'Restore from archive' : 'Archive',
                () {
                  leave();
                  vault.change(e, (e) => e.archived = !e.archived);
                },
              ),
              action(Icons.delete_outline_rounded, 'Delete', () {
                leave();
                remove(e);
              }, color: c.error),
            ],
          ),
        ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton.icon(
            onPressed: () {
              leave();
              copy(e);
            },
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: Text(e.snippet ? 'Use snippet' : 'Copy to clipboard'),
          ),
        ),
      ],
    );
  }

  Future<void> move(Entry e) async {
    final dest = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Move to folder'),
        children: [
          if (e.folder != null)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, ''),
              child: const Text('Remove from folder'),
            ),
          for (final f in vault.folders)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, f),
              child: Text(f),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, '\n'),
            child: Text(
              '+  New folder',
              style: TextStyle(color: context.colors.primary),
            ),
          ),
        ],
      ),
    );
    if (!mounted || dest == null) return;
    final name = dest == '\n' ? await folderEditor() : dest;
    if (!mounted || name == null) return;
    vault.change(e, (e) => e.folder = name.isEmpty ? null : name);
  }

  Future<void> recognize(Entry entry, Uint8List png) async {
    final epoch = generation;
    final channel = windows ? bridge : const MethodChannel('clipvault/picture');
    message('Reading text on this device…');
    try {
      final text = await channel.invokeMethod<String>('ocr', png);
      if (!mounted || generation != epoch || !vault.entries.contains(entry)) {
        return;
      }
      if (text == null || text.trim().isEmpty) {
        message('No text found in this image.');
        return;
      }
      final clip = vault.capture(text, Origin.editor, folder: entry.folder);
      reveal(clip);
      message('Extracted text added locally');
    } on VaultError catch (error) {
      message(error.message);
    } on PlatformException catch (error) {
      if (!mounted || generation != epoch) return;
      message(switch (error.code) {
        'ocr_unavailable' => 'Install a supported Windows OCR language.',
        'busy' => 'An image is already being processed.',
        'too_large' => 'Image exceeds the system OCR limit.',
        _ => 'Could not recognise text on this device.',
      });
    } on MissingPluginException {
      message('Text recognition is not available here.');
    }
  }

  Future<void> transform(Entry e) async {
    final text = await textTools(context, e.body);
    if (text != null && mounted) await write(text);
  }

  Future<void> remove(Entry e) async {
    if (await confirm(
      'Delete clip?',
      'This removes the clip from this session and its paste queue.',
      'Delete',
      danger: true,
    )) {
      vault.remove(e);
      if (selected == e) selected = null;
      PaintingBinding.instance.imageCache.clear();
    }
  }

  Future<void> send(Entry e) async {
    if (!await confirm(
      'Send this clip?',
      'Send the full text${e.snippet ? ' (unfilled template)' : ''} to the currently paired device. You cannot recall a sent clip.',
      'Send',
    )) {
      return;
    }
    final ok = await link.send(e.body);
    message(
      ok
          ? 'Sent to relay · delivery not confirmed'
          : 'Could not send. Check pairing and the 64 KiB limit.',
    );
  }
}
