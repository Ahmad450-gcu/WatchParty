import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:watchparty/players/web_players.dart';

final class _Point extends Struct {
  @Int32()
  external int x;
  @Int32()
  external int y;
}

/// Whether Windows would give a click in the middle of the page to the page.
bool _pageTakesClicks() {
  final user = DynamicLibrary.open('user32.dll');
  final find = user.lookupFunction<
      IntPtr Function(IntPtr, IntPtr, Pointer<Uint16>, Pointer<Uint16>),
      int Function(int, int, Pointer<Uint16>, Pointer<Uint16>)>('FindWindowExW');
  final owner = user.lookupFunction<Uint32 Function(IntPtr, Pointer<Uint32>),
      int Function(int, Pointer<Uint32>)>('GetWindowThreadProcessId');
  final memory = DynamicLibrary.open('kernel32.dll');
  final allocate = memory.lookupFunction<Pointer<Uint32> Function(Uint32, IntPtr),
      Pointer<Uint32> Function(int, int)>('LocalAlloc');
  final hit = user.lookupFunction<IntPtr Function(IntPtr, _Point, Uint32),
      int Function(int, _Point, int)>('ChildWindowFromPointEx');
  final id = allocate(0x40, 16);
  final point = id.cast<_Point>() + 1;
  point.ref
    ..x = 300
    ..y = 300;
  const name = 'FLUTTERVIEW';
  final text = allocate(0x40, 64).cast<Uint16>();
  for (var i = 0; i < name.length; i++) {
    text[i] = name.codeUnitAt(i);
  }
  for (var top = find(0, 0, nullptr, nullptr);
      top != 0;
      top = find(0, top, nullptr, nullptr)) {
    owner(top, id);
    final view = find(top, 0, text, nullptr);
    if (id.value != pid || view == 0) continue;
    // Skips hidden (1) and disabled (2) windows, as Windows does for a click.
    final target = hit(view, point.ref, 3);
    if (target == 0) throw StateError('The window is too small.');
    return target != view;
  }
  throw StateError('The page has no window.');
}

/// Plays Google's public Widevine demo in the surface used for streaming
/// services, so protected playback can be checked without anyone's account.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('protected video plays', (tester) async {
    final support = await getApplicationSupportDirectory();
    WebProfile.prepare('${support.path}/browser-drm-test');
    InAppWebViewController? web;
    final interactive = ValueNotifier(true);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(title: const Text('Protected video test')),
          body: Padding(
            padding: const EdgeInsets.only(right: 300),
            child: ValueListenableBuilder(
              valueListenable: interactive,
              builder: (_, value, _) => SiteView(
                initialUrl: 'https://example.com/',
                desktopSite: true,
                interactive: value,
                onCreated: (controller) => web = controller,
              ),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (web != null && !(await web!.isLoading()) && i > 40) break;
    }
    Future<void> hold(int seconds) async {
      for (var i = 0; i < seconds * 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    // The page must sit exactly under the bar and beside the empty column.
    final size = await web!.evaluateJavascript(
      source: 'innerWidth + "x" + innerHeight',
    );
    final box = tester.getSize(find.byType(SiteView));
    debugPrint('page $size, widget $box');
    final sides = '$size'.split('x').map(double.parse).toList();
    // Whole screen pixels, so up to one apart.
    expect(sides[0], closeTo(box.width, 1));
    expect(sides[1], closeTo(box.height, 1));
    expect(_pageTakesClicks(), isTrue);
    interactive.value = false;
    await hold(1);
    expect(_pageTakesClicks(), isFalse);
    interactive.value = true;
    await hold(1);
    expect(_pageTakesClicks(), isTrue);
    debugPrint('clicks go where they should');
    unawaited(
      showDialog<void>(
        context: tester.element(find.byType(SiteView)),
        builder: (_) => const AlertDialog(title: Text('A dialog on top')),
      ),
    );
    await hold(2);
    expect(_pageTakesClicks(), isFalse);
    Navigator.of(tester.element(find.byType(AlertDialog))).pop();
    await hold(1);
    final result = await web!.callAsyncJavaScript(
      functionBody: r'''
      await new Promise((r, x) => {
        const s = document.createElement('script');
        s.src = 'https://cdn.jsdelivr.net/npm/shaka-player@4/dist/shaka-player.compiled.js';
        s.onload = r; s.onerror = () => x(new Error('demo player blocked'));
        document.head.append(s);
      });
      document.body.innerHTML = '<video muted style="width:100%"></video>';
      const v = document.querySelector('video'), p = new shaka.Player();
      await p.attach(v);
      const level = ['SW_SECURE_CRYPTO'];
      p.configure({drm: {
        servers: {'com.widevine.alpha': 'https://cwip-shaka-proxy.appspot.com/no_auth'},
        advanced: {'com.widevine.alpha': {videoRobustness: level, audioRobustness: level}}}});
      try {
        await p.load('https://storage.googleapis.com/shaka-demo-assets/angel-one-widevine/dash.mpd');
        await v.play();
      } catch (e) { return {error: String(e.code ?? e), agent: navigator.userAgent}; }
      await new Promise(r => setTimeout(r, 6000));
      const levels = {};
      for (const system of ['com.widevine.alpha', 'com.microsoft.playready.recommendation'])
        for (const robustness of system.includes('alpha')
            ? ['SW_SECURE_CRYPTO', 'SW_SECURE_DECODE', 'HW_SECURE_ALL'] : ['2000', '3000']) {
          levels[system.split('.')[1] + ' ' + robustness] = await navigator
            .requestMediaKeySystemAccess(system, [{initDataTypes: ['cenc'],
              videoCapabilities: [{contentType: 'video/mp4;codecs="avc1.42E01E"', robustness}]}])
            .then(() => true, () => false);
        }
      return {seconds: v.currentTime, width: v.videoWidth, protected: !!v.mediaKeys,
        agent: navigator.userAgent, levels};
      ''',
    );
    debugPrint('protected video: ${result?.value ?? result?.error}');
    await hold(3);
    final value = (result!.value as Map).cast<String, dynamic>();
    expect(value['protected'], isTrue, reason: '$value');
    expect(value['seconds'] as num, greaterThan(3));
  }, timeout: const Timeout(Duration(seconds: 90)));
}
