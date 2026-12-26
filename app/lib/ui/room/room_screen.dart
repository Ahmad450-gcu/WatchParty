import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import '../../app_model.dart';
import '../../call/call_controller.dart';
import '../../players/file_fingerprint.dart';
import '../../players/party_player.dart';
import '../../players/player_factory.dart';
import '../../room/api.dart';
import '../../room/room_connection.dart';
import '../../room/models.dart';
import '../../room/room_controller.dart';
import '../platform.dart';
import '../icons.dart';
import '../kit.dart';
import '../theme.dart';
import 'add_media.dart';
import 'chat_background.dart';
import 'chat_panel.dart';
import 'cheers.dart';
import 'control_bar.dart';
import 'options_panel.dart';
import 'people.dart';
import 'queue_panel.dart';
import 'stage.dart';

enum SideTab { chat, people, queue, options }

class RoomScreen extends StatefulWidget {
  const RoomScreen({
    required this.model,
    required this.entry,
    this.firstTab = SideTab.chat,
    @visibleForTesting this.preview,
    super.key,
  });
  final AppModel model;
  final RoomEntry entry;
  final SideTab firstTab;

  /// A room already filled in, for drawing this screen without a server.
  final RoomController? preview;

  @override
  State<RoomScreen> createState() => _RoomScreenState();
}

class _RoomScreenState extends State<RoomScreen> with WidgetsBindingObserver {
  final _files = LocalFiles();
  late final RoomController _room;
  late final CallController _call;
  late final List<StreamSubscription<String>> _notices;
  final _focus = FocusNode();
  late SideTab _tab = widget.firstTab;
  bool _panelOpen = true;

  /// On a phone, full screen starts with nothing beside the film.
  bool _panelInFull = false;
  bool _fullScreen = false;
  double _volume = 1;
  bool _duck = true;

  /// In full screen the controls and the cursor go away while nobody touches
  /// anything, and [_wake] brings them back.
  static const _restAfter = Duration(seconds: 5);
  bool _resting = false;
  Timer? _rest;
  Offset? _pointer;
  bool _pressed = false;
  bool _touchWoke = false;

  void _wake() {
    _rest?.cancel();
    _rest = _fullScreen ? Timer(_restAfter, _tryToRest) : null;
    unawaited(_noteCursor());
    if (_resting) _setResting(false);
  }

  /// Some films are windows of their own and keep the mouse movement over them
  /// to themselves, so the cursor's place is compared instead.
  Offset? _cursorAtWake;

  Future<Offset?> _cursor() async {
    if (!_fullScreen || !isDesktop) return null;
    try {
      return await screenRetriever.getCursorScreenPoint();
    } on Object {
      return null;
    }
  }

  Future<void> _noteCursor() async => _cursorAtWake = await _cursor();

  void _setResting(bool value) {
    setState(() => _resting = value);
    _room.player?.resting.value = value;
  }

