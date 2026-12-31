import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('clipvault/picture');

bool get supported =>
    Platform.isAndroid ||
    Platform.isWindows ||
    Platform.isLinux ||
    Platform.isMacOS ||
    Platform.isIOS;

// Native handlers apply the byte cap before sending a channel response.
Future<Uint8List?> readPng(int _) => _channel.invokeMethod<Uint8List>('read');

Future<void> writePng(Uint8List png) =>
    _channel.invokeMethod<void>('write', png);
