// Plays videos on real public websites in the app's own website player.
//   flutter test integration_test/websites_test.dart -d windows
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import 'package:watchparty/players/site_script.dart';
import 'package:watchparty/players/web_players.dart';
import 'package:watchparty/room/media_link.dart';
import 'package:watchparty/sync/sync_engine.dart';

const pages = {
  'plain page': 'https://www.w3schools.com/html/html5_video.asp',
  'archive.org': 'https://archive.org/details/BigBuckBunny_124',
  'Vimeo page': 'https://vimeo.com/1084537',
  'Plyr site': 'https://plyr.io/',
  'Video.js site': 'https://videojs.com/',
  'TED': 'https://www.ted.com/talks/tim_urban_inside_the_mind_of_a_master_procrastinator',
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('videos on ordinary websites', (tester) async {
    MediaKit.ensureInitialized();
    final folder = await getTemporaryDirectory();
    WebProfile.prepare('${folder.path}/watchparty-websites-test');
    var worked = 0;
    for (final MapEntry(key: name, value: address) in pages.entries) {
      final item = parseMediaLink(address)!;
      final player = SitePlayer();
      PlayerSnapshot? last;
      final sub = player.snapshots.listen((s) => last = s);
      await player.load(item);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: ListenableBuilder(
          listenable: player.needsAttention,
          builder: (context, _) => player.buildView(context),
        )),
      ));
      Future<bool> until(bool Function(PlayerSnapshot s) ok, int seconds) async {
        final watch = Stopwatch()..start();
        while (watch.elapsed.inSeconds < seconds) {
          await tester.pump(const Duration(milliseconds: 100));
          if (last != null && ok(last!)) return true;
        }
        return false;
      }

      final watch = Stopwatch()..start();
      final found = await until((s) => s.loaded, 14);
      final foundIn = watch.elapsedMilliseconds;
      var played = false, moved = false, paused = false;
      if (found) {
        player.play();
        final from = last!.positionMs;
        played = await until((s) => s.playing && s.positionMs > from + 500, 8);
        final to = player.durationMs.value * 0.6;
        player.seek(to);
        moved = await until((s) => (s.positionMs - to).abs() < 3000, 8);
        player.pause();
        paused = await until((s) => !s.playing, 4);
      }
      if (found && played && moved && paused) worked++;
      // ignore: avoid_print
      print('SITE $name: found $found (${foundIn}ms, ${player.durationMs.value ~/ 1000}s) '
          'played $played moved $moved paused $paused · ${player.needsAttention.value ?? ''}');
      await tester.pumpWidget(const SizedBox());
      await sub.cancel();
      player.dispose();
      await tester.pump(const Duration(milliseconds: 500));
    }
    // One site may be down or slow on any given day.
    expect(worked, greaterThanOrEqualTo(pages.length - 1));
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('a player inside another site\'s frame fills the window', (tester) async {
    Map<Object?, Object?> last = {};
    InAppWebViewController? web;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SiteView(
          initialUrl: 'https://example.com/',
          script: siteScript(watch: true),
          everyFrame: true,
          interactive: false,
          onCreated: (c) => web = c,
          onPlayerEvent: (a) => last = a.first as Map,
        ),
      ),
    ));
    Future<void> until(bool Function() ok, String what) async {
      final watch = Stopwatch()..start();
      while (!ok()) {
        if (watch.elapsed.inSeconds > 25) fail('timed out: $what, $last');
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await until(() => last['event'] == 'none', 'the page');
    // Inside a moved and clipped box, as real sites do.
    await web!.evaluateJavascript(
      source: "document.body.innerHTML = '<div style=\"transform:scale(1);overflow:hidden;width:640px\">"
          "<iframe width=640 height=360 allow=autoplay src=\"https://player.vimeo.com/video/76979871\"></iframe></div>'",
    );
    await until(() => last['event'] == 'position', 'the video');
    await web!.evaluateJavascript(source: 'party.controls(false); party.play(); party.seek(30);');
    await until(() => (last['position']! as num) >= 30 && last['playing'] == true, 'the jump');
    final size = await web!.evaluateJavascript(
      source: "(function(){var b=document.querySelector('iframe').getBoundingClientRect();"
          "return Math.abs(b.width-innerWidth)<2&&Math.abs(b.height-innerHeight)<2})()",
    );
    expect(size, isTrue);
    await tester.pumpWidget(const SizedBox());
  }, timeout: const Timeout(Duration(minutes: 2)));
}
