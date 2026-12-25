// Draws every screen to a picture, for looking at rather than for passing:
//   GALLERY=some/folder flutter test tool/gallery_test.dart
// ignore_for_file: invalid_use_of_visible_for_testing_member, use_build_context_synchronously
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:watchparty/app_model.dart';
import 'package:watchparty/players/party_player.dart';
import 'package:watchparty/room/api.dart';
import 'package:watchparty/room/models.dart';
import 'package:watchparty/room/room_controller.dart';
import 'package:watchparty/sync/sync_engine.dart';
import 'package:watchparty/sync/timeline.dart';
import 'package:watchparty/ui/home_screen.dart';
import 'package:watchparty/ui/kit.dart';
import 'package:watchparty/ui/legal_text.dart';
import 'package:watchparty/ui/picture_editor.dart';
import 'package:watchparty/ui/room/add_media.dart';
import 'package:watchparty/ui/room/chat_background.dart';
import 'package:watchparty/ui/room/people.dart';
import 'package:watchparty/ui/room/room_screen.dart';
import 'package:watchparty/ui/settings_screen.dart';
import 'package:watchparty/ui/theme.dart';
import 'package:watchparty/ui/welcome_screen.dart';
import 'package:watchparty/players/player_factory.dart';

final folder = Platform.environment['GALLERY'];

class _Picture extends PartyPlayer {
  _Picture() {
    siteControls.value = false;
    durationMs.value = 6720000;
  }
  @override
  SyncTuning get tuning => SyncTuning.web;
  @override
  bool get allowsOverlay => false;
  @override
  bool get allowsBackground => false;
  @override
  bool get interactive => false;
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
  Widget buildView(BuildContext context) => const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF223047), Color(0xFF0E1420)],
          ),
        ),
        child: SizedBox.expand(),
      );
}

MediaItem item(String id, String title, MediaProvider p, [StreamingService? s]) =>
    MediaItem(id: id, provider: p, ref: 'r$id', title: title, service: s, addedBy: 'bob');

ChatMessage say(String id, String who, String name, String text, int minute,
        {String? reply, Map<String, List<String>> reactions = const {}}) =>
    ChatMessage(
      id: id,
      userId: who,
      name: name,
      text: text,
      at: DateTime(2026, 12, 25, 21, minute),
      replyTo: reply,
      reactions: reactions,
    );

RoomSnapshot state({bool empty = false, bool alone = false, bool waiting = false, MediaItem? film}) => RoomSnapshot(
      roomId: 'room',
      name: "Ann's room",
      me: 'ann',
      hostId: 'ann',
      crowned: const {'sara9'},
      settings: const RoomSettings(),
      timeline: Timeline(
        revision: 3,
        state: empty
            ? TimelineState.idle
            : waiting
                ? TimelineState.waiting
                : TimelineState.playing,
        positionMs: 2467000,
        rate: 1,
        atServerMs: 0,
        waitingFor: waiting ? const ['bob'] : const [],
        by: empty ? null : 'bob',
        cause: waiting ? 'stall' : 'play',
      ),
      current: empty ? null : film ?? item('1', 'The Lighthouse Keeper', MediaProvider.streaming, StreamingService.netflix),
      queue: empty
          ? const []
          : [
              item('2', 'Planet Earth: Coastal Seas', MediaProvider.youtube),
              item('3', 'Holiday video 2019', MediaProvider.file),
            ],
      members: [
        const Member(userId: 'ann', name: 'Ann', playback: PlaybackStatus.ready),
        if (!alone) ...[
          const Member(userId: 'bob', name: 'Bilal', playback: PlaybackStatus.stalled),
          const Member(userId: 'sara9', name: 'Sara', playback: PlaybackStatus.ready),
        ],
      ],
      chat: empty
          ? const []
          : [
              say('1', 'bob', 'Bilal', 'finally! popcorn is ready', 2, reactions: {'🔥': ['ann'], '😂': ['bob', 'sara9']}),
              say('2', 'bob', 'Bilal', 'nobody skip the intro', 2),
              say('3', 'sara9', 'Sara', 'who IS that at the window', 9),
              say('4', 'ann', 'Ann', 'go back to 38:20, he was there the whole time', 10, reply: '3'),
              say('5', 'sara9', 'Sara', 'no way', 11),
            ],
      invite: const Invite(secret: 'abcdefghijklmnopqrstuv', code: 'ABCD2345'),
    );

