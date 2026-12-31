import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// Returns the full result on confirmation. The caller owns the copy action.
Future<String?> textTools(BuildContext context, String source) =>
    showDialog<String>(context: context, builder: (_) => _ToolsDialog(source));

// Match the vault's text limit. Preview and QR rendering have smaller budgets.
const _limit = 131072;
const _previewLimit = 4096;
const _qrBytes = 512;
const _radius = BorderRadius.all(Radius.circular(14));

class _ToolError implements Exception {
  const _ToolError(this.message);
  final String message;
}

void _checkLength(int length) {
  if (length > _limit) {
    throw const _ToolError('Result exceeds the 131,072 character limit.');
  }
}

String _replace(String text, String find, String replacement) {
  if (find.isEmpty) throw const _ToolError('Enter text to find.');
  // Reject oversized expansions before allocating the replacement string.
  final matches = find.allMatches(text).length;
  if (matches == 0) throw const _ToolError('No exact matches found.');
  _checkLength(text.length + matches * (replacement.length - find.length));
  return text.replaceAll(find, replacement);
}

String _lines(String text, {required bool sort}) {
  final separator = RegExp(r'\r\n?|\n').firstMatch(text)?[0];
  if (separator == null) return text;
  final lines = const LineSplitter().convert(text);
  final suffix = text.endsWith('\n') || text.endsWith('\r') ? separator : '';
  final result = sort ? (lines..sort()) : lines.toSet();
  return result.join(separator) + suffix;
}

const _tracking = {
  'gclid',
  'dclid',
  'gbraid',
  'wbraid',
  'fbclid',
  'msclkid',
  'twclid',
  'ttclid',
  'yclid',
  'igshid',
  'mc_cid',
  'mc_eid',
  '_ga',
  '_gl',
};

String _cleanUrl(String text) {
  final url = text.trim();
  final uri = Uri.tryParse(url);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty ||
      RegExp(r'\s|%(?![\da-fA-F]{2})').hasMatch(url)) {
    throw const _ToolError('Use a single HTTP or HTTPS URL.');
  }
  if (!uri.hasQuery) return url;
  // Filter raw pairs, not queryParameters: preserve duplicates, escaping,
  // parameter order and the fragment exactly as supplied.
  final start = url.indexOf('?');
  final end = uri.hasFragment ? url.indexOf('#') : url.length;
  final kept = <String>[];
  for (final pair in url.substring(start + 1, end).split('&')) {
    final equals = pair.indexOf('=');
    final key = Uri.decodeQueryComponent(
      equals < 0 ? pair : pair.substring(0, equals),
    ).toLowerCase();
    if (!key.startsWith('utm_') && !_tracking.contains(key)) kept.add(pair);
  }
  final query = kept.isEmpty ? '' : '?${kept.join('&')}';
  return url.substring(0, start) + query + url.substring(end);
}

String _decodeBase64(String text) {
  final bytes = base64Decode(text.trim());
  // Keep an initial U+FEFF, which the UTF-8 decoder treats as a signature.
  return utf8.decode([0, ...bytes]).substring(1);
}

String _json(String text, {bool? pretty}) {
  try {
    jsonDecode(text);
  } on FormatException catch (e) {
    final at = e.offset == null ? '' : ' at position ${e.offset! + 1}';
    throw _ToolError('Invalid JSON$at.');
  }
  if (pretty == null) return text;

  // Change whitespace only. Re-encoding decoded JSON can round large numbers,
  // collapse repeated keys or rewrite escapes. Bound indentation as we write.
  final out = StringBuffer();
  var depth = 0;
  var quoted = false;
  var previous = '';
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      out.write(c);
      if (c == r'\') {
        out.write(text[++i]);
      } else if (c == '"') {
        quoted = false;
      }
    } else {
      if (' \t\r\n'.contains(c)) continue;
      if (pretty) {
        final closing = c == '}' || c == ']';
        final afterOpen = previous == '{' || previous == '[';
        if (closing) depth--;
        if (previous == ',' || closing != afterOpen) {
          out.write('\n${'  ' * depth}');
        }
        if (c == '{' || c == '[') depth++;
        if (depth > 64) {
          throw const _ToolError('Formatting supports up to 64 nested levels.');
        }
      }
      quoted = c == '"';
      out.write(pretty && c == ':' ? ': ' : c);
    }
    previous = c;
    _checkLength(out.length);
  }
  return out.toString();
}