  Future<void> _tryToRest() async {
    final before = _cursorAtWake;
    final cursor = await _cursor();
    if (before != null && cursor != null && (cursor - before).distance >= 3) {
      if (mounted) _wake();
      return;
    }
    if (!mounted || !_fullScreen) return;
    final player = _room.player;
    final needed = _pressed ||
        !_room.playing ||
        player == null ||
        player.problem.value != null ||
        player.needsAttention.value != null ||
        player.siteControls.value == true ||
        !(ModalRoute.of(context)?.isCurrent ?? true);
    if (needed) return _wake();
    _setResting(true);
  }

  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent) {
      _pressed = true;
      // The first touch only brings the controls back.
      _touchWoke = _resting && event.kind == PointerDeviceKind.touch;
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _pressed = false;
    } else if (_pointer case final last?
        when (event.position - last).distance < 3) {
      // Windows also reports a still mouse when the picture under it changes.
      return;
    }
    _pointer = event.position;
    if (_fullScreen) _wake();
  }

  void _onPicture() {
    if (_touchWoke) {
      _touchWoke = false;
      return;
    }
    _room.togglePlay();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addEarlyKeyEventHandler(_onPlaybackKey);
    _room = widget.preview ?? RoomController(
      api: widget.model.api,
      entry: widget.entry,
      createPlayer: _createPlayer,
      blocked: widget.model.blocked,
    );
    _call = CallController(api: widget.model.api, roomId: widget.entry.id)
      ..setBlocked(widget.model.blocked);
    _notices = [
      _room.notices.listen((n) => mounted ? showNotice(context, n) : null),
      _call.problems.listen((n) => mounted ? showNotice(context, n) : null),
    ];
    _room.addListener(_roomChanged);
    _room.onFilmPressed = () {
      _focus.requestFocus();
      _wake();
    };
    widget.model.addListener(_modelChanged);
    _call.othersSpeaking.addListener(_applyVolume);
    _room.quieten.addListener(_applyVolume);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _rest?.cancel();
    FocusManager.instance.removeEarlyKeyEventHandler(_onPlaybackKey);
    widget.model.removeListener(_modelChanged);
    if (_fullScreen) unawaited(_setFullScreen(false));
    for (final s in _notices) {
      s.cancel();
    }
    _room
      ..removeListener(_roomChanged)
      ..dispose();
    _call.dispose();
    _focus.dispose();
    super.dispose();
  }

  late final _players = PlayerMaker(widget.model.api.base, _files);
  late (bool, bool) _allowed = _allowedNow;
  (bool, bool) get _allowedNow =>
      (widget.model.streamingEnabled, widget.model.websitesEnabled);

  PartyPlayer? _createPlayer(MediaItem item) =>
      !widget.model.allows(item.provider) ||
              item.provider == MediaProvider.web && !widget.model.trustsSite(item)
          ? null
          : _players.create(item);

  void _openSite() {
    final item = _room.room?.current;
    if (item == null) return;
    unawaited(widget.model.trustSite(item));
    _room.reloadPlayer();
  }

  void _modelChanged() {
    if (_allowed != _allowedNow) {
      _allowed = _allowedNow;
      if (const {MediaProvider.streaming, MediaProvider.web}
          .contains(_room.room?.current?.provider)) {
        _room.reloadPlayer();
      }
    }
    _takeShared();
  }

  void _takeShared() {
    final room = _room.room;
    if (room == null || widget.model.pendingMedia == null) return;
    final item = widget.model.takeMedia()!;
    if (item.provider == MediaProvider.web) unawaited(widget.model.trustSite(item));
    if (room.current == null) {
      _room.watchNow(item);
    } else {
      _room.addToQueue(item);
      if (room.canControl) showNotice(context, 'Added to Up next: ${item.title}');
    }
  }

  String? _volumeItem;

  void _roomChanged() {
    if (_room.end != null) {
      unawaited(_call.leave());
      return;
    }
    // Someone paused, or the room is waiting: show it.
    if (_resting && !_room.playing) _wake();
    _takeShared();
    final item = _room.room?.current?.id;
    if (item != _volumeItem) {
      _volumeItem = item;
      _applyVolume();
    }
    if (_room.blocked != widget.model.blocked) {
      widget.model.blocked = _room.blocked;
      _call.setBlocked(_room.blocked);
    }
  }

  /// The film steps back while a friend is talking.
  void _applyVolume() {
    final quiet = _duck && _call.othersSpeaking.value;
    _room.player?.setVolume(_room.quieten.value
        ? _volume * 0.08
        : quiet
            ? _volume * 0.35
            : _volume);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _room.connection.wake();
      _room.setSuspended(false);
    } else if (state == AppLifecycleState.paused &&
        !(_room.player?.allowsBackground ?? true)) {
      // The room goes on without us, and we catch up on return.
      _room.setSuspended(true);
    }
  }

  Future<void> _setFullScreen(bool on) async {
    if (isDesktop) {
      await windowManager.setFullScreen(on);
    } else {
      await SystemChrome.setEnabledSystemUIMode(
        on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
      await SystemChrome.setPreferredOrientations(
        on
            ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
            : [],
      );
    }
  }

  void _toggleFullScreen() {
    setState(() {
      _fullScreen = !_fullScreen;
      _panelInFull = false;
    });
    _wake();
    unawaited(_setFullScreen(_fullScreen));
    _focus.requestFocus();
  }

  Future<void> _add({required bool playNow}) async {
    final item = await showAddMedia(
      context,
      _files,
      widget.model,
      playNow: playNow,
    );
    if (item == null || !mounted) return;
    playNow ? _room.watchNow(item) : _room.addToQueue(item);
  }

  Future<void> _chooseFile() async {
    final wanted = _room.room?.current;
    if (wanted == null) return;
    final path = await pickVideo();
    if (path == null || !mounted) return;
    final print = await fingerprintFile(path);
    if (!mounted) return;
    if (print.hash != wanted.ref) {
      final use = await confirm(
        context,
        title: "This isn't the same copy",
        detail: 'A different version may have scenes at different times, so you '
            'could see things before or after your friends.',
        no: 'Choose another',
        yes: 'Use it anyway',
      );
      if (!use || !mounted) return;
    }
    _files.remember(wanted.ref, path);
    _room.reloadPlayer();
  }

  void _openTab(SideTab tab) => setState(() {
        _panelOpen = true;
        _tab = tab;
      });

  /// Whether a phone's keyboard is up for the chat. There is then only room for
  /// the film, the messages and the box being typed in.
  bool _typing = false;

  bool get _phoneFull => _fullScreen && !isWide(context);

  void _togglePanel() => setState(() {
        if (_phoneFull) {
          _panelInFull = !_panelInFull;
        } else {
          _panelOpen = !_panelOpen;
        }
      });

  /// Space and the arrows always mean the film, and Esc always leaves full
  /// screen. Handled before anything else, or the volume slider or the last
  /// button clicked would take them.
  KeyEventResult _onPlaybackKey(KeyEvent event) {
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape && _fullScreen) {
      if (event is KeyDownEvent) _toggleFullScreen();
      return KeyEventResult.handled;
    }
    final room = _room.room;
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused?.widget is EditableText ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) _wake();
    if (event.logicalKey == LogicalKeyboardKey.keyF) {
      if (event is KeyDownEvent) _toggleFullScreen();
      return KeyEventResult.handled;
    }
    if (room?.current == null) return KeyEventResult.ignored;
    final VoidCallback act;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.space:
        act = _room.togglePlay;
      case LogicalKeyboardKey.arrowLeft:
        act = () => _room.seekBy(-10000);
      case LogicalKeyboardKey.arrowRight:
        act = () => _room.seekBy(10000);
      default:
        return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) room!.canControl ? act() : _room.explainNoControl();
    return KeyEventResult.handled;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    // Typing in a text box must never control the film.
    if (FocusManager.instance.primaryFocus?.context?.widget is EditableText) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.keyT && _call.pushToTalk) {
      if (event is KeyDownEvent) unawaited(_call.holdToTalk(true));
      if (event is KeyUpEvent) unawaited(_call.holdToTalk(false));
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final digit = key.keyId - LogicalKeyboardKey.digit1.keyId;
    if (digit >= 0 && digit < cheerEmoji.length && _room.room?.current != null) {
      _room.cheer(cheerEmoji[digit]);
    } else if (key == LogicalKeyboardKey.keyM && _call.joined) {
      unawaited(_call.setMic(!_call.micOn));
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    _typing = !isWide(context) &&
        _tab == SideTab.chat &&
        MediaQuery.viewInsetsOf(context).bottom > 100;
    return PopScope(
      // The phone's Back leaves full screen first, and only then the room.
      canPop: !_fullScreen,
      onPopInvokedWithResult: (left, _) {
        if (!left && _fullScreen) _toggleFullScreen();
      },
      child: Scaffold(
        body: Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: _onKey,
          child: ListenableBuilder(
            listenable: Listenable.merge([_room, _call]),
            builder: (context, _) {
              if (_room.end case final end? when end != RoomEnd.left) {
                return _Ended(reason: end);
              }
              if (_room.room == null) return const _Connecting();
              return Listener(
                onPointerHover: _onPointer,
                onPointerMove: _onPointer,
                onPointerDown: _onPointer,
                onPointerUp: _onPointer,
                onPointerCancel: _onPointer,
                child: SafeArea(child: _layout(context)),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _layout(BuildContext context) {
    final wide = isWide(context);
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final side = wide || landscape;
    final panelShown = !side || (_phoneFull ? _panelInFull : _panelOpen);
    // Reactions float over the film when its source allows that, otherwise over
    // the panel, and over the controls when there is no panel.
    final overFilm = _room.player?.allowsOverlay ?? true;
    Widget cheering(Widget child, bool here) => Stack(
          children: [
            child,
            if (here) Positioned.fill(child: Cheers(room: _room)),
          ],
        );
    _room.setChatVisible(panelShown && _tab == SideTab.chat);

    final stage = Stage(
      room: _room,
      onAdd: () => _add(playNow: true),
      onChooseFile: _chooseFile,
      onOpenSite: widget.model.websitesEnabled ? _openSite : null,
      onFullScreen: _toggleFullScreen,
      onPicture: _onPicture,
    );
    final controls = ControlBar(
      room: _room,
      volume: _volume,
      onVolume: (v) => setState(() {
        _volume = v;
        _applyVolume();
      }),
      fullScreen: _fullScreen,
      onFullScreen: _toggleFullScreen,
      onAdd: () => _add(playNow: _room.room!.current == null),
      // The top bar, which usually holds this, is away in full screen.
      trailing: side && (_fullScreen || !wide) ? _panelButton(panelShown) : null,
    );

    if (side) {
      return Column(
        children: [
          if (!_fullScreen) _topBar(wide: wide),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Column(
                    children: [
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            stage,
                            if (overFilm) Cheers(room: _room),
                            // Only hides the cursor; presses go to the film.
                            if (_resting)
                              const MouseRegion(
                                cursor: SystemMouseCursors.none,
                                hitTestBehavior: HitTestBehavior.translucent,
                              ),
                          ],
                        ),
                      ),
                      if (!_resting) cheering(controls, !overFilm && !panelShown),
                      if (!panelShown) Cameras(room: _room, call: _call, grid: false),
                    ],
                  ),
                ),
                if (panelShown)
                  Container(
                    width: wide ? 340 : 300,
                    decoration: const BoxDecoration(
                      color: Palette.panel,
                      border: Border(left: BorderSide(color: Palette.hairline)),
                    ),
                    child: cheering(_panel(strip: !wide, cameras: true), !overFilm),
                  ),
              ],
            ),
          ),
        ],
      );
    }
    return Column(
      children: [
        _topBar(wide: false),
        AspectRatio(aspectRatio: 16 / 9, child: cheering(stage, overFilm)),
        if (!_typing) ...[
          controls,
          Cameras(room: _room, call: _call, grid: false),
        ],
        Expanded(
          child: Container(
            decoration: const BoxDecoration(
              color: Palette.panel,
              border: Border(top: BorderSide(color: Palette.hairline)),
            ),
            child: cheering(_panel(strip: true, cameras: false), !overFilm),
          ),
        ),
      ],
    );
  }

  Widget _panelButton(bool open) => IconButton(
        tooltip: open ? 'Hide side panel' : 'Show side panel',
        isSelected: open,
        icon: _Dotted(
          show: !open && _room.unread > 0,
          // The panel is on the right, and so is the bar in its icon.
          child: Transform.flip(flipX: true, child: const Icon(Ic.panel)),
        ),
        onPressed: _togglePanel,
      );

  Widget _topBar({required bool wide}) {
    final room = _room.room!;
    final film = _room.player?.name.value ?? room.current?.title;
    return DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Palette.hairline)),
      ),
      child: WindowBar(
        height: 52,
        leading: [
          IconButton(
            tooltip: 'Leave room',
            icon: const Icon(Ic.back),
            onPressed: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 6),
        ],
        title: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              film ?? room.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
              style: Type.heading.copyWith(height: 1.3),
            ),
            if (film != null && !controlsHoldStatus(context))
              PartyStatus(room: _room, line: true)
            else if (film != null)
              Text(
                room.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
                style: Type.small.copyWith(height: 1.3),
              ),
          ],
        ),
        trailing: [
          if (_room.link == LinkState.reconnecting)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Semantics(
                liveRegion: true,
                label: 'Reconnecting',
                child: Row(
                  children: [
                    const Spinner(size: 13, color: Palette.warn),
                    if (wide) ...[
                      const SizedBox(width: 8),
                      Text(
                        'Reconnecting…',
                        style: Type.label.copyWith(color: Palette.warn),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          if (wide) ...[
            Faces(
              room: _room,
              call: _call,
              onTap: () => _openTab(SideTab.people),
            ),
            const SizedBox(width: 6),
            CallButtons(call: _call),
            const SizedBox(width: 6),
            OutlinedButton.icon(
              style: slim,
              onPressed: () => showInvite(context, _room),
              icon: const Icon(Ic.invite),
              label: const Text('Invite'),
            ),
            const SizedBox(width: 6),
            _panelButton(_panelOpen),
          ] else
            IconButton(
              tooltip: 'Invite',
              onPressed: () => showInvite(context, _room),
              icon: const Icon(Ic.invite),
            ),
        ],
      ),
    );
  }

  Widget _panel({required bool strip, required bool cameras}) {
    final room = _room.room!;
    return Column(
      children: [
        // Without a wide top bar, faces and voice sit here instead.
        if (strip && !_typing)
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 8, 12, 0),
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Faces(
                        room: _room,
                        call: _call,
                        most: 4,
                        behind: Palette.panel,
                        onTap: () => _openTab(SideTab.people),
                      ),
                    ),
                  ),
                ),
                CallButtons(call: _call),
              ],
            ),
          ),
        if (!_typing)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
            child: Row(
            children: [
              Expanded(
                // Each tab takes the room its word needs, and all three shrink
                // a little together where that is too much.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _tabButton(SideTab.chat, 'Chat', dot: _room.unread > 0),
                      _tabButton(SideTab.people, 'People', count: room.members.length),
                      _tabButton(SideTab.queue, 'Up next', count: room.queue.length),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Room options',
                isSelected: _tab == SideTab.options,
                icon: const Icon(Ic.roomSettings),
                onPressed: () => _openTab(SideTab.options),
              ),
            ],
          ),
        ),
        if (!_typing) const Divider(),
        if (cameras && !_typing) Cameras(room: _room, call: _call, grid: true),
        Expanded(
          child: AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : Motion.quick,
            child: KeyedSubtree(
              key: ValueKey(_tab),
              child: switch (_tab) {
                SideTab.chat => ListenableBuilder(
                    listenable: widget.model,
                    builder: (context, _) => ChatPanel(
                      room: _room,
                      onDone: _focus.requestFocus,
                      cramped: _typing,
                      look: ChatLook.named(widget.model.chatLook),
                      ownPicture: widget.model.chatPicture,
                    ),
                  ),
                SideTab.people => PeoplePanel(room: _room, call: _call),
                SideTab.queue => QueuePanel(
                    room: _room,
                    onAdd: () => _add(playNow: false),
                  ),
                SideTab.options => OptionsPanel(
                    model: widget.model,
                    room: _room,
                    call: _call,
                    duck: _duck,
                    onDuck: (on) => setState(() {
                      _duck = on;
                      _applyVolume();
                    }),
                  ),
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _tabButton(SideTab tab, String label, {int count = 0, bool dot = false}) {
    final selected = _tab == tab;
    // Three tabs have to share a narrow phone, so these grow only a little.
    final scale = MediaQuery.textScalerOf(context);
    final large = scale.scale(10) > 12;
    return Semantics(
      selected: selected,
      button: true,
      child: Pressable(
        onTap: () => _openTab(tab),
        radius: Shape.small,
        padding: EdgeInsets.zero,
        child: AnimatedContainer(
          duration: Motion.quick,
          constraints: BoxConstraints(minHeight: isDesktop ? 30 : 40),
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            color: selected ? Palette.hover : null,
            borderRadius: Shape.small,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                maxLines: 1,
                softWrap: false,
                textScaler: scale.clamp(maxScaleFactor: 1.25),
                style: Type.label.copyWith(
                  color: selected ? Palette.text : Palette.soft,
                ),
              ),
              if (count > 0 && !large) ...[
                const SizedBox(width: 6),
                Text('$count', style: Type.digits.copyWith(color: Palette.muted)),
              ],
              if (dot) ...[const SizedBox(width: 6), const _Dot()],
            ],
          ),
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot();

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'New messages',
        child: const DecoratedBox(
          decoration: BoxDecoration(color: Palette.butter, shape: BoxShape.circle),
          child: SizedBox.square(dimension: 7),
        ),
      );
}

class _Dotted extends StatelessWidget {
  const _Dotted({required this.show, required this.child});
  final bool show;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
        clipBehavior: Clip.none,
        children: [
          child,
          if (show) const Positioned(right: -3, top: -2, child: _Dot()),
        ],
      );
}

/// A bare screen that can still be left, and whose window can still be moved.
class _Bare extends StatelessWidget {
  const _Bare({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Stack(
          children: [
            Center(child: child),
            WindowBar(
              height: 52,
              leading: [
                IconButton(
                  tooltip: 'Back',
                  icon: const Icon(Ic.back),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ],
        ),
      );
}

class _Connecting extends StatelessWidget {
  const _Connecting();

  @override
  Widget build(BuildContext context) => _Bare(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Spinner(),
            const SizedBox(width: 12),
            Text('Opening the room…', style: Type.label.copyWith(color: Palette.soft)),
          ],
        ),
      );
}

class _Ended extends StatelessWidget {
  const _Ended({required this.reason});
  final RoomEnd reason;

  @override
  Widget build(BuildContext context) {
    final (title, body) = switch (reason) {
      RoomEnd.removed => ('You were removed', 'The host removed you from this room.'),
      RoomEnd.replaced => (
          'You joined from another device',
          'The room is open there now.',
        ),
      RoomEnd.signedOut => ('Your session has ended', 'Restart the app to continue.'),
      _ => ('This room has closed', 'Start a new one whenever you like.'),
    };
    return _Bare(
      child: EmptyNote(
        title: title,
        body: body,
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Back to home'),
          ),
        ],
      ),
    );
  }
}
