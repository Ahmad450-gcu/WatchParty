import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:watchparty/app_model.dart';
import 'package:watchparty/room/api.dart';
import 'package:watchparty/room/media_link.dart';
import 'package:watchparty/call/call_controller.dart';
import 'package:watchparty/players/party_player.dart';
import 'package:watchparty/sync/sync_engine.dart';
import 'package:watchparty/room/models.dart';
import 'package:watchparty/room/room_controller.dart';
import 'package:watchparty/sync/timeline.dart';
import 'package:watchparty/ui/picture_editor.dart';
import 'package:watchparty/ui/room/chat_media.dart';
import 'package:watchparty/ui/room/chat_panel.dart';
import 'package:watchparty/ui/room/control_bar.dart';
import 'package:watchparty/ui/room/people.dart';
import 'package:watchparty/ui/room/queue_panel.dart';
import 'package:watchparty/ui/room/stage.dart';
import 'package:watchparty/ui/theme.dart';
import 'package:watchparty/ui/welcome_screen.dart';

const film = MediaItem(
  id: 'v1',
  provider: MediaProvider.youtube,
  ref: 'M7lc1UVf-VE',
  title: 'A film with quite a long name that will not fit on one line',
  durationMs: 600000,
  addedBy: 'ann',
);

RoomSnapshot snapshot({
  String me = 'ann',
  RoomSettings settings = const RoomSettings(hostOnly: false),
  Set<String> crowned = const {},
  Timeline? timeline,
  List<ChatMessage> chat = const [],
  MediaItem? current = film,
}) =>
    RoomSnapshot(
      roomId: 'room',
      name: "Ann's room",
      me: me,
      hostId: 'ann',
      crowned: crowned,
      settings: settings,
      timeline: timeline ??
          const Timeline(
            revision: 3,
            state: TimelineState.paused,
            positionMs: 65000,
            rate: 1,
            atServerMs: 0,
            by: 'bob',
            cause: 'pause',
          ),
      current: current,
      queue: const [film],
      members: const [
        Member(userId: 'ann', name: 'Ann', playback: PlaybackStatus.ready),
        Member(userId: 'bob', name: 'Bob', playback: PlaybackStatus.stalled),
      ],
      chat: chat,
      invite: const Invite(secret: 'abcdefghijklmnopqrstuv', code: 'ABCD2345'),
    );

/// A room whose connection never opens, showing whatever state we give it.
RoomController fakeRoom(RoomSnapshot state, PlayerFactory createPlayer) {
  final controller = RoomController(
    api: Api(
      Uri.parse('http://127.0.0.1:9'),
      client: MockClient((_) => Completer<http.Response>().future),
    ),
    entry: const RoomEntry(id: 'room', name: 'Room', ticket: 'none'),
    createPlayer: createPlayer,
  );
  controller
    ..room = state
    ..reloadPlayer();
  return controller;
}

Future<RoomController> show(
  WidgetTester tester,
  RoomSnapshot state,
  Widget Function(RoomController room) child, {
  double width = 340,
  double textScale = 1,
  PlayerFactory? createPlayer,
}) async {
  tester.view
    ..physicalSize = Size(width, 700)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final room = fakeRoom(state, createPlayer ?? (_) => null);
  await tester.pumpWidget(MaterialApp(
    theme: buildTheme(),
    home: MediaQuery(
      data: MediaQueryData(
        size: Size(width, 700),
        textScaler: TextScaler.linear(textScale),
      ),
      child: Scaffold(body: child(room)),
    ),
  ));
  // Dispose inside the test so its timers do not outlive it.
  addTearDown(() {});
  return room;
}

Future<void> finish(WidgetTester tester, RoomController room) async {
  await tester.pumpWidget(const SizedBox());
  room.dispose();
  await tester.pump(const Duration(seconds: 30));
}

ChatMessage message(String id, String userId, String text) => ChatMessage(
      id: id,
      userId: userId,
      name: userId == 'ann' ? 'Ann' : 'Bob',
      text: text,
      at: DateTime(2026),
    );

