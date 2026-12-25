// Runs real clients against a real local server. Start the server first:
//   cd server && npm run dev
// then: flutter test test_live
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:watchparty/room/api.dart';
import 'package:watchparty/room/models.dart';
import 'package:watchparty/room/room_connection.dart';
import 'package:watchparty/room/room_controller.dart';
import 'package:watchparty/sync/sync_engine.dart';
import 'package:watchparty/sync/timeline.dart';

import 'simulated_player.dart';

final server = Uri.parse(
  Platform.environment['SERVER_URL'] ?? 'http://127.0.0.1:8787',
);

const video = MediaItem(
  provider: MediaProvider.youtube,
  ref: 'M7lc1UVf-VE',
  title: 'Test video',
  durationMs: 1200000,
);

/// A network path that can be cut and restored.
class Wire {
  late ServerSocket _listener;
  final _open = <Socket>{};
  bool cut = false;

  Future<Uri> start() async {
    _listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _listener.listen((client) async {
      if (cut) return client.destroy();
      final upstream = await Socket.connect(server.host, server.port);
      _open.addAll([client, upstream]);
      void close() {
        client.destroy();
        upstream.destroy();
        _open.removeAll([client, upstream]);
      }

      client.listen(upstream.add, onDone: close, onError: (_) => close());
      upstream.listen(client.add, onDone: close, onError: (_) => close());
    });
    return Uri.parse('http://127.0.0.1:${_listener.port}');
  }

  void sever() {
    cut = true;
    for (final s in _open.toList()) {
      s.destroy();
    }
  }

  void restore() => cut = false;
  Future<void> stop() => _listener.close();
}

class Guest {
  Guest(this.controller, this.api);
  final RoomController controller;
  final Api api;

  RoomSnapshot get room => controller.room!;
  SimulatedPlayer get player => controller.player! as SimulatedPlayer;
  double get errorMs =>
      player.position -
      room.timeline.positionAt(
        controller.connection.clock.serverNow(monotonicMs()),
      );
}

