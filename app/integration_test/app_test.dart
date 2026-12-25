// Drives the real app, with real players, against the local servers.
//   flutter test integration_test -d windows
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:watchparty/main.dart';
import 'package:watchparty/room/api.dart';
import 'package:watchparty/room/room_controller.dart';
import 'package:watchparty/sync/sync_engine.dart';
import 'package:watchparty/sync/timeline.dart';
import 'package:watchparty/ui/room/cheers.dart';
import 'package:watchparty/ui/room/control_bar.dart';
import 'package:watchparty/ui/room/stage.dart';

import '../test_live/simulated_player.dart';

final shots = Platform.environment['SHOTS'];

Future<void> shoot(WidgetTester tester, String name) async {
  if (shots == null) return;
  final view = tester.binding.renderViews.first;
  // ignore: invalid_use_of_protected_member
  final layer = view.debugLayer! as OffsetLayer;
  final image = await layer.toImage(view.paintBounds);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  File('$shots/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
}

Future<void> until(
  WidgetTester tester,
  bool Function() done,
  String what, {
  int seconds = 20,
}) async {
  final watch = Stopwatch()..start();
  while (!done()) {
    if (watch.elapsed.inSeconds > seconds) {
      await shoot(tester, 'failure');
      fail('Timed out waiting for $what');
    }
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> tapText(WidgetTester tester, String text) async {
  await until(tester, () => find.text(text).evaluate().isNotEmpty, '"$text"');
  await tester.tap(find.text(text).first);
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a first evening with the app', (tester) async {
    await runWatchParty(
      profile: 'test${DateTime.now().millisecondsSinceEpoch}',
    );
    await until(
      tester,
      () => find.byType(TextField).evaluate().isNotEmpty,
      'welcome',
    );
    await shoot(tester, '1-welcome');
    await tester.enterText(find.byType(TextField), 'Ann');
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tapText(tester, 'Continue');
    await until(
      tester,
      () => find.text('Start a room').evaluate().isNotEmpty,
      'home',
    );
    await shoot(tester, '2-home');

    await tapText(tester, 'Start a room');
    await until(
      tester,
      () => find.byType(Stage).evaluate().isNotEmpty,
      'the room',
    );
    await tester.pump(const Duration(seconds: 1));
    await shoot(tester, '3-empty-room');
    final room = tester.widget<Stage>(find.byType(Stage)).room;

    // A friend arrives with the code.
    final api = Api(room.api.base);
    await api.createProfile('Bilal');
    final friend = RoomController(
      api: api,
      entry: await api.joinCode(room.room!.invite.code),
      createPlayer: (_) => SimulatedPlayer(300, SyncTuning.web),
    );
    addTearDown(friend.dispose);
    await until(tester, () => room.room!.members.length == 2, 'the friend');

    await tapText(tester, 'Choose something');
    await shoot(tester, '4-choose');
    await tester.enterText(
      find.widgetWithText(TextField, 'Paste a link from any website'),
      'https://www.youtube.com/watch?v=M7lc1UVf-VE',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await until(
      tester,
      () =>
          room.room!.timeline.state == TimelineState.playing &&
          room.health.value == SyncHealth.synced,
      'YouTube to play in sync',
      seconds: 30,
    );
    friend.sendChat('finally! popcorn is ready');
    await until(tester, () => room.room!.chat.isNotEmpty, 'chat');
    room
      ..sendChat('go to 1:30, best part')
      ..react(room.room!.chat.first.id, '🔥');
    await tester.pump(const Duration(seconds: 5));
    await shoot(tester, '5-watching');
    // ignore: avoid_print
    print(
      'youtube drift ${room.driftMs.round()} ms, '
      'position ${room.positionMs.value.round()} ms',
    );
    expect(room.driftMs.abs(), lessThan(500));

    // Without a crown a friend cannot touch the film; with one they can.
    friend.pause();
    await tester.pump(const Duration(seconds: 2));
    expect(room.room!.timeline.state, TimelineState.playing);

    // In full screen the controls leave a still mouse alone with the film.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(200, 200));
    await tester.tap(find.byTooltip('Full screen'));
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(ControlBar), findsOneWidget);
    await until(
      tester,
      () => find.byType(ControlBar).evaluate().isEmpty,
      'the controls to go',
      // A person using this computer's mouse keeps them up meanwhile.
      seconds: 90,
    );
    await shoot(tester, '8-full-screen');
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(ControlBar), findsNothing);
    await mouse.moveTo(const Offset(260, 240));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(ControlBar), findsOneWidget);
    await tester.tap(find.byTooltip('Exit full screen'));
    await tester.pump(const Duration(seconds: 7));
    expect(find.byType(ControlBar), findsOneWidget);
    await mouse.removePointer();

    // Small signs of life from the other side.
    friend.sayTyping();
    await until(
      tester,
      () => find.textContaining('is typing').evaluate().isNotEmpty,
      'typing',
    );
    friend.cheer('🔥');
    await until(
      tester,
      () => find
          .descendant(of: find.byType(Cheers), matching: find.text('🔥'))
          .evaluate()
          .isNotEmpty,
      'the reaction',
    );
    await tester.pump(const Duration(milliseconds: 700));
    await shoot(tester, '9-reaction');

    room.setCrown(friend.room!.me, on: true);
    await until(tester, () => friend.room!.canControl, 'the crown');
    friend.pause();
    await until(
      tester,
      () => room.room!.timeline.state == TimelineState.paused,
      'the pause',
    );
    final paused = room.room!.timeline.positionMs;
    await tester.pump(const Duration(seconds: 3));
    expect(room.positionMs.value, closeTo(paused, 500));
    expect(room.room!.timeline.revision, isPositive);

    await tapText(tester, 'Join voice');
    await until(
      tester,
      () => find.byTooltip('Leave voice').evaluate().isNotEmpty,
      'voice to connect',
    );
    await tapText(tester, 'Invite');
    await shoot(tester, '6-invite');
    await tapText(tester, 'Done');
    friend.play();
    await until(
      tester,
      () =>
          room.health.value == SyncHealth.synced &&
          room.room!.timeline.state == TimelineState.playing,
      'playback to resume',
    );

    // A narrow window gets the phone layout.
    tester.view.physicalSize =
        const Size(400, 860) * tester.view.devicePixelRatio;
    addTearDown(tester.view.reset);
    await tester.pump(const Duration(seconds: 2));
    await shoot(tester, '7-phone');
    expect(tester.takeException(), isNull);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