class _SilentPlayer extends PartyPlayer {
  _SilentPlayer() {
    siteControls.value = false;
  }
  @override
  SyncTuning get tuning => SyncTuning.web;
  @override
  bool get allowsOverlay => false;
  @override
  bool get allowsBackground => false;
  @override
  bool get interactive => siteControls.value!;
  @override
  Future<void> load(MediaItem item, {double startMs = 0}) async {}
  @override
  void play() {}
  @override
  void pause() {}
  @override
  void seek(double positionMs) {}
  @override
  void setRate(double rate) {}
  @override
  void setVolume(double volume) {}
  @override
  Widget buildView(BuildContext context) => const SizedBox.expand();
}

void main() {
  for (final gap in [10, 150, 400]) {
    testWidgets('clicks $gap ms apart count as a double-click', (tester) async {
      var playing = true;
      var fullScreen = 0;
      await tester.pumpWidget(MaterialApp(
        home: PictureClicks(
          onClick: () => playing = !playing,
          onDoubleClick: () => fullScreen++,
          child: const SizedBox.expand(),
        ),
      ));
      await tester.tap(find.byType(PictureClicks));
      await tester.pump(Duration(milliseconds: gap));
      await tester.tap(find.byType(PictureClicks));
      await tester.pump(const Duration(seconds: 1));
      expect(fullScreen, 1);
      expect(playing, isTrue);

      await tester.tap(find.byType(PictureClicks));
      await tester.pump(const Duration(seconds: 1));
      expect(fullScreen, 1);
      expect(playing, isFalse);
    });
  }

  testWidgets('the welcome screen needs a name and agreement', (tester) async {
    final sent = <Map<String, dynamic>>[];
    final model = AppModel(Api(
      Uri.parse('http://test'),
      client: MockClient((request) async {
        sent.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response('{"error":"rate_limited"}', 429);
      }),
    ));
    await tester.pumpWidget(
      MaterialApp(theme: buildTheme(), home: WelcomeScreen(model: model)),
    );
    FilledButton button() => tester.widget(find.byType(FilledButton));
    expect(button().onPressed, isNull);
    await tester.enterText(find.byType(TextField), '  Ann ');
    await tester.pump();
    expect(button().onPressed, isNull);
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(sent.single['name'], 'Ann');
    expect(find.textContaining('Too many tries'), findsOneWidget);
    expect(button().onPressed, isNotNull);
  });

  testWidgets('the welcome form stays below the logo while typing', (tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(720, 1600);
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    addTearDown(tester.view.reset);
    final model = AppModel(Api(Uri.parse('http://test')));
    await tester.pumpWidget(
      MaterialApp(theme: buildTheme(), home: WelcomeScreen(model: model)),
    );
    final form = tester.getRect(find.byType(SingleChildScrollView));
    final logo = tester.getRect(find.byType(AppBarMark));
    expect(form.top, greaterThanOrEqualTo(logo.bottom));
  });

  testWidgets('chat groups messages and hides blocked people', (tester) async {
    final room = await show(
      tester,
      snapshot(chat: [
        message('1', 'bob', 'first'),
        message('2', 'bob', 'jump to 1:05 now'),
        message('3', 'ann', 'ok'),
      ]),
      (room) => ChatPanel(room: room, onDone: () {}),
    );
    expect(find.text('Bob'), findsOneWidget);
    expect(find.textContaining('1:05', findRichText: true), findsOneWidget);
    room.blocked = {'bob'};
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ChatPanel(room: room, onDone: () {})),
    ));
    expect(find.text('first', findRichText: true), findsNothing);
    expect(find.text('ok', findRichText: true), findsOneWidget);
    await finish(tester, room);
  });

  testWidgets('says who joined and left, but not when a phone changes network',
      (tester) async {
    final room = await show(
      tester,
      snapshot(chat: [message('1', 'bob', 'hi')]),
      (room) => ListenableBuilder(
        listenable: room,
        builder: (_, _) => ChatPanel(room: room, onDone: () {}),
      ),
    );
    Map<String, dynamic> member(String id) =>
        {'userId': id, 'name': id == 'cat' ? 'Cat' : 'Bob', 'playback': 'ready'};
    Future<void> members(List<String> ids) async {
      room.connection.onMessage({
        't': 'members',
        'members': [for (final id in ids) member(id)],
        'hostId': 'ann',
        'crowned': <String>[],
      });
      await tester.pump();
    }

    await members(['ann', 'bob', 'cat']);
    expect(find.text('Cat joined'), findsOneWidget);
    await members(['ann', 'bob']);
    await tester.pump(const Duration(seconds: 3));
    await members(['ann', 'bob', 'cat']);
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('Cat left'), findsNothing);
    expect(find.text('Cat joined'), findsOneWidget);
    await members(['ann', 'cat']);
    await tester.pump(const Duration(seconds: 7));
    expect(find.text('Bob left'), findsOneWidget);
    // Back a moment later: the chat forgets it, instead of adding a line.
    await members(['ann', 'bob', 'cat']);
    expect(find.text('Bob left'), findsNothing);
    expect(find.text('Bob joined'), findsNothing);
    await finish(tester, room);
  });

  testWidgets('chat shows voice messages and photos on a narrow phone', (tester) async {
    ChatMessage withMedia(String id, Map<String, dynamic> media, [String text = '']) =>
        ChatMessage.fromJson({
          'id': id,
          'userId': 'bob',
          'name': 'Bob',
          'text': text,
          'at': 0,
          'media': media,
          'reactions': <String, dynamic>{},
        });
    final room = await show(
      tester,
      snapshot(chat: [
        withMedia('1', {
          'id': 'v',
          'kind': 'voice',
          'durationMs': 65000,
          'levels': [1, 5, 9],
        }),
        withMedia('2', {'id': 'p', 'kind': 'image', 'width': 4000, 'height': 300}, 'look'),
        withMedia('3', {'id': 'x', 'kind': 'hologram'}, 'from the future'),
      ]),
      (room) => ChatPanel(room: room, onDone: () {}),
      width: 320,
      textScale: 1.6,
    );
    expect(find.byTooltip('Play voice message'), findsOneWidget);
    expect(find.text('1:05'), findsOneWidget);
    expect(find.bySemanticsLabel('Photo from Bob'), findsOneWidget);
    expect(find.text('from the future', findRichText: true), findsOneWidget);
    expect(find.byTooltip('Record a voice message'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'hello');
    await tester.pump();
    expect(find.byTooltip('Send'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await finish(tester, room);
  });

  testWidgets('a phone keeps speed and the rest in one menu', (tester) async {
    final room = await show(
      tester,
      snapshot(),
      (r) => ControlBar(
        room: r,
        volume: 1,
        onVolume: (_) {},
        fullScreen: false,
        onFullScreen: () {},
        onAdd: () {},
      ),
      width: 320,
    );
    await tester.tap(find.byTooltip('Speed and more'));
    await tester.pumpAndSettle();
    expect(find.text('Speed for everyone'), findsOneWidget);
    expect(find.text('1.25'), findsOneWidget);
    expect(find.textContaining('Play next'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('1.5'));
    await tester.pumpAndSettle();
    expect(find.text('Speed for everyone'), findsNothing);
    await finish(tester, room);
  });

  test('a voice message is drawn with a few bars that keep its peaks', () {
    final bars = barsFrom([for (var i = 0; i < 500; i++) i == 250 ? 9 : 1]);
    expect(bars, hasLength(36));
    expect(bars.where((b) => b == 9), hasLength(1));
    expect(barsFrom([3, 4]), [3, 4]);
  });

  testWidgets('pictures for chat keep GIFs moving and stickers see-through', (tester) async {
    await tester.runAsync(() async {
      final photo = img.Image(width: 2400, height: 1200)..clear(img.ColorRgb8(200, 30, 60));
      final sent = (await pictureForChat(img.encodeJpg(photo)))!;
      expect((sent.width, sent.height, sent.gif), (1600, 800, false));
      final gif = img.encodeGif(img.Image(width: 20, height: 10));
      expect((await pictureForChat(gif))!.bytes, gif);
      final sticker = img.Image(width: 64, height: 64, numChannels: 4);
      expect((await pictureForChat(img.encodePng(sticker)))!.bytes.take(4), [137, 80, 78, 71]);
      await expectLater(pictureForChat(Uint8List(40)), throwsA(anything));
    });
  });

  testWidgets('a friend\'s website is never opened without asking', (tester) async {
    const page = MediaItem(
      id: 'w',
      provider: MediaProvider.web,
      ref: 'https://www.example.com/talk',
      title: 'A talk',
      addedBy: 'bob',
    );
    var opened = 0;
    final room = await show(
      tester,
      snapshot(current: page),
      (room) => Stage(
        room: room,
        onAdd: () {},
        onChooseFile: () {},
        onOpenSite: () => opened++,
      ),
      width: 900,
    );
    expect(find.text('Open example.com?'), findsOneWidget);
    expect(find.textContaining('Bob chose a video'), findsOneWidget);
    await tester.tap(find.text('Open website'));
    expect(opened, 1);
    await finish(tester, room);
  });

  testWidgets('a photo is framed into a small square picture', (tester) async {
    final photo = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(const Color(0xFF3366CC), BlendMode.src);
      return recorder.endRecording().toImage(600, 400);
    });
    Uint8List? result;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await showDialog<Uint8List>(
            context: context,
            builder: (_) => PictureEditor(photo: photo!),
          ),
          child: const Text('go'),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(InteractiveViewer), const Offset(-40, 0));
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.text('Use this picture'));
      for (var i = 0; i < 100 && result == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 200));
      }
    });
    final saved = img.decodeJpg(result!)!;
    expect((saved.width, saved.height), (256, 256));
    expect(result!.length, lessThan(80000));
    final middle = saved.getPixel(128, 128);
    expect(middle.b, closeTo(0xCC, 6));
  });

  testWidgets('a narrow phone keeps every control and the status', (tester) async {
    final room = await show(
      tester,
      snapshot(me: 'ann', settings: const RoomSettings()),
      (room) => Column(children: [
        PartyStatus(room: room, line: true),
        ControlBar(
          room: room,
          volume: 1,
          onVolume: (_) {},
          fullScreen: false,
          onFullScreen: () {},
          onAdd: () {},
        ),
      ]),
      width: 360,
    );
    expect(find.byTooltip('Back 10 seconds'), findsOneWidget);
    expect(find.byTooltip('Forward 10 seconds'), findsOneWidget);
    expect(find.byTooltip('Full screen'), findsOneWidget);
    expect(find.byType(PartyStatus), findsOneWidget);
    expect(tester.takeException(), isNull);
    await finish(tester, room);
  });

  testWidgets('a crown gives a guest the controls', (tester) async {
    final room = await show(
      tester,
      snapshot(me: 'bob', settings: const RoomSettings(), crowned: {'bob'}),
      (room) => ControlBar(
        room: room,
        volume: 1,
        onVolume: (_) {},
        fullScreen: false,
        onFullScreen: () {},
        onAdd: () {},
      ),
      width: 1000,
    );
    expect(tester.widget<Slider>(find.byType(Slider).first).onChanged, isNotNull);
    expect(find.byTooltip('Add something to watch'), findsOneWidget);
    await finish(tester, room);
  });

  testWidgets('only the host sees crowns to hand out', (tester) async {
    for (final (me, crowns) in [('ann', findsOneWidget), ('bob', findsNothing)]) {
      final room = await show(
        tester,
        snapshot(me: me, settings: const RoomSettings()),
        (room) => PeoplePanel(room: room, call: CallController(api: room.api, roomId: 'room')),
      );
      expect(find.byTooltip('Give Bob a crown'), crowns);
      await finish(tester, room);
    }
  });

  testWidgets('guests cannot use playback controls the host kept', (tester) async {
    final room = await show(
      tester,
      snapshot(me: 'bob', settings: const RoomSettings(hostOnly: true)),
      (room) => ControlBar(
        room: room,
        volume: 1,
        onVolume: (_) {},
        fullScreen: false,
        onFullScreen: () {},
        onAdd: () {},
      ),
      width: 1000,
    );
    final play = tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip('Play for everyone'),
        matching: find.byType(IconButton),
      ),
    );
    expect(play.onPressed, isNull);
    expect(tester.widget<Slider>(find.byType(Slider).first).onChanged, isNull);
    expect(find.byTooltip('Add something to watch'), findsNothing);
    // Their own volume is still theirs.
    expect(tester.widget<Slider>(find.byType(Slider).last).onChanged, isNotNull);
    await finish(tester, room);
  });

  testWidgets('the stage says who everyone is waiting for', (tester) async {
    for (final (waiting, expected) in [
      (['bob'], 'Waiting for Bob…'),
      (['ann'], 'Waiting for you…'),
      (['ann', 'bob'], 'Waiting for you and Bob…'),
    ]) {
      expect(
        Stage.waitingNote(snapshot(
          timeline: Timeline(
            revision: 4,
            state: TimelineState.waiting,
            positionMs: 0,
            rate: 1,
            atServerMs: 0,
            waitingFor: waiting,
            cause: 'stall',
          ),
        )),
        expected,
      );
    }
  });

  testWidgets('the service only gets clicks when its controls are wanted',
      (tester) async {
    final player = _SilentPlayer();
    final room = await show(
      tester,
      snapshot(),
      (r) => ListenableBuilder(
        listenable: r,
        builder: (_, _) => Column(children: [
          Expanded(
            child: Stage(room: r, onAdd: () {}, onChooseFile: () {}),
          ),
          ControlBar(
            room: r,
            volume: 1,
            onVolume: (_) {},
            fullScreen: false,
            onFullScreen: () {},
            onAdd: () {},
          ),
        ]),
      ),
      width: 1000,
      createPlayer: (_) => player,
    );
    expect(player.interactive, isFalse);
    await tester.tap(find.byTooltip('Quality and subtitles'));
    await tester.pump();
    expect(player.interactive, isTrue);
    expect(find.textContaining('Use the gear'), findsOneWidget);
    expect(find.byType(SeekBar), findsNothing);
    await tester.pump(const Duration(seconds: 13));
    expect(find.textContaining('Use the gear'), findsNothing);
    await tester.tap(find.byTooltip('Done'));
    await tester.pump();
    expect(player.interactive, isFalse);

    // Quick presses add up and show at once.
    player.durationMs.value = 100000;
    room.seek(20000);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byTooltip('Forward 10 seconds'));
    }
    expect(room.positionMs.value, 50000);
    await tester.pump(const Duration(milliseconds: 400));
    await finish(tester, room);
  });

  testWidgets('a picture can be sent with a phone on its side', (tester) async {
    for (final height in [92.0, 170.0, 400.0]) {
      final room = await show(
        tester,
        snapshot(),
        (r) => Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            height: height,
            child: ChatPanel(room: r, onDone: () {}, cramped: height < 100),
          ),
        ),
      );
      final field = tester.widget<TextField>(find.byType(TextField));
      await tester.runAsync(() async {
        field.contentInsertionConfiguration!.onContentInserted(
          KeyboardInsertedContent(
            mimeType: 'image/png',
            uri: 'content://picture',
            data: img.encodePng(img.Image(width: 20, height: 20)),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 500));
      });
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byTooltip('Remove picture'), findsOneWidget);
      final panel = tester.getRect(find.byType(ChatPanel));
      for (final tip in ['Send', 'Remove picture']) {
        final button = tester.getRect(find.byTooltip(tip));
        expect(panel.contains(button.topLeft) && button.bottom <= panel.bottom, isTrue,
            reason: '$tip shows at $height');
      }
      await finish(tester, room);
    }
  });

  testWidgets('an unfinished message survives a look at another tab', (tester) async {
    final room = await show(
      tester,
      snapshot(),
      (r) => ChatPanel(room: r, onDone: () {}),
    );
    await tester.enterText(find.byType(TextField), 'half a thou');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ChatPanel(room: room, onDone: () {})),
    ));
    expect(find.text('half a thou'), findsOneWidget);
    await finish(tester, room);
  });

  testWidgets('a sent message does not come back when the phone turns', (tester) async {
    final room = await show(
      tester,
      snapshot(),
      (r) => ChatPanel(key: const ValueKey('upright'), room: r, onDone: () {}),
    );
    await tester.enterText(find.byType(TextField), 'half a thou');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ChatPanel(key: const ValueKey('sideways'), room: room, onDone: () {}),
      ),
    ));
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'half a thou');
    await tester.enterText(find.byType(TextField), 'sent');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ChatPanel(key: const ValueKey('again'), room: room, onDone: () {}),
      ),
    ));
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    await finish(tester, room);
  });

  testWidgets('the progress bar keeps its room beside the chat', (tester) async {
    for (final (width, least) in [(410.0, 205.0), (780.0, 205.0)]) {
      final room = await show(
        tester,
        snapshot(),
        (r) => MediaQuery(
          data: const MediaQueryData(size: Size(780, 360)),
          child: Align(
            alignment: Alignment.bottomLeft,
            child: SizedBox(
              width: width,
              child: ControlBar(
                room: r,
                volume: 1,
                onVolume: (_) {},
                fullScreen: false,
                onFullScreen: () {},
                onAdd: () {},
              ),
            ),
          ),
        ),
        width: 1000,
      );
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(Slider)).width, greaterThan(least));
      await finish(tester, room);
    }
  });

  testWidgets('everything fits a small phone with large text', (tester) async {
    for (final build in <Widget Function(RoomController)>[
      (r) => Stage(room: r, onAdd: () {}, onChooseFile: () {}),
      (r) => ControlBar(
            room: r,
            volume: 1,
            onVolume: (_) {},
            fullScreen: false,
            onFullScreen: () {},
            onAdd: () {},
          ),
      (r) => QueuePanel(room: r, onAdd: () {}),
      (r) => ChatPanel(room: r, onDone: () {}),
    ]) {
      final room = await show(
        tester,
        snapshot(chat: [message('1', 'bob', 'hello ' * 30)]),
        build,
        width: 320,
        textScale: 1.6,
      );
      expect(tester.takeException(), isNull);
      await finish(tester, room);
    }
  });

  testWidgets('the invite dialog copies a working link', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    final room = await show(
      tester,
      snapshot(),
      (room) => Builder(
        builder: (context) => TextButton(
          onPressed: () => showInvite(context, room),
          child: const Text('open'),
        ),
      ),
      width: 600,
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('ABCD 2345'), findsOneWidget);
    await tester.tap(find.text('Copy invite link'));
    await tester.pump();
    expect(copied, 'http://127.0.0.1:9/j/room.abcdefghijklmnopqrstuv');
    await tester.pumpAndSettle();
    await finish(tester, room);
  });

  test('a video title is optional', () async {
    final item = parseMediaLink('https://youtu.be/M7lc1UVf-VE')!;
    final named = await withTitle(
      item,
      client: MockClient((_) async => http.Response('{"title":"Real name"}', 200)),
    );
    expect(named.title, 'Real name');
    final offline = await withTitle(
      item,
      client: MockClient((_) async => throw http.ClientException('offline')),
    );
    expect(offline.title, 'YouTube video');
  });
}
