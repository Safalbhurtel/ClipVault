part of 'main.dart';

enum _Bulk {
  combine('Combine and copy', Icons.copy_rounded),
  enqueue('Add to paste queue', Icons.playlist_add_rounded),
  move('Move to folder', Icons.folder_open_rounded),
  delete('Delete selected', Icons.delete_outline_rounded);

  const _Bulk(this.label, this.icon);
  final String label;
  final IconData icon;
}

extension _Library on _Space {
  Widget library(Entry? current) {
    vault.retainSelection(results);
    final matches = query.isEmpty ? null : Query(query).highlight;
    final dates = ClipDates(
      DateTime.now(),
      MaterialLocalizations.of(context).firstDayOfWeekIndex,
    );
    // A checkbox tap shouldn't repeat a full search, sidebar counts or preview.
    return StatefulBuilder(
      builder: (_, refresh) => _list(current, matches, dates, refresh),
    );
  }

  Widget _list(
    Entry? current,
    RegExp? matches,
    ClipDates dates,
    StateSetter refresh,
  ) {
    final c = context.colors;
    final queue = view == Shelf.queue;
    final gap = rail ? 26.0 : 16.0;
    final selecting = vault.selecting;
    void toggle(Entry e) {
      focus.unfocus();
      refresh(() => vault.toggleSelection(e));
    }

    return Column(
      children: [
        if (queue && !selecting && vault.queue.isNotEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: gap),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: () => copy(vault.queue.first, advance: true),
                  icon: const Icon(Icons.skip_next_outlined),
                  label: const Text('Copy next'),
                ),
                if (vault.queue.every((e) => e.png == null && !e.snippet))
                  TextButton(
                    onPressed: joinQueue,
                    child: const Text('Combine'),
                  ),
                TextButton(
                  onPressed: vault.clearQueue,
                  child: const Text('Empty queue'),
                ),
              ],
            ),
          ),
        if (selecting)
          _selectionBar(refresh)
        else if (results.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(gap, 4, gap, 9),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${results.length} ${results.length == 1 ? 'item' : 'items'}  ·  ${queue
                        ? 'In paste order'
                        : oldest
                        ? 'Oldest first'
                        : 'Newest first'}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.muted,
                  ),
                ),
                TextButton.icon(
                  onPressed: () {
                    focus.unfocus();
                    refresh(() => vault.selectAll(const []));
                  },
                  icon: const Icon(Icons.checklist_rounded, size: 18),
                  label: const Text('Select'),
                ),
                if (filtered && !rail)
                  IconButton(
                    tooltip: 'Reset filters',
                    onPressed: () => go(view, name: folder),
                    icon: const Icon(Icons.filter_alt_off_outlined),
                  )
                else if (filtered)
                  TextButton(
                    onPressed: () => go(view, name: folder),
                    child: const Text('Reset filters'),
                  )
                else if (rail)
                  TextButton.icon(
                    onPressed: quick,
                    icon: const Icon(Icons.bolt_rounded, size: 17),
                    label: Text(
                      'Quick access   ${mac ? '⌘' : 'Ctrl'} K',
                      style: context.muted,
                    ),
                  ),
              ],
            ),
          ),
        if (results.isNotEmpty) const Divider(),
        Expanded(
          child: results.isEmpty
              ? empty()
              : ListView.separated(
                  controller: scroll,
                  padding: const EdgeInsets.only(bottom: 20),
                  itemCount: results.length,
                  separatorBuilder: (_, _) =>
                      Divider(indent: gap + 52, endIndent: gap),
                  itemBuilder: (_, i) {
                    final e = results[i];
                    final active = selecting
                        ? vault.isSelected(e)
                        : wide && e == current;
                    final subtitle = [
                      if (e.snippet) 'Snippet' else e.kind.label,
                      if (e.folder != null) e.folder!,
                      if (e.origin == Origin.peer) 'From peer',
                      if (e.tags.isNotEmpty) '#${e.tags.first}',
                      stamp(e.recent, today: dates.today),
                    ].join('  ·  ');
                    final row = Material(
                      key: ObjectKey(e),
                      color: active ? c.primaryContainer : c.surface,
                      child: InkWell(
                        onTap: () => selecting ? toggle(e) : open(e),
                        onLongPress: () => toggle(e),
                        onSecondaryTap: () => showPreview(e),
                        child: Container(
                          decoration: BoxDecoration(
                            border: Border(
                              left: BorderSide(
                                width: 3,
                                color: active ? c.primary : Colors.transparent,
                              ),
                            ),
                          ),
                          padding: EdgeInsets.fromLTRB(
                            gap - 3,
                            dense ? 7 : 15,
                            rail ? 14 : 5,
                            dense ? 7 : 15,
                          ),
                          child: Row(
                            children: [
                              if (queue)
                                Padding(
                                  padding: const EdgeInsets.only(right: 9),
                                  child: Text(
                                    '${(filtered ? vault.queue.indexOf(e) : i) + 1}',
                                    style: context.muted,
                                  ),
                                ),
                              if (selecting)
                                Checkbox(
                                  value: active,
                                  semanticLabel: e.label,
                                  onChanged: (_) => toggle(e),
                                )
                              else
                                badge(e),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _label(e.label, matches),
                                    if (!dense &&
                                        e.title.isNotEmpty &&
                                        e.png == null)
                                      Text(
                                        e.body.substring(
                                          0,
                                          e.body.length.clamp(0, 160),
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: context.muted,
                                      ),
                                    const SizedBox(height: 5),
                                    Text(
                                      subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: context.muted.copyWith(
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (e.pinned)
                                Icon(
                                  Icons.push_pin_rounded,
                                  size: 16,
                                  color: c.primary,
                                ),
                              if (e.favourite)
                                const Icon(
                                  Icons.star_rounded,
                                  color: Color(0xffe9a126),
                                  size: 19,
                                ),
                              if (!selecting && queue) ...[
                                if (vault.queue.first != e)
                                  IconButton(
                                    tooltip: 'Move up',
                                    onPressed: () => vault.shift(e, -1),
                                    icon: const Icon(
                                      Icons.arrow_upward_rounded,
                                    ),
                                  ),
                                IconButton(
                                  tooltip: 'Remove from queue',
                                  onPressed: () => vault.dequeue(e),
                                  icon: const Icon(Icons.remove_circle_outline),
                                ),
                              ] else if (!selecting)
                                IconButton(
                                  tooltip: e.snippet ? 'Use snippet' : 'Copy',
                                  onPressed: () => copy(e),
                                  icon: const Icon(
                                    Icons.copy_rounded,
                                    size: 18,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                    if (queue) return row;
                    final group = dates.group(e.recent);
                    if (i > 0 && dates.group(results[i - 1].recent) == group) {
                      return row;
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: EdgeInsets.fromLTRB(gap, 12, gap, 3),
                          child: Semantics(
                            header: true,
                            child: Text(
                              group,
                              style: context.muted.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        row,
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _label(String text, RegExp? pattern) {
    const style = TextStyle(
      fontWeight: FontWeight.w600,
      height: 1.35,
      fontSize: 15,
    );
    final lines = dense ? 1 : 2;
    if (pattern == null || !pattern.hasMatch(text)) {
      return Text(
        text,
        maxLines: lines,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }
    final c = context.colors;
    final mark = TextStyle(
      backgroundColor: c.tertiaryContainer,
      color: c.onTertiaryContainer,
    );
    final spans = <TextSpan>[];
    var offset = 0;
    for (final hit in pattern.allMatches(text)) {
      if (hit.start > offset) {
        spans.add(TextSpan(text: text.substring(offset, hit.start)));
      }
      spans.add(TextSpan(text: hit[0], style: mark));
      offset = hit.end;
    }
    if (offset < text.length) spans.add(TextSpan(text: text.substring(offset)));
    return Text.rich(
      TextSpan(children: spans),
      maxLines: lines,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }

  Widget _selectionBar(StateSetter refresh) {
    final count = vault.selectionCount;
    final all = count > 0 && count == results.length;
    final actions = _Bulk.values.where(
      (a) => a != _Bulk.enqueue || view != Shelf.queue,
    );
    bool enabled(_Bulk a) => count >= (a == _Bulk.combine ? 2 : 1);
    final revision = vault.selectionRevision;
    void run(_Bulk action) {
      if (mounted && revision == vault.selectionRevision) _apply(action);
    }

    final c = context.colors;
    return ColoredBox(
      color: c.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Cancel selection',
              onPressed: () => refresh(vault.resetSelection),
              icon: const Icon(Icons.close),
            ),
            Expanded(
              child: Text(
                '$count selected',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              onPressed: results.isEmpty
                  ? null
                  : () => refresh(
                      () => vault.selectAll(all ? const [] : results),
                    ),
              child: Text(all ? 'Deselect all' : 'Select all'),
            ),
            if (rail)
              for (final a in actions)
                IconButton(
                  tooltip: a.label,
                  onPressed: enabled(a) ? () => run(a) : null,
                  icon: Icon(
                    a.icon,
                    color: enabled(a) && a == _Bulk.delete ? c.error : null,
                  ),
                )
            else
              PopupMenuButton<_Bulk>(
                tooltip: 'Selection actions',
                enabled: count != 0,
                icon: const Icon(Icons.more_vert),
                onSelected: run,
                itemBuilder: (_) => [
                  for (final a in actions)
                    PopupMenuItem(
                      enabled: enabled(a),
                      value: a,
                      child: Row(
                        children: [
                          Icon(
                            a.icon,
                            color: a == _Bulk.delete ? c.error : null,
                          ),
                          const SizedBox(width: 12),
                          Flexible(child: Text(a.label)),
                        ],
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _apply(_Bulk action) async {
    final revision = vault.selectionRevision;
    bool current() => mounted && revision == vault.selectionRevision;
    final count = vault.selectionCount;
    final clips = '$count ${count == 1 ? 'clip' : 'clips'}';
    try {
      switch (action) {
        case _Bulk.delete:
          if (!await confirm(
                'Delete $clips?',
                'These clips will be removed from this session and its paste queue. This cannot be undone.',
                'Delete',
                danger: true,
              ) ||
              !current()) {
            return;
          }
          if (selected != null && vault.isSelected(selected!)) selected = null;
          if (results.any((e) => e.png != null && vault.isSelected(e))) {
            PaintingBinding.instance.imageCache.clear();
          }
          vault.deleteSelection();
          message('Deleted $clips');
        case _Bulk.enqueue:
          final added = vault.enqueueSelection(results);
          message(
            added == 0
                ? 'Already in paste queue'
                : 'Added $added to paste queue',
          );
        case _Bulk.combine:
        case _Bulk.move:
          final combine = action == _Bulk.combine;
          if (!combine && vault.folders.isEmpty) {
            message('Create a folder first.');
            return;
          }
          final choices = combine
              ? const {
                  'New line': '\n',
                  'Blank line': '\n\n',
                  'Space': ' ',
                  'Comma': ', ',
                  'Nothing': '',
                }
              : {for (final f in vault.folders) f: f};
          final choice = await showDialog<String>(
            context: context,
            builder: (ctx) => SimpleDialog(
              title: Text(combine ? 'Combine with' : 'Move to folder'),
              children: [
                for (final item in choices.entries)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(ctx, item.value),
                    child: Text(item.key),
                  ),
              ],
            ),
          );
          if (!current() || choice == null) return;
          if (combine) {
            if (await write(vault.combinedSelection(results, choice)) &&
                current()) {
              update(vault.resetSelection);
            }
          } else {
            vault.moveSelection(choice);
            message('Moved $clips to $choice');
          }
      }
    } on VaultError catch (error) {
      message(error.message);
    }
  }

  Widget badge(Entry e) {
    final c = context.colors;
    final png = e.png;
    if (png != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.memory(
          png,
          cacheWidth: 72,
          width: 38,
          height: 38,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
        ),
      );
    }
    if (e.kind == Kind.color) {
      var hex = e.body.trim().substring(1);
      if (hex.length == 3) hex = hex.split('').map((v) => '$v$v').join();
      if (hex.length == 8) hex = hex.substring(0, 6);
      return Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: Color(int.parse('ff$hex', radix: 16)),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: c.outlineVariant),
        ),
      );
    }
    final ink = e.snippet
        ? c.primary
        : switch (e.kind) {
            Kind.link => c.primary,
            Kind.json || Kind.code => Color(
              c.brightness == Brightness.dark ? 0xffc0a6ff : 0xff7550ad,
            ),
            Kind.email || Kind.phone => Color(
              c.brightness == Brightness.dark ? 0xff68c8bc : 0xff12756a,
            ),
            _ => c.onSurfaceVariant,
          };
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: ink.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        e.snippet ? Shelf.snippets.icon : e.kind.icon,
        size: 21,
        color: ink,
      ),
    );
  }

  String stamp(DateTime t, {DateTime? today}) {
    t = t.toLocal();
    final locale = MaterialLocalizations.of(context);
    final time = locale.formatTimeOfDay(
      TimeOfDay.fromDateTime(t),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return DateUtils.isSameDay(t, today ?? DateTime.now())
        ? time
        : '${locale.formatShortDate(t)} $time';
  }

  Widget empty() {
    final c = context.colors;
    final (title, detail) = filtered
        ? ('No matching clips', 'Try fewer words or remove a filter.')
        : switch (view) {
            Shelf.history => (
              'Your clipboard, for this session',
              'Paste text or write a clip to get started. Everything here disappears when you close or reload ClipVault.',
            ),
            Shelf.pinned => (
              'Keep a clip within reach',
              'Open a clip and select Pin to find it here.',
            ),
            Shelf.favourites => (
              'Nothing starred yet',
              'Mark a clip as a favourite to collect it here.',
            ),
            Shelf.snippets => (
              'Write once, reuse often',
              'Create a template with {{fields}} to fill in every time you copy it.',
            ),
            Shelf.archive => (
              'Archive is empty',
              'Archive clips to hide them from your history without deleting them.',
            ),
            Shelf.folder => (
              'An empty folder',
              'Paste text here or move an existing clip into this folder.',
            ),
            Shelf.queue => (
              'Line up your next copies',
              'Open a clip and add it to the queue. Copy each item in order as you work.',
            ),
          };
    final start = view == Shelf.history || view == Shelf.folder;
    return Center(
      child: SingleChildScrollView(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 22),
          constraints: const BoxConstraints(maxWidth: 442),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 100,
                width: 122,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Transform.translate(
                      offset: const Offset(-12, -6),
                      child: Transform.rotate(
                        angle: -.23,
                        child: Container(
                          width: 65,
                          height: 75,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(13),
                            color: c.primaryContainer,
                            border: Border.all(
                              color: c.primary.withValues(alpha: .20),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Transform.translate(
                      offset: const Offset(9, 3),
                      child: Transform.rotate(
                        angle: .10,
                        child: Container(
                          width: 68,
                          height: 78,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(13),
                            border: Border.all(
                              color: c.primary.withValues(alpha: .5),
                              width: 1.5,
                            ),
                            color: c.surface,
                            boxShadow: [
                              BoxShadow(
                                color: c.primary.withValues(alpha: .09),
                                blurRadius: 14,
                                offset: const Offset(1, 6),
                              ),
                            ],
                          ),
                          child: Icon(
                            filtered
                                ? Icons.search_off_rounded
                                : start
                                ? Icons.content_paste_rounded
                                : view.icon,
                            size: 34,
                            color: c.primary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 19),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 21,
                  letterSpacing: -.55,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                detail,
                textAlign: TextAlign.center,
                style: context.muted.copyWith(fontSize: 14, height: 1.55),
              ),
              const SizedBox(height: 23),
              if (filtered)
                OutlinedButton(
                  onPressed: () => go(view, name: folder),
                  child: const Text('Reset filters'),
                )
              else if (start)
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: () => paste(),
                      icon: const Icon(
                        Icons.content_paste_go_rounded,
                        size: 18,
                      ),
                      label: const Text('Paste text'),
                    ),
                    if (desktop && !watching)
                      OutlinedButton(
                        onPressed: busy ? null : toggleWatch,
                        child: const Text('Enable capture'),
                      )
                    else
                      OutlinedButton(
                        onPressed: () => edit(),
                        child: const Text('Write a clip'),
                      ),
                  ],
                )
              else if (view == Shelf.snippets)
                FilledButton.icon(
                  onPressed: () => edit(),
                  icon: const Icon(Icons.add),
                  label: const Text('Create snippet'),
                )
              else
                OutlinedButton(
                  onPressed: () => go(Shelf.history),
                  child: const Text('Go to history'),
                ),
              if (!filtered && start && rail)
                Padding(
                  padding: const EdgeInsets.only(top: 19),
                  child: Text(
                    watching
                        ? 'Listening for new text copies'
                        : '${mac ? '⌘' : 'Ctrl'} + V  to paste from anywhere in this view',
                    style: context.muted.copyWith(fontSize: 12),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
