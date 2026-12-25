import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:watchparty/sync/clock.dart';
import 'package:watchparty/sync/sync_engine.dart';
import 'package:watchparty/sync/timeline.dart';

/// A player with realistic faults: slow starts, slow seeks, stalls and adverts.
class FakePlayer implements PlayerControls {
  FakePlayer({
    this.startDelay = 0,
    this.seekDelay = 0,
    this.speedError = 0,
    this.landsShort = 0,
  });

  /// How far before the requested spot a seek lands.
  final double landsShort;

  final double startDelay;
  final double seekDelay;

  /// Fraction by which this device's playback runs fast.
  final double speedError;

  double now = 0;
  double position = 0;
  double rate = 1;
  bool playing = false;
  bool loaded = true;
  double busyUntil = 0;
  double advertUntil = 0;
  int seeks = 0;
  int rateChanges = 0;

  bool get buffering => now < busyUntil;

  void advance(double ms) {
    if (playing && !buffering && now >= advertUntil) {
      position += ms * rate * (1 + speedError);
    }
    now += ms;
  }

  PlayerSnapshot get snapshot => PlayerSnapshot(
        loaded: loaded,
        playing: playing,
        buffering: buffering,
        positionMs: position,
      );

  @override
  void play() {
    if (!playing) busyUntil = max(busyUntil, now + startDelay);
    playing = true;
  }

  @override
  void pause() => playing = false;

  @override
  void seek(double positionMs) {
    seeks++;
    position = positionMs - landsShort;
    busyUntil = now + seekDelay;
  }

  @override
  void setRate(double value) {
    rateChanges++;
    rate = value;
  }
}

class Harness {
  Harness(
    this.player,
    SyncTuning tuning, {
    this.clockOffset = 5000,
    bool ownControls = true,
    bool alone = false,
    void Function(double positionMs)? onAnchor,
  }) {
    clock.addSample(sentMs: 0, serverMs: clockOffset + 20, receivedMs: 40);
    engine = SyncEngine(
      userId: 'me',
      clock: clock,
      player: player,
      tuning: tuning,
      onStatus: ({required stalled}) => statuses.add(stalled),
      onIntent: intents.add,
      takesIntents: () => ownControls,
      isAlone: () => alone,
      onAnchor: onAnchor,
    );
  }

  final FakePlayer player;
  final double clockOffset;
  final clock = ServerClock();
  final statuses = <bool>[];
  final intents = <PlayerIntent>[];
  late final SyncEngine engine;
  Timeline timeline = Timeline.idle;

  double get serverNow => player.now + clockOffset;
  double get trueDrift => player.position - timeline.positionAt(serverNow);

  void set(
    TimelineState state,
    double position, {
    String cause = 'play',
    String? by,
    double lead = 0,
    double rate = 1,
    List<String> waitingFor = const [],
  }) {
    timeline = Timeline(
      revision: timeline.revision + 1,
      state: state,
      positionMs: position,
      rate: rate,
      atServerMs: serverNow + lead,
      waitingFor: waitingFor,
      by: by,
      cause: cause,
    );
    engine.onTimeline(timeline, player.now);
  }

  void run(double ms, {void Function()? each}) {
    for (var t = 0.0; t < ms; t += 50) {
      player.advance(50);
      if (player.now % 250 == 0) {
        engine.onSnapshot(player.snapshot, player.now);
      } else {
        engine.tick(player.now);
      }
      each?.call();
    }
  }
}