Future<void> until(
  bool Function() condition,
  String what, {
  int seconds = 12,
}) async {
  final deadline = monotonicMs() + seconds * 1000;
  while (!condition()) {
    if (monotonicMs() > deadline) fail('Timed out waiting until $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<Guest> enter(
  String name,
  double delayMs, {
  Uri? through,
  String? code,
  SyncTuning tuning = SyncTuning.web,
}) async {
  final api = Api(through ?? server);
  await api.createProfile(name);
  final entry =
      code == null ? await api.createRoom('Live test') : await api.joinCode(code);
  final guest = Guest(
    RoomController(
      api: api,
      entry: entry,
      createPlayer: (_) => SimulatedPlayer(delayMs, tuning),
    ),
    api,
  );
  addTearDown(guest.controller.dispose);
  await until(
    () => guest.controller.room != null && guest.controller.connection.clock.isReady,
    '$name is in the room',
  );
  return guest;
}

bool playing(Guest g) => g.room.timeline.state == TimelineState.playing;

void main() {
  test('four friends stay together through a whole session', () async {
    final wire = Wire();
    final wireUri = await wire.start();
    addTearDown(wire.stop);

    final ann = await enter('Ann', 200);
    final code = ann.room.invite.code;
    final others = await Future.wait([
      enter('Bob', 700, code: code),
      enter('Cat', 100, code: code, tuning: SyncTuning.precise),
      enter('Dan', 400, code: code, through: wireUri),
    ]);
    final all = [ann, ...others];
    final dan = others[2];

    ann.controller.watchNow(video);
    await until(() => all.every(playing), 'everyone starts');

    // A command reaches everyone quickly, and everyone stops on one frame.
    await Future<void>.delayed(const Duration(seconds: 2));
    final asked = monotonicMs();
    others[0].controller.pause();
    await until(
      () => all.every((g) => g.room.timeline.state == TimelineState.paused),
      'everyone is told to pause',
    );
    final reached = monotonicMs() - asked;
    await Future<void>.delayed(const Duration(seconds: 2));
    final stopped = all.map((g) => g.player.position).toList();
    // ignore: avoid_print
    print('pause reached everyone in ${reached.round()} ms; '
        'positions ${stopped.map((p) => p.round())}');
    expect(reached, lessThan(400));
    for (final p in stopped) {
      expect(p, closeTo(ann.room.timeline.positionMs, 500));
    }

    // Two people seek at once; everyone ends up in the same place.
    ann.controller.play();
    await until(() => all.every(playing), 'everyone resumes');
    ann.controller.seek(300000);
    others[1].controller.seek(600000);
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(all.map((g) => g.room.timeline.revision).toSet(), hasLength(1));
    expect(all.map((g) => g.room.timeline.positionMs).toSet(), hasLength(1));

    // One person drops out. The others carry on, and Dan returns by himself.
    await Future<void>.delayed(const Duration(seconds: 6));
    wire.sever();
    await until(() => ann.room.members.length == 3, 'the room notices Dan left');
    expect(playing(ann), isTrue);
    await Future<void>.delayed(const Duration(seconds: 3));
    wire.restore();
    final restored = monotonicMs();
    await until(() => dan.controller.link == LinkState.online, 'Dan reconnects');
    await until(
      () => dan.controller.player != null && dan.errorMs.abs() < 500,
      'Dan is back in sync',
    );
    // ignore: avoid_print
    print('Dan resynced ${(monotonicMs() - restored).round()} ms after the '
        'network returned');
    await until(() => ann.room.members.length == 4, 'Dan is listed again');

    // Measure ordinary watching.
    await Future<void>.delayed(const Duration(seconds: 12));
    final errors = <double>[];
    for (var i = 0; i < 100; i++) {
      errors.addAll(all.map((g) => g.errorMs.abs()));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    errors.sort();
    final p95 = errors[(errors.length * 0.95).floor()];
    // ignore: avoid_print
    print('error while watching: median ${errors[errors.length ~/ 2].round()} ms, '
        '95th percentile ${p95.round()} ms, worst ${errors.last.round()} ms');
    expect(p95, lessThan(500));
  }, timeout: const Timeout(Duration(seconds: 100)));

  test('controls work straight away after the app is reopened', () async {
    final first = await enter('Ann', 100);
    final id = first.room.roomId;
    first.controller.watchNow(video);
    await until(() => playing(first), 'the film starts');
    for (var i = 0; i < 6; i++) {
      first.controller.togglePlay();
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    first.controller.leave();

    final again = RoomController(
      api: first.api,
      entry: await first.api.rejoin(id),
      createPlayer: (_) => SimulatedPlayer(100, SyncTuning.streaming),
    );
    addTearDown(again.dispose);
    await until(() => again.room != null && again.link == LinkState.online, 'back in');
    final was = again.playing;
    again.togglePlay();
    expect(again.playing, !was, reason: 'the button answers at once');
    await until(
      () => (again.room!.timeline.state == TimelineState.playing) == !was,
      'the room obeys the first press',
      seconds: 2,
    );
  });

  test('a late guest starts at the live position', () async {
    final ann = await enter('Ann', 100);
    ann.controller.watchNow(video);
    await until(() => playing(ann), 'Ann starts');
    ann.controller.seek(840000);
    await until(() => ann.room.timeline.positionMs == 840000, 'the seek lands');
    final bob = await enter('Bob', 500, code: ann.room.invite.code);
    await until(() => bob.player.position > 840000, 'Bob is near the live point');
    await Future<void>.delayed(const Duration(seconds: 5));
    expect(bob.errorMs.abs(), lessThan(500));
  });

  test('chat, queue, host control and removal', () async {
    final ann = await enter('Ann', 100);
    final bob = await enter('Bob', 100, code: ann.room.invite.code);
    final notices = <String>[];
    bob.controller.notices.listen(notices.add);

    bob.controller.chatVisible = true;
    ann.controller.chatVisible = false;
    bob.controller.sendChat('hello');
    await until(() => ann.room.chat.length == 1, 'the message arrives');
    expect(ann.controller.unread, 1);

    ann.controller.updateSettings(hostOnly: true);
    await until(() => bob.room.settings.hostOnly, 'the setting arrives');
    bob.controller.addToQueue(video);
    await until(() => notices.isNotEmpty, 'Bob is told why');
    ann.controller.addToQueue(video);
    await until(() => bob.room.queue.length == 1, 'the queue updates');

    ann.controller.removeMember(bob.room.me);
    await until(() => bob.controller.end == RoomEnd.removed, 'Bob is removed');
    await expectLater(
      bob.api.rejoin(ann.room.roomId),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'removed')),
    );
  });
}