void main() {
  setUpAll(() async {
    Future<void> font(String family, List<String> files) async {
      final loader = FontLoader(family);
      for (final f in files) {
        loader.addFont(File(f).readAsBytes().then((b) => ByteData.sublistView(b)));
      }
      await loader.load();
    }

    await font('WatchParty Sans', [for (final w in [400, 500, 600, 700]) 'assets/fonts/Sans-$w.ttf']);
    await font('WatchParty Display', ['assets/fonts/Display-800.ttf']);
    await font('Phosphor', ['assets/fonts/Phosphor.ttf']);
    await font('PhosphorFill', ['assets/fonts/Phosphor-Fill.ttf']);
    if (Platform.isWindows) {
      await font('Segoe UI Emoji', ['C:/Windows/Fonts/seguiemj.ttf']);
      await font('Segoe UI', ['C:/Windows/Fonts/segoeui.ttf']);
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), (c) async => c.method.startsWith('is') ? false : null);
  });

  final model = AppModel(Api(
    Uri.parse('http://test'),
    client: MockClient((request) async {
      if (request.url.path == '/v1/rooms') {
        final now = DateTime.now().millisecondsSinceEpoch;
        String room(int i, String name, int minutes, String? title) =>
            '{"id":"$i","name":"$name","lastSeen":${now - minutes * 60000},"lastTitle":${title == null ? null : '"$title"'}}';
        return http.Response(
          '{"rooms":[${[
            room(1, "Ann's room", 12, 'All of Us Are Dead'),
            room(2, "Bilal's room", 190, 'Planet Earth: Coastal Seas'),
            room(3, "Ann's room", 1700, 'Holiday video 2019'),
            room(4, "Sara's room", 9000, null),
          ].join(',')}]}',
          200,
        );
      }
      return Completer<http.Response>().future;
    }),
  ))
    ..profile = const Profile(id: 'ann', name: 'Ann', token: 't')
    ..ready = true;

  Future<void> draw(
    WidgetTester tester,
    String name,
    Widget screen, {
    Size size = const Size(1280, 720),
    double text = 1,
    Future<void> Function(BuildContext context)? then,
    void Function(WidgetTester tester)? act,
  }) async {
    if (folder == null) return;
    debugDisableShadows = false;
    tester.view
      ..physicalSize = size * 1.5
      ..devicePixelRatio = 1.5;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    late BuildContext inside;
    await tester.pumpWidget(RepaintBoundary(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        home: Builder(builder: (context) {
          inside = context;
          return screen;
        }),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 400));
    // Pictures only decode outside the test's own clock.
    await tester.runAsync(() async {
      for (final e in find.byType(Image, skipOffstage: false).evaluate().toList()) {
        final image = (e.widget as Image).image;
        if (image is AssetImage) await precacheImage(image, e);
      }
    });
    await tester.pump(const Duration(milliseconds: 100));
    if (then != null) {
      unawaited(then(inside));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }
    act?.call(tester);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    final box = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
    await tester.runAsync(() async {
      final image = await box.toImage(pixelRatio: 1.25);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$folder/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
    debugDisableShadows = true;
    final problem = tester.takeException();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 40));
    tester.view.reset();
    tester.platformDispatcher.clearAllTestValues();
    expect(problem, isNull, reason: name);
  }

  RoomController room(RoomSnapshot snapshot) => RoomController(
        api: Api(Uri.parse('http://127.0.0.1:9'), client: MockClient((_) => Completer<http.Response>().future)),
        entry: const RoomEntry(id: 'room', name: 'Room', ticket: 'none'),
        createPlayer: (item) => item.provider == MediaProvider.web ? null : _Picture(),
      )
        ..room = snapshot
        ..health.value = SyncHealth.synced
        ..reloadPlayer();

  Widget party(RoomSnapshot snapshot, {SideTab tab = SideTab.chat}) => RoomScreen(
        model: model,
        entry: const RoomEntry(id: 'room', name: 'Room', ticket: 'none'),
        preview: room(snapshot)
          ..positionMs.value = 2467000
          ..health.value = SyncHealth.synced,
        firstTab: tab,
      );

  const phone = Size(390, 800);
  final fresh = AppModel(model.api);

  testWidgets('welcome', (t) async {
    await draw(t, '01-welcome', WelcomeScreen(model: fresh));
    await draw(t, '02-welcome-phone', WelcomeScreen(model: fresh), size: phone);
  });
  testWidgets('home', (t) async {
    await draw(t, '03-home', HomeScreen(model: model));
    await draw(t, '04-home-phone', HomeScreen(model: model), size: phone);
    await draw(t, '05-settings', SettingsScreen(model: model));
  });
  testWidgets('room', (t) async {
    await draw(t, '06-room-empty', party(state(empty: true, alone: true)));
    await draw(t, '07-room-chat', party(state()));
    await draw(t, '08-room-people', party(state(waiting: true), tab: SideTab.people));
    await draw(t, '09-room-queue', party(state(), tab: SideTab.queue));
    await draw(t, '10-room-options', party(state(), tab: SideTab.options));
    await draw(t, '11-room-phone', party(state()), size: phone);
    await draw(t, '11b-room-phone-side', party(state()), size: const Size(800, 360));
    await draw(t, '11c-room-phone-empty', party(state(empty: true, alone: true)), size: const Size(360, 740));
    await draw(t, '12-room-small', party(state()), size: const Size(760, 520));
    await draw(t, '13-room-large-text', party(state(waiting: true)), size: const Size(320, 640), text: 1.5);
  });
  testWidgets('backgrounds and websites', (t) async {
    for (final (i, look) in ChatLook.values.indexed) {
      if (look == ChatLook.own || look == ChatLook.plain) continue;
      model.chatLook = look.name;
      await draw(t, '2$i-chat-${look.name}', party(state()));
    }
    model.chatLook = null;
    const talk = MediaItem(
      id: 'w', provider: MediaProvider.web, ref: 'https://www.ted.com/talks/1', title: 'A talk', addedBy: 'bob');
    await draw(t, '30-ask-site', party(state(film: talk)));
    final photo = (await t.runAsync(() async {
      final codec = await ui.instantiateImageCodec(File('assets/art/friends.webp').readAsBytesSync());
      return (await codec.getNextFrame()).image;
    }))!;
    await draw(t, '31-picture', SettingsScreen(model: model),
        then: (c) => showPanel<void>(c, (_) => PictureEditor(photo: photo)));
  });
  testWidgets('dialogs', (t) async {
    Widget back() => party(state());
    await draw(t, '14-add', back(),
        then: (c) => showAddMedia(c, LocalFiles(), model, playNow: true),
        act: (t) {
          t.testTextInput.enterText('https://youtu.be/M7lc1UVf-VE');
        });
    final r = room(state());
    await draw(t, '15-invite', back(), then: (c) => showInvite(c, r));
    await draw(t, '16-report', back(), then: (c) => showReport(c, r, 'bob', 'Bilal', null));
    await draw(t, '17-confirm', back(),
        then: (c) => confirm(c, title: 'Remove Bilal?', detail: "They won't be able to rejoin this room.", yes: 'Remove', danger: true));
    await draw(t, '18-legal', back(), then: showLegal);
    await draw(t, '19-add-phone', back(), size: phone, then: (c) => showAddMedia(c, LocalFiles(), model, playNow: false));
    r.dispose();
  });
}
