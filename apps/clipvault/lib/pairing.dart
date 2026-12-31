import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'live.dart';

Future<void> showPairing(BuildContext context, LiveLink link) =>
    showDialog<void>(context: context, builder: (_) => _PairingDialog(link));

class _PairingDialog extends StatefulWidget {
  const _PairingDialog(this.link);

  final LiveLink link;

  @override
  State<_PairingDialog> createState() => _PairingDialogState();
}

enum _Reveal { key, qr }

class _PairingDialogState extends State<_PairingDialog> {
  static const _radius = BorderRadius.all(Radius.circular(14));
  final _relay = TextEditingController();
  final _invite = TextEditingController();
  LiveLink get _link => widget.link;

  // Keep generated keys out of editable text, undo history and the clipboard.
  String? _generated;
  _Reveal? _reveal;

  @override
  void initState() {
    super.initState();
    _link.addListener(_onStatus);
  }

  void _onStatus() {
    setState(() {
      if (_link.paired) _clearInvite();
      if (!_link.active) _reveal = null;
    });
  }

  void _clearInvite() {
    _generated = null;
    _reveal = null;
    _invite.clear();
  }

  @override
  void dispose() {
    _link.removeListener(_onStatus);
    _relay.dispose();
    _invite.dispose();
    super.dispose();
  }

  bool get _ready =>
      _relay.text.trim().isNotEmpty &&
      (_generated != null || _invite.text.trim().isNotEmpty);

  void _connect() {
    if (!_ready || _link.active) return;
    FocusScope.of(context).unfocus();
    _link.connect(_relay.text, _generated ?? _invite.text);
  }

  void _disconnect() {
    _clearInvite();
    _link.disconnect();
  }

  Widget _field({required bool secret}) {
    final next = !secret && _generated == null;
    return TextField(
      controller: secret ? _invite : _relay,
      obscureText: secret,
      keyboardType: secret ? TextInputType.visiblePassword : TextInputType.url,
      textInputAction: next ? TextInputAction.next : TextInputAction.done,
      textDirection: TextDirection.ltr,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      smartDashesType: SmartDashesType.disabled,
      smartQuotesType: SmartQuotesType.disabled,
      autofillHints: null,
      onChanged: (_) => setState(() {}),
      onSubmitted: next ? null : (_) => _connect(),
      decoration: InputDecoration(
        labelText: secret ? 'Invite key' : 'Relay address',
        isDense: true,
        border: const OutlineInputBorder(borderRadius: _radius),
      ),
    );
  }

  Widget _privateInvite(String key, ColorScheme colors) {
    final showingKey = _reveal == _Reveal.key;
    final showingQr = _reveal == _Reveal.qr;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: 0.06),
        borderRadius: _radius,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Private invite',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                if (!_link.active)
                  IconButton(
                    tooltip: 'Clear invite',
                    onPressed: () => setState(_clearInvite),
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
              ],
            ),
            const Text(
              'Share only with your other device. Anyone with this key can pair.',
            ),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: () =>
                      setState(() => _reveal = showingKey ? null : _Reveal.key),
                  icon: Icon(
                    showingKey
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                  label: Text(showingKey ? 'Hide key' : 'Show key'),
                ),
                TextButton.icon(
                  onPressed: () =>
                      setState(() => _reveal = showingQr ? null : _Reveal.qr),
                  icon: const Icon(Icons.qr_code_rounded),
                  label: Text(showingQr ? 'Hide QR' : 'Show QR'),
                ),
              ],
            ),
            if (showingKey)
              SelectionContainer.disabled(
                child: Text(
                  key,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 16,
                    height: 1.5,
                  ),
                ),
              ),
            if (showingQr)
              Center(
                child: QrImageView(
                  data: key,
                  size: 190,
                  padding: const EdgeInsets.all(22),
                  backgroundColor: Colors.white,
                  semanticsLabel: 'Private invite key QR code',
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final detail = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
      height: 1.45,
    );
    final active = _link.active;
    final paired = _link.paired;
    return Dialog(
      constraints: const BoxConstraints(maxWidth: 440),
      insetPadding: const EdgeInsets.all(16),
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(borderRadius: _radius),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(
                  paired ? Icons.link_rounded : Icons.devices_rounded,
                  color: colors.primary,
                  size: 26,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Live sync', style: theme.textTheme.titleLarge),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          _link.status,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: active
                                ? colors.primary
                                : colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 18),
            if (!active) ...[
              const Text(
                'Run a self-hosted relay. Use the same wss:// address on both devices.',
              ),
              const SizedBox(height: 14),
              _field(secret: false),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                children: [
                  TextButton(
                    onPressed: () => setState(
                      () => _relay.text = 'ws://127.0.0.1:8787/live',
                    ),
                    child: const Text('Use local relay'),
                  ),
                  Text('Same machine only', style: detail),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Generate a new invite on one device and enter it on the other. Connect on both.',
              ),
              const SizedBox(height: 14),
              if (_generated == null) ...[
                _field(secret: true),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () {
                      FocusScope.of(context).unfocus();
                      setState(() {
                        _invite.clear();
                        _generated = LiveLink.newKey();
                      });
                    },
                    icon: const Icon(Icons.key_rounded),
                    label: const Text('Generate invite'),
                  ),
                ),
              ],
            ] else ...[
              if (!paired)
                const Text(
                  'Connect the other device with the same relay and invite within five minutes.',
                ),
              Text(
                _generated == null
                    ? 'Closing this dialog keeps the connection open.'
                    : 'Closing keeps the connection open, but you won’t be able to view this invite again.',
                style: detail,
              ),
              const SizedBox(height: 12),
            ],
            if (_generated case final key?) _privateInvite(key, colors),
            const Divider(height: 26),
            Text(
              'Use “Send to device” on a text clip to share it. Existing history is never uploaded. Live only · 64 KiB per clip.',
              style: detail,
            ),
            const SizedBox(height: 16),
            if (paired)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _link.syncPastes,
                onChanged: _link.setSyncPastes,
                title: const Text('Sync manual pastes'),
                subtitle: const Text(
                  'Also send text when you use Paste in the workspace. This can include sensitive information. Automatic capture, shares and edits stay local. Resets on disconnect.',
                ),
              ),
            if (active)
              OutlinedButton(
                onPressed: _disconnect,
                child: const Text('Disconnect'),
              )
            else
              FilledButton(
                onPressed: _ready ? _connect : null,
                child: const Text('Connect'),
              ),
          ],
        ),
      ),
    );
  }
}
