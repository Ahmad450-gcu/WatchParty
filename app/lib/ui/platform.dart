import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

final bool isDesktop = Platform.isWindows || Platform.isMacOS || Platform.isLinux;

/// Matches pubspec.yaml, which a test makes sure of.
const appVersion = '0.1.2';

/// Whether [version] came out after [than]. Anything unreadable has not.
bool isNewer(String version, {String than = appVersion}) {
  List<int>? parts(String v) {
    final numbers = v.split('.').map(int.tryParse).toList();
    return numbers.length == 3 && !numbers.contains(null) ? numbers.cast() : null;
  }

  final (a, b) = (parts(version), parts(than));
  if (a == null || b == null) return false;
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}

/// Opens a web page in the person's own browser. False when that did not work.
Future<bool> openInBrowser(String address) async {
  if (Uri.tryParse(address)?.scheme != 'https') return false;
  try {
    if (Platform.isWindows) {
      await Process.start('rundll32.exe', ['url.dll,FileProtocolHandler', address]);
      return true;
    }
    return await const MethodChannel('watchparty/share')
            .invokeMethod<bool>('open', address) ??
        false;
  } on Object {
    return false;
  }
}

/// Enough room for the film and a full side panel next to each other.
bool isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= 900;