void main() {
  group('clock', () {
    test('trusts the quickest round trip', () {
      final clock = ServerClock()
        ..addSample(sentMs: 0, serverMs: 1400, receivedMs: 600)
        ..addSample(sentMs: 1000, serverMs: 2010, receivedMs: 1020)
        ..addSample(sentMs: 2000, serverMs: 3700, receivedMs: 2900);
      expect(clock.serverNow(5000), closeTo(6000, 1));
    });

    test('ignores impossible samples', () {
      final clock = ServerClock()
        ..addSample(sentMs: 10, serverMs: 0, receivedMs: 5);
      expect(clock.isReady, isFalse);
    });
  });

  group('precise players', () {
    test('close a gap in mid-film smoothly without seeking', () {
      final h = Harness(FakePlayer(), SyncTuning.precise)
        ..set(TimelineState.playing, 0)
        ..run(8000);
      final before = h.player.seeks;
      h.player.position -= 400;
      h.run(15000);
      expect(h.player.seeks, before);
      expect(h.trueDrift.abs(), lessThan(60));
    });

    test('make up for a slow start within three seconds', () {
      final h = Harness(FakePlayer(startDelay: 500, seekDelay: 50), SyncTuning.precise)
        ..set(TimelineState.playing, 0)
        ..run(3000);
      expect(h.trueDrift.abs(), lessThan(100));
      expect(h.player.seeks, lessThanOrEqualTo(2));
    });

    test('stay together for an hour on a device that runs fast', () {
      final h = Harness(FakePlayer(speedError: 0.002), SyncTuning.precise)
        ..set(TimelineState.playing, 0)
        ..run(10000);
      final before = h.player.seeks;
      var worst = 0.0;
      h.run(3600000, each: () => worst = max(worst, h.trueDrift.abs()));
      expect(worst, lessThan(120));
      expect(h.player.seeks, before);
      expect(h.player.rateChanges, lessThan(3600));
    });

    test('jump when far away', () {
      final h = Harness(FakePlayer(seekDelay: 200), SyncTuning.precise)
        ..set(TimelineState.playing, 600000, cause: 'load')
        ..run(12000);
      expect(h.player.seeks, inInclusiveRange(1, 2));
      expect(h.trueDrift.abs(), lessThan(100));
    });
  });

  group('web players', () {
    test('converge despite slow seeks, without hunting', () {
      final h = Harness(
        FakePlayer(startDelay: 900, seekDelay: 1100),
        SyncTuning.web,
      )
        ..set(TimelineState.playing, 120000, cause: 'load')
        ..run(45000);
      expect(h.trueDrift.abs(), lessThan(500));
      final seeks = h.player.seeks;
      expect(seeks, lessThanOrEqualTo(4));
      h.run(60000);
      expect(h.player.seeks, seeks);
    });

    test('settle after joining without jumping about, however slow their seeks', () {
      for (final delay in [300.0, 700.0, 1400.0]) {
        final h = Harness(
          FakePlayer(startDelay: delay, seekDelay: delay),
          SyncTuning.web,
        )
          ..set(TimelineState.playing, 120000, cause: 'load')
          ..run(20000);
        expect(h.trueDrift.abs(), lessThan(200), reason: 'delay $delay');
        expect(h.player.seeks, lessThanOrEqualTo(1), reason: 'delay $delay');
      }
    });

    test('never jump for a small gap when someone watches alone', () {
      final h = Harness(FakePlayer(startDelay: 900), SyncTuning.web, alone: true)
        ..set(TimelineState.paused, 60000, cause: 'pause')
        ..run(3000);
      final before = h.player.seeks;
      h
        ..set(TimelineState.playing, 60000)
        ..run(30000);
      final paused = h.player.position - 500;
      h
        ..set(TimelineState.paused, paused, cause: 'pause')
        ..run(3000);
      expect(h.player.seeks, before);
    });

    test('stay together at another speed, in steps they can play', () {
      for (final rate in [0.75, 1.25, 1.75]) {
        final h = Harness(FakePlayer(startDelay: 900), SyncTuning.web)
          ..set(TimelineState.playing, 0, rate: rate);
        for (var i = 0; i < 400; i++) {
          h.run(100);
          final steps = h.player.rate / 0.05;
          expect(steps, closeTo(steps.roundToDouble(), 0.001));
        }
        expect(h.player.rate, closeTo(rate, 0.001));
        expect(h.trueDrift.abs(), lessThan(250));
      }
    });

    test('close a gap in steps of speed they can play, then play normally', () {
      final h = Harness(FakePlayer(startDelay: 900), SyncTuning.web)
        ..set(TimelineState.playing, 0);
      for (var i = 0; i < 300; i++) {
        h.run(100);
        final steps = h.player.rate / 0.05;
        expect(steps, closeTo(steps.roundToDouble(), 0.001));
        expect(h.player.rate, inInclusiveRange(0.85, 1.15));
      }
      expect(h.player.seeks, 0);
      expect(h.player.rate, 1);
      expect(h.trueDrift.abs(), lessThan(200));
      expect(h.player.rateChanges, lessThanOrEqualTo(4));
    });
  });

  group('starting and stopping', () {
    test('hold until the scheduled start', () {
      final h = Harness(FakePlayer(), SyncTuning.precise)
        ..set(TimelineState.playing, 0, lead: 300)
        ..run(250);
      expect(h.player.playing, isFalse);
      h.run(100);
      expect(h.player.playing, isTrue);
    });

    test('everyone pauses on the same frame', () {
      final h = Harness(FakePlayer(), SyncTuning.precise)
        ..set(TimelineState.playing, 0)
        ..run(5000)
        ..set(TimelineState.paused, 4700, cause: 'pause')
        ..run(3000);
      expect(h.player.playing, isFalse);
      expect(h.player.position, 4700);
    });

    test('an older update cannot undo a newer one', () {
      final h = Harness(FakePlayer(), SyncTuning.precise)
        ..set(TimelineState.playing, 0);
      final old = h.timeline;
      h
        ..set(TimelineState.paused, 1000, cause: 'pause')
        ..engine.onTimeline(old, h.player.now)
        ..run(2000);
      expect(h.player.playing, isFalse);
    });

    test('announce readiness once while the room waits', () {
      final h = Harness(FakePlayer()..loaded = false, SyncTuning.web)
        ..set(TimelineState.waiting, 0, cause: 'load', waitingFor: ['me', 'x'])
        ..run(2000);
      expect(h.statuses, isEmpty);
      h.player.loaded = true;
      h.run(2000);
      expect(h.statuses, [false]);
    });
  });

  for (final state in [TimelineState.playing, TimelineState.paused]) {
    test('joining a film that is ${state.name} tells the others once', () {
      final h = Harness(FakePlayer(), SyncTuning.web)
        ..set(state, 20000)
        ..run(12000);
      expect(h.statuses, [false]);
    });
  }

  group('stalls', () {
    test('report an advert that claims to be playing, then recovery', () {
      final h = Harness(FakePlayer(), SyncTuning.web)
        ..set(TimelineState.playing, 0)
        ..run(10000);
      h.statuses.clear();
      h.player.advertUntil = h.player.now + 6000;
      h.run(5000);
      expect(h.statuses, [true]);
      expect(h.engine.health, SyncHealth.stalled);
      h.run(5000);
      expect(h.statuses, [true, false]);
    });

    test('do not report a brief hiccup or a normal slow start', () {
      final h = Harness(FakePlayer(startDelay: 2000), SyncTuning.web)
        ..set(TimelineState.playing, 0)
        ..run(12000);
      h.player.busyUntil = h.player.now + 800;
      h.run(5000);
      expect(h.statuses, isNot(contains(true)));
    });
  });

  group('presses on a streaming service', () {
    Harness watching({double startDelay = 0, double seekDelay = 0}) => Harness(
          FakePlayer(startDelay: startDelay, seekDelay: seekDelay),
          SyncTuning.streaming,
          ownControls: false,
        )
          ..set(TimelineState.playing, 600000)
          ..run(20000);

    test('a skip acts at once and moves the picture only once', () {
      final h = watching(startDelay: 300, seekDelay: 600);
      final before = h.player.seeks;
      h.engine.anticipate(seekMs: 500000, nowMs: h.player.now);
      expect(h.player.position, 500000);
      h
        ..run(100)
        ..set(TimelineState.playing, 500000, cause: 'seek', lead: 300)
        ..run(30000);
      expect(h.player.seeks, before + 1);
      expect(h.player.playing, isTrue);
      expect(h.trueDrift.abs(), lessThan(400));
    });

    test('a slow start is made up by speed, not by a jump', () {
      final h = Harness(FakePlayer(startDelay: 1900), SyncTuning.streaming)
        ..set(TimelineState.paused, 600000, cause: 'pause')
        ..run(3000);
      final before = h.player.seeks;
      h
        ..set(TimelineState.playing, 600000)
        ..run(60000);
      expect(h.player.seeks, before);
      expect(h.trueDrift.abs(), lessThan(300));
    });

    test('someone alone never skips ahead after a slow start', () {
      late Harness h;
      h = Harness(
        FakePlayer(startDelay: 7000),
        SyncTuning.streaming,
        alone: true,
        onAnchor: (at) => h.set(TimelineState.playing, at, cause: 'sync'),
      )
        ..set(TimelineState.paused, 600000, cause: 'pause')
        ..run(3000);
      final before = h.player.seeks;
      h
        ..set(TimelineState.playing, 600000)
        ..run(20000);
      expect(h.player.seeks, before);
      expect(h.player.position, closeTo(613000, 100));
      expect(h.trueDrift.abs(), lessThan(300));
    });

    test('after a skip the room moves to the frame it landed on', () {
      late Harness h;
      var reports = 0;
      h = Harness(
        FakePlayer(seekDelay: 300, landsShort: 2300),
        SyncTuning.streaming,
        ownControls: false,
        onAnchor: (at) {
          reports++;
          h.set(TimelineState.playing, at, cause: 'sync', by: 'me');
        },
      )
        ..set(TimelineState.playing, 600000)
        ..run(8000);
      final before = h.player.seeks;
      h
        ..set(TimelineState.playing, 700000, cause: 'seek', by: 'me')
        ..run(5000);
      expect(reports, 1);
      expect(h.player.seeks, before + 1);
      expect(h.trueDrift.abs(), lessThan(200));
    });

    test('a landing the room refuses is made up by speed', () {
      var reports = 0;
      final h = Harness(
        FakePlayer(landsShort: 2300),
        SyncTuning.streaming,
        ownControls: false,
        onAnchor: (_) => reports++,
      )
        ..set(TimelineState.playing, 600000)
        ..run(8000)
        ..set(TimelineState.playing, 700000, cause: 'seek', by: 'me')
        ..run(40000);
      expect(reports, 1);
      expect(h.trueDrift.abs(), lessThan(300));
    });

    test('a pause acts at once and stays', () {
      final h = watching();
      h.engine.anticipate(playing: false, nowMs: h.player.now);
      expect(h.player.playing, isFalse);
      final at = h.player.position;
      h
        ..run(200)
        ..set(TimelineState.paused, at, cause: 'pause')
        ..run(10000);
      expect(h.player.playing, isFalse);
      expect(h.player.position, at);
    });

    test('a press the room never confirms is undone', () {
      final h = watching();
      h.engine.anticipate(playing: false, nowMs: h.player.now);
      h.run(5000);
      expect(h.player.playing, isTrue);
    });
  });

  group("the player's own controls", () {
    test('turn a click on the video into a command for everyone', () {
      final h = Harness(FakePlayer(), SyncTuning.web)
        ..set(TimelineState.playing, 0)
        ..run(5000);
      h.player.playing = false;
      h.run(250);
      expect(h.intents.single.kind, IntentKind.pause);
      expect(h.intents.single.positionMs, closeTo(5000, 300));
    });

    test('recognise a pause straight after pressing play', () {
      final h = Harness(FakePlayer(), SyncTuning.web)
        ..set(TimelineState.paused, 5000, cause: 'pause')
        ..run(3000)
        ..set(TimelineState.playing, 5000)
        ..run(700);
      h.player.playing = false;
      h.run(250);
      expect(h.intents.single.kind, IntentKind.pause);
    });

    test('never start the room when a player resumes by itself', () {
      final h = Harness(FakePlayer(), SyncTuning.web, ownControls: false)
        ..set(TimelineState.playing, 0)
        ..run(5000)
        ..set(TimelineState.paused, 5000, cause: 'pause')
        ..run(3000);
      h.player.playing = true;
      h.run(3000);
      expect(h.intents, isEmpty);
      expect(h.player.playing, isFalse);
    });

    test('recognise play even though the film loads first', () {
      // YouTube goes from paused through loading to playing.
      final h = Harness(FakePlayer(startDelay: 700), SyncTuning.web)
        ..set(TimelineState.playing, 0)
        ..run(6000)
        ..set(TimelineState.paused, 6000, cause: 'pause')
        ..run(3000);
      h.player.play();
      h.run(1000);
      expect(h.intents.single.kind, IntentKind.play);
    });

    test('recognise pause while the film is still loading', () {
      final h = Harness(FakePlayer(), SyncTuning.web)
        ..set(TimelineState.playing, 0)
        ..run(9000);
      h.player.busyUntil = h.player.now + 600;
      h.run(400);
      h.player.playing = false;
      h.run(800);
      expect(h.intents.single.kind, IntentKind.pause);
    });

    test('do not mistake a seek that lands late for the viewer', () {
      final h = Harness(FakePlayer(), SyncTuning.web)
        ..set(TimelineState.paused, 269000, cause: 'pause')
        ..run(6000);
      // The page was away for a while and only now carries out the seek.
      h.player.position = 0;
      h.run(250);
      h.intents.clear();
      h.run(6000);
      h.player.position = 269000;
      h.run(250);
      expect(h.intents, isEmpty);
    });

    test('keep a paused room paused when the player is made again', () {
      final h = Harness(FakePlayer(), SyncTuning.web)
        ..set(TimelineState.playing, 0)
        ..run(9000)
        ..set(TimelineState.paused, 9000, cause: 'pause')
        ..run(6000);
      h.player.loaded = false;
      h.run(3000);
      h.player
        ..loaded = true
        ..playing = false;
      h.run(250);
      h.player.playing = true;
      h.run(3000);
      expect(h.intents, isEmpty);
      expect(h.player.playing, isFalse);
    });

    test('recognise scrubbing', () {
      final h = Harness(FakePlayer(), SyncTuning.web)
        ..set(TimelineState.playing, 0)
        ..run(5000);
      h.player.position = 90000;
      h.run(250);
      expect(h.intents.single.kind, IntentKind.seek);
    });

    test('are not confused by our own corrections', () {
      final h = Harness(FakePlayer(seekDelay: 700, startDelay: 700), SyncTuning.web)
        ..set(TimelineState.playing, 0)
        ..run(4000)
        ..set(TimelineState.playing, 300000, cause: 'seek')
        ..run(8000)
        ..set(TimelineState.paused, 305000, cause: 'pause')
        ..run(4000)
        ..set(TimelineState.playing, 305000)
        ..run(20000);
      expect(h.intents, isEmpty);
    });
  });
}
