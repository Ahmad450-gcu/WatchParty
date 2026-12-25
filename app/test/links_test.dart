import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:watchparty/players/file_fingerprint.dart';
import 'package:watchparty/room/api.dart';
import 'package:watchparty/players/web_players.dart';
import 'package:watchparty/room/media_link.dart';
import 'package:watchparty/room/models.dart';
import 'package:watchparty/ui/room/add_media.dart';
import 'package:watchparty/ui/room/site_browser.dart';
import 'package:watchparty/ui/theme.dart';

void main() {
  test('every shape of YouTube link', () {
    for (final link in [
      'https://www.youtube.com/watch?v=M7lc1UVf-VE',
      'https://youtu.be/M7lc1UVf-VE?si=abc',
      'youtube.com/watch?list=PL1&v=M7lc1UVf-VE',
      'https://m.youtube.com/watch?v=M7lc1UVf-VE&t=30s',
      'https://www.youtube.com/shorts/M7lc1UVf-VE',
      'https://music.youtube.com/watch?v=M7lc1UVf-VE',
      'Look at this! https://youtu.be/M7lc1UVf-VE',
    ]) {
      final item = parseMediaLink(link);
      expect(item?.provider, MediaProvider.youtube, reason: link);
      expect(item?.ref, 'M7lc1UVf-VE', reason: link);
    }
  });

  test('direct links and streaming titles', () {
    final direct = parseMediaLink('https://example.com/films/My.Holiday_2024.mp4?x=1');
    expect(direct?.provider, MediaProvider.direct);
    expect(direct?.title, 'My Holiday 2024');
    expect(parseMediaLink('http://example.com/a.m3u8')?.ref, startsWith('https://'));
    expect(
      parseMediaLink('https://www.netflix.com/watch/80100172')?.service,
      StreamingService.netflix,
    );
  });

  test('any public website, without what could identify a person', () {
    MediaItem? web(String link) {
      final item = parseMediaLink(link);
      return item?.provider == MediaProvider.web ? item : null;
    }

    expect(web('https://www.example.com/page')?.title, 'example.com');
    expect(web('talks.example.org/watch?v=5&utm_source=x&session_id=1')?.ref,
        'https://talks.example.org/watch?v=5');
    expect(web('https://example.com/#/watch/7')?.ref, 'https://example.com/#/watch/7');
    expect(web('https://example.com/a?x=%2F#access_token=1')?.ref, 'https://example.com/a?x=%2F');
    for (final link in [
      'https://192.168.1.1/admin',
      'https://localhost/x',
      'https://router.local/x',
      'https://example.com:8443/x',
    ]) {
      expect(parseMediaLink(link), isNull, reason: link);
    }
    expect(tidyTitle('A talk | Example', 'example.com'), 'A talk');
    expect(tidyTitle('Blade Runner - Final Cut', 'films.org'), 'Blade Runner - Final Cut');
  });

  test('things that are not playable', () {
    for (final link in [
      '',
      'hello there',
      'https://youtube.com/@channel',
      'javascript:alert(1)',
      'file:///C:/secret.mp4',
      'https://user:pass@example.com/a.mp4',
      'https://netflix.com.evil.test/watch/1',
    ]) {
      expect(parseMediaLink(link), isNull, reason: link);
    }
  });

  test('a streaming title is shared without private address details', () {
    final item = streamingTitle(
      StreamingService.netflix,
      Uri.parse('https://www.netflix.com/watch/80100172?trackId=secret&jbv=1'),
      'Stranger Things | Netflix',
    );
    expect(item?.ref, 'https://www.netflix.com/watch/80100172');
    expect(item?.title, 'Stranger Things');
    expect(
      streamingTitle(
        StreamingService.netflix,
        Uri.parse('https://www.netflix.com/watch/1?trackId=secret'),
        'https://www.netflix.com/watch/1?trackId=secret',
      )?.title,
      'Netflix title',
    );
    expect(
      streamingTitle(
        StreamingService.netflix,
        Uri.parse('https://www.netflix.com/browse'),
        'Netflix',
      ),
      isNull,
    );
  });

  test('invitations in any form', () {
    const token = 'abcdefghijklmnopqrstuv.ABCDEFGHIJKLMNOPQRST-_';
    expect(token.length, 45);
    for (final text in [
      token,
      'https://party.example/j/$token',
      'watchparty://join/$token',
      '  https://party.example/j/$token?x=1 ',
    ]) {
      expect(Api.inviteFrom(text), token, reason: text);
    }
    expect(Api.inviteFrom('ABCD2345'), isNull);
  });

  test('fingerprints tell different cuts apart', () async {
    final folder = await Directory.systemTemp.createTemp('fingerprint');
    addTearDown(() => folder.delete(recursive: true));
    final random = Random(1);
    final bytes = List.generate(2000000, (_) => random.nextInt(256));
    final a = File('${folder.path}/a')..writeAsBytesSync(bytes);
    final b = File('${folder.path}/b')..writeAsBytesSync(bytes);
    final c = File('${folder.path}/c')..writeAsBytesSync([...bytes]..[10] ^= 1);
    final small = File('${folder.path}/d')..writeAsBytesSync([1, 2, 3]);
    final first = await fingerprintFile(a.path);
    expect(first.hash, matches(RegExp(r'^[a-f0-9]{64}$')));
    expect(await fingerprintFile(b.path), first);
    expect((await fingerprintFile(c.path)).hash, isNot(first.hash));
    expect((await fingerprintFile(small.path)).size, 3);
  });

  test('times read naturally', () {
    expect(formatTime(0), '0:00');
    expect(formatTime(65999), '1:05');
    expect(formatTime(3725000), '1:02:05');
  });

  test('streaming sites see an ordinary desktop browser', () {
    final agent = desktopAgentFor(
      'Mozilla/5.0 (Linux; Android 11; CPH2239 Build/X; wv) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Version/4.0 Chrome/159.0.8154.107 Mobile Safari/537.36',
    );
    expect(agent, contains('(X11; Linux x86_64)'));
    expect(agent, contains('Chrome/159.0.0.0 Safari'));
    expect(agent, isNot(contains('Mobile')));
    expect(desktopAgentFor('something else'), isNull);
  });
}
