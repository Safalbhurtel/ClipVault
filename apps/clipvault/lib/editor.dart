import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'vault.dart';

Future<Entry?> editClip(
  BuildContext context,
  Vault vault, {
  Entry? entry,
  String? folder,
  bool snippet = false,
}) => showDialog<Entry>(
  context: context,
  builder: (_) => _Editor(vault, entry, folder, snippet),
);

Future<String?> fillSnippet(BuildContext context, Entry entry) =>
    showDialog<String>(context: context, builder: (_) => _FillSnippet(entry));

const _radius = BorderRadius.all(Radius.circular(14));

class _Editor extends StatefulWidget {
  const _Editor(this.vault, this.entry, this.folder, this.snippet);

  final Vault vault;
  final Entry? entry;
  final String? folder;
  final bool snippet;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late final _name = TextEditingController(text: widget.entry?.title);
  late final _body = TextEditingController(text: widget.entry?.body);
  late final _tags = TextEditingController(text: widget.entry?.tags.join(', '));
  final _bodyFocus = FocusNode();
  late bool _snippet = widget.entry?.snippet ?? widget.snippet;
  late String? _folder = widget.entry?.folder ?? widget.folder;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _body.dispose();
    _bodyFocus.dispose();
    _tags.dispose();
    super.dispose();
  }

  void _insert(String name) {
    final selection = _body.selection;
    final start = selection.isValid ? selection.start : _body.text.length;
    final end = selection.isValid ? selection.end : start;
    final token = '{{$name}}';
    _body.value = TextEditingValue(
      text: _body.text.replaceRange(start, end, token),
      selection: TextSelection.collapsed(offset: start + token.length),
    );
    _bodyFocus.requestFocus();
  }

  void _save() {
    final old = widget.entry;
    final tags = _tags.text
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet();
    try {
      final next = Entry(
        old?.png == null ? _body.text : old!.body,
        png: old?.png,
        title: _name.text.trim(),
        tags: tags.toList(),
        folder: _folder,
        snippet: old?.png == null && _snippet,
        origin: old?.origin ?? Origin.editor,
        time: old?.created,
      )..recent = DateTime.now();
      final saved = widget.vault.put(next, replacing: old);
      Navigator.pop(context, saved);
    } on VaultError catch (error) {
      FocusScope.of(context).unfocus();
      setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final image = widget.entry?.png != null;
    final kind = image
        ? 'image'
        : _snippet
        ? 'snippet'
        : 'clip';
    final theme = Theme.of(context);
    final folders = widget.vault.folders;
    final children = <Widget>[
      _Input(label: 'Name', hint: 'Optional', controller: _name),
      if (!image) ...[
        _Input(
          controller: _body,
          focusNode: _bodyFocus,
          label: 'Text',
          hint: 'Type or paste text',
          multiline: true,
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          shape: const RoundedRectangleBorder(borderRadius: _radius),
          title: Text('Save as snippet', style: theme.textTheme.titleSmall),
          value: _snippet,
          onChanged: (value) => setState(() => _snippet = value),
        ),
        if (_snippet) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final name in const [
                'date',
                'time',
                'datetime',
                'uuid',
                'clipboard',
              ])
                ActionChip(
                  label: Text('{{$name}}'),
                  tooltip: 'Insert $name',
                  labelStyle: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                  backgroundColor: theme.colorScheme.primary.withValues(
                    alpha: .08,
                  ),
                  side: BorderSide.none,
                  shape: const RoundedRectangleBorder(borderRadius: _radius),
                  onPressed: () => _insert(name),
                ),
            ],
          ),
          Text(
            'Type {{field}} to ask for a value when using the snippet. Use 1–48 letters, digits, dots, underscores or hyphens for the field name.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
      _Input(
        label: 'Tags',
        hint: 'Separate tags with commas',
        controller: _tags,
      ),
      DropdownButtonFormField<String>(
        initialValue: folders.contains(_folder) ? _folder : '',
        decoration: _decoration('Folder')
            .copyWith(prefixIcon: const Icon(Icons.folder_outlined)),
        isExpanded: true,
        items: [
          DropdownMenuItem(
            value: '',
            child: Text(widget.entry == null ? 'Automatic' : 'No folder'),
          ),
          for (final folder in folders)
            DropdownMenuItem(
              value: folder,
              child: Text(folder, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (value) =>
            setState(() => _folder = value == '' ? null : value),
      ),
    ];
    return _Sheet(
      title: '${widget.entry == null ? 'New' : 'Edit'} $kind',
      icon: image
          ? Icons.image_outlined
          : _snippet
          ? Icons.data_object
          : Icons.edit_outlined,
      action: 'Save',
      onConfirm: _save,
      error: _error,
      count: children.length,
      item: (index) => children[index],
    );
  }
}

class _FillSnippet extends StatefulWidget {
  const _FillSnippet(this.entry);
  final Entry entry;

  @override
  State<_FillSnippet> createState() => _FillSnippetState();
}

class _FillSnippetState extends State<_FillSnippet> {
  late final _template = Template(widget.entry.body);
  late final _fields = _template.fields.toList();
  final _values = <String, String>{};
  bool _reading = false;
  String? _preview, _error;

  bool get _needsClipboard =>
      _template.names.contains('clipboard') &&
      !_values.containsKey('clipboard');

  @override
  void initState() {
    super.initState();
    _expand();
  }

  // Keep the exact preview (including generated UUID and time) for confirmation.
  void _expand() {
    try {
      _preview = _template.expand(_values);
      _error = null;
    } on VaultError catch (error) {
      _preview = null;
      _error = error.message;
    }
  }

  Future<void> _readClipboard() async {
    setState(() => _reading = true);
    String? text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } on PlatformException {
      // Access may be denied by the operating system or browser.
    } on MissingPluginException {
      // Some platforms do not provide a text clipboard.
    }
    if (!mounted) return;
    setState(() {
      _reading = false;
      if (text == null || text.isEmpty) {
        _error = 'No clipboard text available. Check access and try again.';
      } else {
        _values['clipboard'] = text;
        _expand();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ready =
        !_needsClipboard &&
        _preview != null &&
        _fields.every(_values.containsKey);
    return _Sheet(
      title: widget.entry.title.isEmpty ? 'Fill snippet' : widget.entry.title,
      icon: Icons.data_object,
      action: 'Use snippet',
      onConfirm: ready ? () => Navigator.pop(context, _preview) : null,
      error: _error,
      count: _fields.length + 1,
      item: (index) {
        if (index < _fields.length) {
          final name = _fields[index];
          return _Input(
            label: name,
            initialValue: _values[name],
            onChanged: (value) => setState(() {
              if (value.isEmpty) {
                _values.remove(name);
              } else {
                _values[name] = value;
              }
              _expand();
            }),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_needsClipboard) ...[
              Text(
                'This snippet needs clipboard text. Read it once to include it in the preview.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.content_paste_outlined),
                label: Text(_reading ? 'Reading…' : 'Read clipboard'),
                onPressed: _reading ? null : _readClipboard,
              ),
              const SizedBox(height: 16),
            ],
            Text('Preview', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Container(
              constraints: const BoxConstraints(maxHeight: 220),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerLow,
                borderRadius: _radius,
              ),
              child: SingleChildScrollView(
                primary: false,
                child: Text(_preview ?? 'Preview unavailable'),
              ),
            ),
          ],
        );
      },
    );
  }
}

InputDecoration _decoration(String label) => InputDecoration(
  labelText: label,
  border: const OutlineInputBorder(borderRadius: _radius),
  floatingLabelBehavior: FloatingLabelBehavior.always,
);

class _Input extends StatelessWidget {
  const _Input({
    required this.label,
    this.hint,
    this.controller,
    this.focusNode,
    this.multiline = false,
    this.initialValue,
    this.onChanged,
  });

  final String label;
  final String? hint, initialValue;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final bool multiline;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller,
    initialValue: initialValue,
    focusNode: focusNode,
    onChanged: onChanged,
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: false,
    smartDashesType: SmartDashesType.disabled,
    smartQuotesType: SmartQuotesType.disabled,
    minLines: multiline ? 4 : 1,
    maxLines: multiline ? 7 : 1,
    textInputAction: multiline ? TextInputAction.newline : TextInputAction.next,
    decoration: _decoration(label)
        .copyWith(hintText: hint, alignLabelWithHint: multiline),
  );
}

class _Sheet extends StatelessWidget {
  const _Sheet({
    required this.title,
    required this.icon,
    required this.action,
    required this.onConfirm,
    required this.error,
    required this.count,
    required this.item,
  });

  final String title, action;
  final IconData icon;
  final VoidCallback? onConfirm;
  final String? error;
  final int count;
  final Widget Function(int) item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final footer = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (error != null)
          Semantics(
            liveRegion: true,
            child: Text(
              error!,
              style: theme.textTheme.bodyMedium?.copyWith(color: colors.error),
            ),
          ),
        OverflowBar(
          alignment: MainAxisAlignment.end,
          spacing: 8,
          children: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: onConfirm,
              style: FilledButton.styleFrom(
                shape: const RoundedRectangleBorder(borderRadius: _radius),
              ),
              child: Text(action),
            ),
          ],
        ),
      ],
    );
    return Dialog(
      constraints: const BoxConstraints(maxWidth: 540),
      insetPadding: const EdgeInsets.all(12),
      shape: const RoundedRectangleBorder(borderRadius: _radius),
      backgroundColor: colors.surface,
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, bounds) {
          final pad = bounds.maxWidth < 380 ? 16.0 : 24.0;
          // On very short screens, put actions in the scroll view too.
          final compact =
              bounds.maxHeight < MediaQuery.textScalerOf(context).scale(310);
          final list = ListView.separated(
            shrinkWrap: true,
            padding: EdgeInsets.all(pad),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            itemCount: count + (compact ? 2 : 1),
            separatorBuilder: (_, _) => const SizedBox(height: 16),
            itemBuilder: (context, index) {
              if (index == 0) {
                return Row(
                  children: [
                    Icon(icon, color: colors.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        title,
                        style: theme.textTheme.titleLarge,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                );
              }
              return index > count ? footer : item(index - 1);
            },
          );
          // Keep the list mounted when the keyboard changes the available height.
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: list),
              if (!compact) ...[
                Divider(height: 1, color: colors.outlineVariant),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: pad, vertical: 12),
                  child: footer,
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
