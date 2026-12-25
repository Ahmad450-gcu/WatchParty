// Two people play their own copy of the same file with the real media engine.
//   flutter test integration_test/file_sync_test.dart -d windows
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:watchparty/players/file_fingerprint.dart';
import 'package:watchparty/players/media_file_player.dart';
import 'package:watchparty/room/api.dart';
import 'package:watchparty/room/models.dart';
import 'package:watchparty/room/room_controller.dart';
import 'package:watchparty/sync/sync_engine.dart';
import 'package:watchparty/sync/timeline.dart';

const server = String.fromEnvironment(
  'SERVER_URL',
  defaultValue: 'http://localhost:8787',
);

/// Two minutes of near-silence, so the test needs no sample files.
Uint8List quietWav() {
  const rate = 8000, samples = rate * 120;
  final data = ByteData(44 + samples * 2);
  void text(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      data.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  data.setUint32(4, 36 + samples * 2, Endian.little);
  text(8, 'WAVEfmt ');
  data
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  text(36, 'data');
  data.setUint32(40, samples * 2, Endian.little);
  for (var i = 0; i < samples; i++) {
    data.setInt16(44 + i * 2, (sin(i / 6) * 20).round(), Endian.little);
  }
  return data.buffer.asUint8List();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  testWidgets('two copies of a file stay together', (tester) async {
    await tester.pumpWidget(const SizedBox());
    final folder = Directory.systemTemp.createTempSync('watchparty');
    addTearDown(() {
      try {
        folder.deleteSync(recursive: true);
      } on FileSystemException {
        // The media engine may still be letting go of it.
      }
    });

    Future<void> until(bool Function() done, String what) async {
      final watch = Stopwatch()..start();
      while (!done()) {
        if (watch.elapsed.inSeconds > 15) fail('Timed out waiting for $what');
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    Future<RoomController> join(String name, String? code) async {
      final path = '${folder.path}/$name.wav';
      File(path).writeAsBytesSync(quietWav());
      final api = Api(Uri.parse(server));
      await api.createProfile(name);
      final room = RoomController(
        api: api,
        entry: code == null ? await api.createRoom('Files') : await api.joinCode(code),
        createPlayer: (_) => MediaFilePlayer(localPath: path),
      );
      addTearDown(room.dispose);
      await until(() => room.room != null, '$name to join');
      return room;
    }

    final ann = await join('Ann', null);
    final bob = await join('Bob', ann.room!.invite.code);
    final copies = [
      for (final name in ['Ann', 'Bob'])
        await fingerprintFile('${folder.path}/$name.wav'),
    ];
    expect(copies[0].hash, copies[1].hash);

    ann.setCrown(bob.room!.me, on: true);
    ann.watchNow(MediaItem(
      provider: MediaProvider.file,
      ref: copies[0].hash,
      sizeBytes: copies[0].size,
      title: 'Quiet film',
    ));
    bool playing() => [ann, bob].every((r) =>
        r.room!.timeline.state == TimelineState.playing &&
        r.health.value == SyncHealth.synced);
    await until(playing, 'both to play');

    Future<double> worst(String label) async {
      await tester.pump(const Duration(seconds: 2));
      var worst = 0.0;
      final trace = <String>[];
      for (var i = 0; i < 50; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        worst = max(worst, max(ann.driftMs.abs(), bob.driftMs.abs()));
        if (i % 3 == 0) trace.add('${ann.driftMs.round()}/${bob.driftMs.round()}');
      }
      // ignore: avoid_print
      print('$label: worst drift ${worst.round()} ms; ${trace.join(' ')}');
      return worst;
    }

    expect(await worst('playing'), lessThan(250));
    bob.seek(60000);
    await until(() => ann.positionMs.value > 59000 && playing(), 'the jump');
    expect(await worst('after a jump'), lessThan(250));
    bob.pause();
    await until(
      () => ann.room!.timeline.state == TimelineState.paused,
      'the pause',
    );
    await tester.pump(const Duration(seconds: 1));
    expect((ann.positionMs.value - bob.positionMs.value).abs(), lessThan(150));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
