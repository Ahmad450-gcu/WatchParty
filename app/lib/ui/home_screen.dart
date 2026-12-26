import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../app_model.dart';
import '../room/api.dart';
import 'icons.dart';
import 'kit.dart';
import 'picks.dart';
import 'platform.dart';
import 'room/room_screen.dart';
import 'settings_screen.dart';
import 'theme.dart';
import 'welcome_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({required this.model, super.key});
  final AppModel model;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  static const _starting = 'start';
  static const _joining = 'join';

  final _code = TextEditingController();
  List<RecentRoom>? _recent;

  /// What is being opened: a room's id, or one of the two forms.
  String? _opening;
  bool get _busy => _opening != null;

  final _page = ScrollController();

  /// The film a new room is being opened for.
  Pick? _starter;
  String? _joinError;

  AppModel get _model => widget.model;

  @override
  void initState() {
    super.initState();
    _model.addListener(_checkInvite);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadRecent());
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkInvite());
  }

  @override
  void dispose() {
    _again?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _page.dispose();
    _model.removeListener(_checkInvite);
    _code.dispose();
    super.dispose();
  }

  void _checkInvite() {
    if (!mounted) return;
    // A shared video with no room open starts one; the room then plays it.
    if (!_busy && _model.pendingInvite == null && _model.pendingMedia != null) {
      _create();
      return;
    }
    if (_model.pendingInvite == null) return;
    // An invitation opened from outside replaces whatever is on screen.
    Navigator.of(context).popUntil((route) => route.isFirst);
    if (_busy) return; // Runs again as soon as the open room has closed.
    final invite = _model.takeInvite()!;
    unawaited(_enter(_joining, () => _model.api.joinInvite(invite)));
  }

  /// Whether the server could not be reached, and when to try again.
  bool _offline = false;
  Timer? _again;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_loadRecent());
  }

  Future<void> _loadRecent() async {
    _again?.cancel();
    try {
      final rooms = await _model.api.recentRooms();
      if (!mounted) return;
      setState(() {
        _recent = rooms;
        _offline = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _recent ??= const [];
        _offline = error.code == 'offline';
      });
      if (_offline) _again = Timer(const Duration(seconds: 10), _loadRecent);
      // Goes back to the first screen when the account no longer exists.
      if (error.code == 'signed_out') unawaited(_model.refreshBlocked());
    }
  }

  Future<void> _enter(String what, Future<RoomEntry> Function() open) async {
    if (_busy) return;
    setState(() {
      _opening = what;
      _joinError = null;
    });
    try {
      final entry = await open();
      if (!mounted) return;
      _code.clear();
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => RoomScreen(model: _model, entry: entry),
        ),
      );
      unawaited(_loadRecent());
    } on ApiException catch (error) {
      if (mounted) setState(() => _joinError = explainError(error.code));
    } finally {
      if (mounted) {
        setState(() {
          _opening = null;
          _starter = null;
        });
        if (_model.pendingInvite != null) _checkInvite();
      }
    }
  }

  void _create() {
    final name = _model.profile!.name;
    unawaited(_enter(_starting, () => _model.api.createRoom("$name's room")));
  }

  void _join() {
    final input = _code.text.trim();
    if (input.isEmpty) return;
    final invite = Api.inviteFrom(input);
    unawaited(
      _enter(
        _joining,
        () => invite != null
            ? _model.api.joinInvite(invite)
            : _model.api.joinCode(input.length > 20 ? input.substring(0, 20) : input),
      ),
    );
  }

  void _openSettings() =>
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => SettingsScreen(model: _model)));

  void _watch(Pick pick) {
    _model.pendingMedia = pick.item;
    _starter = pick;
    _create();
  }

  @override
  Widget build(BuildContext context) {
    final wide = isWide(context);
    final side = wide ? 48.0 : 20.0;
    final recent = _recent;
    return Scaffold(
      backgroundColor: Palette.velvet,
      body: Stack(
        children: [
          // The picture melts into the velvet on its left and lower edges.
          ListenableBuilder(
            listenable: _page,
            builder: (context, child) => Positioned(
              top: -_scrolled,
              right: 0,
              left: wide ? 180 : 0,
              height: wide ? 420 : 300,
              child: child!,
            ),
            child: Opacity(
              opacity: wide ? 1 : 0.55,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.asset(
                    'assets/art/spring.webp',
                    fit: BoxFit.cover,
                    alignment: const Alignment(0.45, -0.6),
                    excludeFromSemantics: true,
                  ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Palette.velvet, Color(0x993A0A19), Color(0x003A0A19)],
                        stops: [0, 0.32, 0.62],
                      ),
                    ),
                  ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x663A0A19), Color(0x003A0A19), Palette.velvet],
                        stops: [0, 0.3, 0.98],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SafeArea(
            child: ListView(
              controller: _page,
              padding: EdgeInsets.only(top: wide ? 88 : 84, bottom: 40),
              children: [
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: side),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: _start(wide),
                    ),
                  ),
                ),
                SizedBox(height: wide ? 36 : 40),
                if (recent == null)
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: side),
                    child: const Align(
                      alignment: Alignment.centerLeft,
                      child: Spinner(color: Palette.blush),
                    ),
                  ),
                if (recent != null && recent.isNotEmpty) ...[
                  _Shelf(
                    title: 'Your rooms',
                    side: side,
                    itemWidth: wide ? 240 : 220,
                    children: [
                      for (final room in recent.take(8))
                        Still(
                          url: room.lastThumbnail,
                          poster: room.lastTitle,
                          // A made-up poster already says the film's title.
                          title: room.lastThumbnail == null
                              ? room.name
                              : room.lastTitle ?? room.name,
                          detail: room.lastThumbnail == null
                              ? 'Last open ${_ago(room.lastSeen)}'
                              : '${room.name} · ${_ago(room.lastSeen)}',
                          width: wide ? 240 : 220,
                          busy: _opening == room.id,
                          onTap: _busy
                              ? null
                              : () => _enter(room.id, () => _model.api.rejoin(room.id)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                ],
                if (recent != null)
                  _Shelf(
                    title: 'Short films to try together',
                    detail: 'Free, and ready in one press.',
                    side: side,
                    itemWidth: wide ? 220 : 190,
                    children: [
                      for (final pick in picks)
                        Still(
                          url: pick.still,
                          title: pick.title,
                          detail: '${pick.about} · ${pick.minutes} min',
                          width: wide ? 220 : 190,
                          busy: _opening == _starting && _starter == pick,
                          onTap: _busy ? null : () => _watch(pick),
                        ),
                    ],
                  ),
                Padding(
                  padding: EdgeInsets.fromLTRB(side, 28, side, 0),
                  child: Text(
                    'Pictures: (CC BY) Blender Foundation, studio.blender.org',
                    style: Type.small.copyWith(fontSize: 11, color: Palette.muted),
                  ),
                ),
              ],
            ),
          ),
          // Films scroll away under the top edge, not through it.
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: ListenableBuilder(
              listenable: _page,
              builder: (context, child) => ColoredBox(
                color: Palette.velvet.withValues(alpha: (_scrolled / 40).clamp(0, 1)),
                child: child,
              ),
              child: SafeArea(
                bottom: false,
                child: Stack(
                  children: [
                    if (isDesktop) ...[
                      AppBarMark(wordmark: wide),
                      PositionedDirectional(end: 152, top: 6, child: _profile(wide)),
                    ] else
                      AppBarMark(
                        height: 56,
                        trailing: [_profile(wide), const SizedBox(width: 8)],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  double get _scrolled => _page.hasClients ? max(0, _page.offset) : 0;

  Widget _profile(bool wide) {
    final me = _model.profile!;
    return Tooltip(
      message: 'Settings',
      child: Pressable(
        onTap: _openSettings,
        radius: const BorderRadius.all(Radius.circular(24)),
        padding: const EdgeInsets.fromLTRB(5, 4, 10, 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Avatar(id: me.id, name: me.name, picture: _model.pictureUrl, behind: Colors.transparent),
            if (wide) ...[
              const SizedBox(width: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: Text(me.name, overflow: TextOverflow.ellipsis, style: Type.label),
              ),
            ],
            const SizedBox(width: 8),
            const Icon(Ic.settings, size: 18, color: Palette.soft),
          ],
        ),
      ),
    );
  }

  Widget _start(bool wide) {
    final field = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: TextField(
            controller: _code,
            enabled: !_busy,
            autocorrect: false,
            onSubmitted: (_) => _join(),
            decoration: InputDecoration(
              hintText: 'Code or invite link',
              hintStyle: Type.body.copyWith(color: Palette.blush.withValues(alpha: 0.75)),
              errorText: _joinError,
              fillColor: const Color(0xCC561429),
              border: _rounded(Colors.transparent),
              enabledBorder: _rounded(const Color(0x40F0B9B9)),
              disabledBorder: _rounded(Colors.transparent),
              focusedBorder: _rounded(Palette.butter),
              contentPadding: EdgeInsets.symmetric(
                horizontal: 20,
                vertical: isDesktop ? 14 : 15,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        ListenableBuilder(
          listenable: _code,
          builder: (context, _) => OutlinedButton(
            style: ButtonStyle(
              // As tall as the box beside it.
              minimumSize: WidgetStatePropertyAll(Size(72, isDesktop ? 48 : 54)),
              backgroundColor: const WidgetStatePropertyAll(Palette.velvetRaised),
            ),
            onPressed: _busy || _code.text.trim().isEmpty ? null : _join,
            child: _opening == _joining ? const Spinner() : const Text('Join'),
          ),
        ),
      ],
    );
    final start = FilledButton.icon(
      style: const ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size(0, 48)),
        padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 24)),
      ),
      onPressed: _busy ? null : _create,
      icon: _opening == _starting && _starter == null
          ? const Spinner(color: Palette.onButter)
          : const Icon(Ic.plus),
      label: const Text('Start a room'),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          "What's on tonight, ${_model.profile!.name}?",
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: Type.display.copyWith(fontSize: wide ? 48 : 34),
        ),
        const SizedBox(height: 12),
        Text(
          'Open a private room and send your friends the link, or join theirs.',
          style: Type.body.copyWith(fontSize: 16, color: Palette.blush),
        ),
        const SizedBox(height: 26),
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              start,
              const SizedBox(width: 12),
              Expanded(child: field),
            ],
          )
        else ...[
          start,
          const SizedBox(height: 12),
          field,
        ],
        if (_offline)
          const Padding(
            padding: EdgeInsets.only(top: 16),
            child: _Line(
              icon: Spinner(size: 14, color: Palette.warn),
              text: "Can't reach WatchParty. Check your internet. Trying again…",
            ),
          )
        else
          ListenableBuilder(
            listenable: _model,
            builder: (context, _) => !_model.showsUpdate
                ? const SizedBox()
                : Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: _Line(
                      icon: const Icon(Ic.refresh, size: 18, color: Palette.butter),
                      text: 'Version ${_model.update!.version} is ready',
                      actions: [
                        TextButton(
                          onPressed: () => getUpdate(context, _model),
                          child: const Text('Download'),
                        ),
                        IconButton(
                          tooltip: 'Not now',
                          icon: const Icon(Ic.close, size: 14),
                          onPressed: _model.ignoreUpdate,
                        ),
                      ],
                    ),
                  ),
          ),
      ],
    );
  }

  static OutlineInputBorder _rounded(Color color) => OutlineInputBorder(
    borderRadius: const BorderRadius.all(Radius.circular(26)),
    borderSide: BorderSide(color: color, width: 1.3),
  );

  static String _ago(DateTime time) {
    final gone = DateTime.now().difference(time);
    if (gone.inMinutes < 2) return 'just now';
    if (gone.inHours < 1) return '${gone.inMinutes} minutes ago';
    if (gone.inHours < 24) {
      return gone.inHours == 1 ? 'an hour ago' : '${gone.inHours} hours ago';
    }
    return gone.inDays == 1 ? 'yesterday' : '${gone.inDays} days ago';
  }
}

