import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException;

import 'picture_native.dart'
    if (dart.library.js_interop) 'picture_web.dart'
    as platform;

/// Explicit clipboard access only. Call from a paste or copy action, not a watcher.
abstract final class PictureIO {
  static const _maxBytes = 4 * 1024 * 1024;
  static const _tooLarge = 'Clipboard PNG exceeds 4 MiB.';

  /// Reports API availability, not permission to access the clipboard.
  static bool get supported => platform.supported;

  /// Returns null if the clipboard does not offer a PNG representation.
  static Future<Uint8List?> read() async {
    _requireSupport();
    final Uint8List? bytes;
    try {
      bytes = await platform.readPng(_maxBytes);
    } catch (error) {
      if (error is PlatformException && error.code == 'too_large') {
        throw Exception(_tooLarge);
      }
      throw Exception(
        'Could not read the clipboard image. Check clipboard access.',
      );
    }
    return bytes == null ? null : _checkedPng(bytes);
  }

  /// Replaces the clipboard with one PNG, without creating a file.
  static Future<void> write(Uint8List png) async {
    _requireSupport();
    final bytes = _checkedPng(png);
    try {
      await platform.writePng(bytes);
    } catch (_) {
      throw Exception('Could not copy the image. Check clipboard access.');
    }
  }

  static void _requireSupport() {
    if (!supported) {
      throw Exception('PNG clipboard access is unavailable here.');
    }
  }

  // Check the container and declared canvas size without decoding image data.
  static Uint8List _checkedPng(Uint8List bytes) {
    if (bytes.length > _maxBytes) throw Exception(_tooLarge);
    const invalid = FormatException('Invalid or incomplete clipboard PNG.');
    final data = ByteData.sublistView(bytes);
    if (bytes.length < 33 ||
        data.getUint32(0) != 0x89504e47 ||
        data.getUint32(4) != 0x0d0a1a0a ||
        data.getUint32(8) != 13 ||
        data.getUint32(12) != 0x49484452) {
      // IHDR
      throw invalid;
    }
    final width = data.getUint32(16);
    final height = data.getUint32(20);
    if (width == 0 || height == 0) throw invalid;
    if (width > 8192 || height > 8192 || width * height > 16 * 1024 * 1024) {
      throw Exception('Clipboard image dimensions are too large.');
    }

    var hasImageData = false;
    var offset = 33;
    while (offset + 12 <= bytes.length) {
      final length = data.getUint32(offset);
      final type = data.getUint32(offset + 4);
      if (length > bytes.length - offset - 12) throw invalid;
      offset += 12 + length;
      if (type == 0x49444154 && length > 0) hasImageData = true; // IDAT
      if (type == 0x49454e44) {
        // IEND
        if (!hasImageData || length != 0) throw invalid;
        // Windows GlobalSize can include padding after the PNG stream.
        return offset == bytes.length ? bytes : bytes.sublist(0, offset);
      }
    }
    throw invalid;
  }
}
