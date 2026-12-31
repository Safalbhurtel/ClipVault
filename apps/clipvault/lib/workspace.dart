part of 'main.dart';

extension _Navigation on _Space {
  Widget sidebar(bool drawer) {
    final c = context.colors;
    final counts = {for (final shelf in Shelf.values) shelf: 0};
    final folders = <String, int>{};
    for (final e in vault.entries) {
      void add(Shelf s) => counts[s] = counts[s]! + 1;
      if (e.archived) {
        add(Shelf.archive);
        continue;
      }
      add(Shelf.history);
      if (e.pinned) add(Shelf.pinned);
      if (e.favourite) add(Shelf.favourites);
      if (e.snippet) add(Shelf.snippets);
      if (e.folder case final f?) folders[f] = (folders[f] ?? 0) + 1;
    }
    counts[Shelf.queue] = vault.queue.length;
    void close() {
      if (drawer) scaffold.currentState?.closeDrawer();
    }

    Widget row(
      IconData icon,
      String title,
      VoidCallback action, {
      bool active = false,
      int? count,
    }) {
      final color = active ? c.primary : c.onSurface;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Material(
          color: active ? c.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          child: InkWell(
            onTap: () {
              close();
              action();
            },
            borderRadius: BorderRadius.circular(9),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              child: Row(
                children: [
                  Icon(
                    icon,
                    color: active ? color : c.onSurfaceVariant,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                        color: color,
                      ),
                    ),
                  ),
                  if (count != null && count > 0)
                    Text(
                      '$count',
                      style: context.muted.copyWith(
                        color: active ? color : null,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return ColoredBox(
      color: c.surfaceContainerLow,
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            sliver: SliverList.list(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(9, 23, 0, 30),
                  child: Row(
                    children: [
                      Image.asset('assets/mark.png', width: 34, height: 34),
                      const SizedBox(width: 10),
                      const Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'ClipVault',
                            style: TextStyle(
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -.85,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                for (final s in Shelf.values.where((s) => s != Shelf.folder))
                  row(
                    s.icon,
                    s.title,
                    () => go(s),
                    active: view == s,
                    count: counts[s],
                  ),
                const SizedBox(height: 20),
                const Divider(),
                const SizedBox(height: 9),
                Row(
                  children: [
                    const SizedBox(width: 12),
                    Text(
                      'FOLDERS',
                      style: context.muted.copyWith(
                        letterSpacing: 1.3,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'New folder',
                      onPressed: () {
                        close();
                        folderEditor();
                      },
                      icon: const Icon(Icons.add_rounded),
                    ),
                  ],
                ),
                if (vault.folders.isEmpty)
                  TextButton.icon(
                    onPressed: () {
                      close();
                      folderEditor();
                    },
                    style: TextButton.styleFrom(
                      alignment: Alignment.centerLeft,
                      foregroundColor: c.onSurfaceVariant,
                    ),
                    icon: const Icon(
                      Icons.create_new_folder_outlined,
                      size: 19,
                    ),
                    label: const Text('Create folder'),
                  ),
                for (final f in vault.folders)
                  row(
                    Shelf.folder.icon,
                    f,
                    () => go(Shelf.folder, name: f),
                    active: folder == f,
                    count: folders[f] ?? 0,
                  ),
                const SizedBox(height: 12),
              ],
            ),
          ),
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  row(
                    Icons.devices_rounded,
                    link.active ? link.status : 'Pair device',
                    pair,
                    active: link.paired,
                  ),
                  row(Icons.tune_rounded, 'Preferences', settings),
                  const SizedBox(height: 12),
                  const Divider(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 15, 0, 0),
                    child: Row(
                      children: [
                        Icon(Icons.shield_outlined, size: 19, color: c.primary),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Session only',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                              Text('Clears on exit', style: context.muted),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Clear session',
                          onPressed: clear,
                          icon: const Icon(Icons.delete_sweep_outlined),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget bottom() {
    final c = context.colors;
    Widget tab(Shelf? s) {
      final on = s == view;
      final color = on ? c.primary : c.onSurfaceVariant;
      return Expanded(
        child: Semantics(
          selected: on,
          child: InkWell(
            onTap: () =>
                s == null ? scaffold.currentState?.openDrawer() : go(s),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(s?.icon ?? Icons.menu_rounded, color: color, size: 22),
                  const SizedBox(height: 4),
                  Text(
                    s?.title ?? 'More',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: color,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Divider(),
          Row(
            children: [
              tab(Shelf.history),
              tab(Shelf.pinned),
              tab(Shelf.snippets),
              tab(null),
            ],
          ),
        ],
      ),
    );
  }

  Widget header() {
    final c = context.colors;
    final tiny = MediaQuery.sizeOf(context).width < 395;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        rail ? 26 : 12,
        rail ? 21 : 10,
        rail ? 26 : 12,
        rail ? 16 : 8,
      ),
      child: Column(
        children: [
          if (link.syncPastes)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: c.primaryContainer,
                borderRadius: BorderRadius.circular(9),
                child: Row(
                  children: [
                    const SizedBox(width: 12),
                    Icon(Icons.sync_rounded, color: c.primary, size: 18),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Manual pastes go to your peer',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => link.setSyncPastes(false),
                      child: const Text('Stop'),
                    ),
                  ],
                ),
              ),
            ),
          Row(
            children: [
              if (!rail)
                IconButton(
                  tooltip: 'Open menu',
                  onPressed: () => scaffold.currentState?.openDrawer(),
                  icon: Image.asset('assets/mark.png', width: 29),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      folder ?? view.title,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: rail ? 25 : 21,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -.65,
                      ),
                    ),
                    if (!rail)
                      Text(
                        'Session only',
                        style: context.muted.copyWith(fontSize: 11),
                      ),
                  ],
                ),
              ),
              if (folder != null)
                PopupMenuButton<String>(
                  tooltip: 'Folder options',
                  icon: const Icon(Icons.more_horiz),
                  onSelected: (value) =>
                      value == 'rename' ? folderEditor(folder) : removeFolder(),
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'rename',
                      child: Text('Rename folder'),
                    ),
                    PopupMenuItem(
                      value: 'remove',
                      child: Text('Remove folder'),
                    ),
                  ],
                ),
              if (desktop && rail && MediaQuery.sizeOf(context).width >= 940)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: watching ? c.primary : c.onSurfaceVariant,
                  ),
                  onPressed: busy ? null : toggleWatch,
                  icon: Icon(
                    watching
                        ? Icons.pause_circle_outline
                        : Icons.play_circle_outline,
                    size: 18,
                  ),
                  label: Text(watching ? 'Pause capture' : 'Enable capture'),
                ),
              if (!rail && link.active && !(tiny && folder != null))
                IconButton(
                  onPressed: pair,
                  tooltip: link.status,
                  icon: Icon(Icons.devices, color: c.primary),
                ),
              if (rail) ...[
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () => paste(),
                  icon: const Icon(Icons.content_paste_rounded, size: 17),
                  label: const Text('Paste'),
                ),
              ] else
                IconButton(
                  tooltip: link.syncPastes ? 'Paste and send' : 'Paste text',
                  icon: const Icon(Icons.content_paste_rounded),
                  onPressed: () => paste(),
                ),
              if (PictureIO.supported)
                IconButton(
                  tooltip: 'Paste PNG image',
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  onPressed: pastePicture,
                ),
              if (rail) const SizedBox(width: 8),
              if (!rail && (tiny || folder != null || link.active))
                IconButton.filled(
                  onPressed: () => edit(),
                  tooltip: 'New clip',
                  icon: Icon(Icons.add, color: c.onPrimary),
                )
              else
                FilledButton.icon(
                  onPressed: () => edit(),
                  icon: const Icon(Icons.add, size: 19),
                  label: Text(
                    rail
                        ? (view == Shelf.snippets ? 'New snippet' : 'New clip')
                        : 'New',
                  ),
                ),
            ],
          ),
          SizedBox(height: rail ? 20 : 12),
          Row(
            children: [
              Expanded(
                child: Focus(
                  onFocusChange: (_) => update(() {}),
                  child: TextField(
                    controller: search,
                    focusNode: focus,
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    textInputAction: TextInputAction.search,
                    inputFormatters: [LengthLimitingTextInputFormatter(200)],
                    onChanged: filter,
                    onSubmitted: (_) {
                      if (results.isNotEmpty && query == search.text.trim()) {
                        open(results.first);
                      }
                    },
                    decoration: InputDecoration(
                      hintText: rail
                          ? 'Search content, folders and tags'
                          : 'Search clips',
                      hintStyle: context.muted.copyWith(fontSize: 14),
                      prefixIcon: const Icon(Icons.search_rounded, size: 22),
                      fillColor: c.surfaceContainerLow,
                      filled: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 13),
                      suffixIcon: search.text.isNotEmpty
                          ? IconButton(
                              tooltip: 'Clear search',
                              icon: const Icon(Icons.close),
                              onPressed: () {
                                search.clear();
                                filter('');
                              },
                            )
                          : rail
                          ? TextButton(
                              onPressed: find,
                              child: Text(
                                mac ? '⌘ F' : 'Ctrl F',
                                style: context.muted,
                              ),
                            )
                          : null,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              PopupMenuButton<String>(
                tooltip: 'Filter and sort',
                onSelected: (key) {
                  if (key == 'help') {
                    help();
                    return;
                  }
                  if (scroll.hasClients) scroll.jumpTo(0);
                  update(() {
                    selected = null;
                    if (key == 'order') {
                      oldest = !oldest;
                    } else {
                      kind = key == 'all' ? null : Kind.values.byName(key);
                    }
                  });
                },
                itemBuilder: (_) => [
                  for (final k in <Kind?>[null, ...Kind.values])
                    CheckedPopupMenuItem(
                      checked: k == kind,
                      value: k?.name ?? 'all',
                      child: Text(k?.label ?? 'All types'),
                    ),
                  const PopupMenuDivider(),
                  if (view != Shelf.queue)
                    CheckedPopupMenuItem(
                      checked: oldest,
                      value: 'order',
                      child: const Text('Oldest first'),
                    ),
                  const PopupMenuItem(
                    value: 'help',
                    child: Text('Search syntax'),
                  ),
                ],
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: kind == null ? c.outline : c.primary,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        kind?.icon ?? Icons.tune_rounded,
                        size: 20,
                        color: kind == null ? c.onSurfaceVariant : c.primary,
                      ),
                      if (rail || kind != null) ...[
                        const SizedBox(width: 8),
                        Text(kind?.label ?? 'All types'),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