class _Preview {
  _Preview(this.text);
  final String text;
  late final bytes = utf8.encode(text).length;
  static String _count(int count, String unit) =>
      '$count $unit${count == 1 ? '' : 's'}';
  late final counts = [
    _count(text.characters.length, 'character'),
    _count(RegExp(r'\S+').allMatches(text).length, 'word'),
    _count(const LineSplitter().convert(text).length, 'line'),
    _count(bytes, 'byte'),
  ].join(' · ');
  late final visible = text.length <= _previewLimit
      ? text
      : String.fromCharCodes(text.runes.take(_previewLimit));
}

enum _Group {
  text('Text'),
  replace('Replace'),
  json('JSON'),
  url('URL'),
  base64('Base64'),
  qr('QR');

  const _Group(this.label);
  final String label;
}

class _ToolsDialog extends StatefulWidget {
  const _ToolsDialog(this.source);
  final String source;

  @override
  State<_ToolsDialog> createState() => _ToolsDialogState();
}

class _ToolsDialogState extends State<_ToolsDialog> {
  final _find = TextEditingController();
  final _replacement = TextEditingController();
  late final _original = _Preview(widget.source);
  late _Preview _preview = _original;
  _Group _group = _Group.text;
  String? _error;
  String? _status;

  @override
  void dispose() {
    _find.dispose();
    _replacement.dispose();
    super.dispose();
  }

  void _reset() {
    _find.clear();
    _replacement.clear();
    setState(() {
      _preview = _original;
      _status = null;
      _error = null;
    });
  }

  void _apply(String Function(String) transform, String? success) {
    FocusScope.of(context).unfocus();
    setState(() {
      try {
        final result = transform(_preview.text);
        _checkLength(result.length);
        if (result.trim().isEmpty) {
          throw const _ToolError('The result would be empty.');
        }
        final changed = result != _preview.text;
        if (changed) _preview = _Preview(result);
        _status =
            success ?? (changed ? 'Preview updated' : 'No changes needed');
        _error = null;
      } on _ToolError catch (e) {
        _error = e.message;
      } on FormatException {
        _error = _group == _Group.base64
            ? 'Use valid Base64 containing UTF-8 text.'
            : 'Invalid URL encoding. Use UTF-8 percent escapes.';
      } on ArgumentError {
        _error = 'Invalid URL encoding. Use UTF-8 percent escapes.';
      }
    });
  }

