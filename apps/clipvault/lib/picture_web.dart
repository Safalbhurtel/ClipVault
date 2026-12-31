import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException;
import 'package:web/web.dart' as web;

const _mime = 'image/png';

bool get supported {
  try {
    if (!web.window.isSecureContext ||
        !globalContext['ClipboardItem'].typeofEquals('function')) {
      return false;
    }
    final clipboard = web.window.navigator.getProperty<JSObject?>(
      'clipboard'.toJS,
    );
    return clipboard != null &&
        clipboard['read'].typeofEquals('function') &&
        clipboard['write'].typeofEquals('function');
  } catch (_) {
    return false;
  }
}

Future<Uint8List?> readPng(int maxBytes) async {
  final items = await web.window.navigator.clipboard.read().toDart;
  for (final item in items.toDart) {
    if (!item.types.toDart.any((type) => type.toDart == _mime)) continue;
    final blob = await item.getType(_mime).toDart;
    if (blob.size > maxBytes) throw PlatformException(code: 'too_large');
    final buffer = await blob.arrayBuffer().toDart;
    return buffer.toDart.asUint8List();
  }
  return null;
}

Future<void> writePng(Uint8List png) async {
  // Issue write before yielding so the browser retains user activation.
  final data = JSObject();
  data[_mime] = web.Blob(
    <web.BlobPart>[png.toJS].toJS,
    web.BlobPropertyBag(type: _mime),
  );
  final item = web.ClipboardItem(data);
  await web.window.navigator.clipboard.write([item].toJS).toDart;
}
