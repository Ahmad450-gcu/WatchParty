import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Identifies a video file without reading all of it, so that friends can check
/// they have the same copy. Uses the size plus samples from five places.
Future<({String hash, int size})> fingerprintFile(String path) async {
  const chunk = 256 * 1024;
  final file = await File(path).open();
  try {
    final size = await file.length();
    final parts = BytesBuilder(copy: false)..add(utf8.encode('v1:$size:'));
    for (var i = 0; i < 5; i++) {
      await file.setPosition(max(0, size - chunk) * i ~/ 4);
      parts.add(await file.read(chunk));
    }
    return (hash: sha256.convert(parts.takeBytes()).toString(), size: size);
  } finally {
    await file.close();
  }
}