  Widget _action(
    String label,
    String Function(String) transform, {
    String? success,
  }) => OutlinedButton(
    style: OutlinedButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      shape: const RoundedRectangleBorder(borderRadius: _radius),
    ),
    onPressed: () => _apply(transform, success),
    child: Text(label),
  );

  Widget _input(String label, TextEditingController controller) => TextField(
    controller: controller,
    maxLength: 4096,
    maxLines: 2,
    minLines: 1,
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: false,
    smartDashesType: SmartDashesType.disabled,
    smartQuotesType: SmartQuotesType.disabled,
    autofillHints: null,
    decoration: InputDecoration(
      labelText: label,
      isDense: true,
      border: const OutlineInputBorder(borderRadius: _radius),
    ),
  );

  Widget _replacePanel() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 8),
      _input('Find', _find),
      const SizedBox(height: 12),
      _input('Replace with', _replacement),
      const SizedBox(height: 6),
      Wrap(
        spacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _action(
            'Replace all',
            (s) => _replace(s, _find.text, _replacement.text),
          ),
          Text(
            'Plain text · Case sensitive',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    ],
  );

  Widget _qr() {
    if (_preview.bytes > _qrBytes || _preview.text.trim().isEmpty) {
      return const Text('QR preview needs 1–512 bytes of UTF-8 text.');
    }
    return Center(
      child: QrImageView(
        data: _preview.text,
        size: 248,
        padding: const EdgeInsets.all(28),
        backgroundColor: Colors.white,
        semanticsLabel: 'QR code for the result',
        errorStateBuilder: (_, _) => const Text('QR preview unavailable.'),
      ),
    );
  }

  Widget _controls() {
    if (_group == _Group.replace) return _replacePanel();
    if (_group == _Group.qr) return _qr();
    return Wrap(
      spacing: 8,
      children: switch (_group) {
        _Group.text => [
          _action('Trim', (s) => s.trim()),
          _action('Uppercase', (s) => s.toUpperCase()),
          _action('Lowercase', (s) => s.toLowerCase()),
          _action('Sort lines', (s) => _lines(s, sort: true)),
          _action('Remove duplicates', (s) => _lines(s, sort: false)),
        ],
        _Group.json => [
          _action('Format', (s) => _json(s, pretty: true)),
          _action('Minify', (s) => _json(s, pretty: false)),
          _action('Validate', _json, success: 'Valid JSON'),
        ],
        _Group.url => [
          _action('Clean URL', _cleanUrl),
          _action('Encode component', Uri.encodeComponent),
          _action('Decode component', Uri.decodeComponent),
        ],
        _Group.base64 => [
          _action('Encode UTF-8', (s) => base64Encode(utf8.encode(s))),
          _action('Decode UTF-8', _decodeBase64),
        ],
        _ => const [],
      },
    );
  }

  Widget _result(ThemeData theme) {
    final colors = theme.colorScheme;
    final detail = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: 0.06),
        borderRadius: _radius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              Text('Preview', style: theme.textTheme.titleSmall),
              Text(_preview.counts, style: detail),
            ],
          ),
          const SizedBox(height: 10),
          SelectableText(
            _preview.visible,
            key: ObjectKey(_preview),
            minLines: 3,
            maxLines: 7,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontFamily: 'monospace',
              height: 1.45,
            ),
          ),
          if (_preview.visible.length < _preview.text.length)
            Text(
              'Preview shortened. Copy result includes the full text.',
              style: detail,
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Dialog(
      constraints: const BoxConstraints(maxWidth: 620),
      insetPadding: const EdgeInsets.all(12),
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(borderRadius: _radius),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.tune_rounded, color: colors.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('Text tools', style: theme.textTheme.titleLarge),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            if (widget.source.length > _limit)
              const Text('Text tools support up to 131,072 characters.')
            else ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                children: [
                  for (final group in _Group.values)
                    ChoiceChip(
                      label: Text(group.label),
                      selected: group == _group,
                      showCheckmark: false,
                      selectedColor: colors.primary,
                      labelStyle: TextStyle(
                        color: group == _group
                            ? colors.onPrimary
                            : colors.onSurface,
                      ),
                      shape: const RoundedRectangleBorder(
                        borderRadius: _radius,
                      ),
                      onSelected: (_) => setState(() {
                        _group = group;
                        _status = null;
                        _error = null;
                      }),
                    ),
                ],
              ),
              const Divider(height: 22),
              _controls(),
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Text(
                  _error ??
                      _status ??
                      switch (_group) {
                        _Group.url =>
                          'Clean URL removes known tracking parameters only.',
                        _Group.qr =>
                          'Copy result returns the text, not an image.',
                        _ => 'Each tool works on the current preview.',
                      },
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: _error != null
                        ? colors.error
                        : colors.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              _result(theme),
              const SizedBox(height: 14),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 10,
                children: [
                  TextButton(onPressed: _reset, child: const Text('Reset')),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      shape: const RoundedRectangleBorder(
                        borderRadius: _radius,
                      ),
                    ),
                    onPressed: _error != null || _preview.text.trim().isEmpty
                        ? null
                        : () => Navigator.of(context).pop(_preview.text),
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: const Text('Copy result'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