/// A row of pictures that runs off the edge, with arrows for a mouse.
class _Shelf extends StatefulWidget {
  const _Shelf({
    required this.title,
    required this.side,
    required this.itemWidth,
    required this.children,
    this.detail,
  });

  final String title;
  final String? detail;
  final double side;
  final double itemWidth;
  final List<Widget> children;

  @override
  State<_Shelf> createState() => _ShelfState();
}

class _ShelfState extends State<_Shelf> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _move(int way) => _scroll.animateTo(
    (_scroll.offset + way * (widget.itemWidth + 18) * 2).clamp(
      0,
      _scroll.position.maxScrollExtent,
    ),
    duration: const Duration(milliseconds: 350),
    curve: Motion.curve,
  );

  @override
  Widget build(BuildContext context) {
    final room = MediaQuery.sizeOf(context).width - widget.side * 2;
    final spills = widget.children.length * (widget.itemWidth + 18) - 18 > room;
    final lines = MediaQuery.textScalerOf(context).scale(48);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: widget.side),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text.rich(
                    TextSpan(
                      text: widget.title,
                      children: [
                        if (widget.detail != null && isWide(context))
                          TextSpan(
                            text: '   ${widget.detail}',
                            style: Type.label.copyWith(
                              fontFamily: Type.family,
                              color: Palette.blush,
                              letterSpacing: 0,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                      ],
                    ),
                    style: Type.title,
                  ),
                ),
              ),
              if (spills && isDesktop) ...[
                IconButton(
                  tooltip: 'Scroll back',
                  icon: const Icon(Ic.back),
                  onPressed: () => _move(-1),
                ),
                IconButton(
                  tooltip: 'Scroll on',
                  icon: const Icon(Ic.forward),
                  onPressed: () => _move(1),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: widget.itemWidth * 9 / 16 + 26 + lines,
          child: ListView.separated(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.fromLTRB(widget.side, 10, widget.side, 0),
            itemCount: widget.children.length,
            separatorBuilder: (_, _) => const SizedBox(width: 18),
            itemBuilder: (_, i) => widget.children[i],
          ),
        ),
      ],
    );
  }
}

/// One line of news under the ways to start.
class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.text, this.actions = const []});
  final Widget icon;
  final String text;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
          decoration: const BoxDecoration(
            color: Palette.velvetRaised,
            borderRadius: Shape.control,
          ),
          child: Row(
            children: [
              icon,
              const SizedBox(width: 12),
              Expanded(child: Text(text, style: Type.label)),
              ...actions,
            ],
          ),
        ),
      );
}
