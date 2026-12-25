import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../players/party_player.dart';
import '../../room/models.dart';
import '../../room/room_controller.dart';
import '../../sync/timeline.dart';
import '../icons.dart';
import '../kit.dart';
import '../picks.dart';
import '../platform.dart';
import '../theme.dart';
import 'people.dart';

/// The picture. Messages about it sit above it, never on top of it, because
/// some sources do not allow their player to be covered.
class Stage extends StatelessWidget {
  const Stage({
    required this.room,
    required this.onAdd,
    required this.onChooseFile,
    this.onOpenSite,
    this.onFullScreen,
    this.onPicture,
    super.key,
  });

  final RoomController room;
  final VoidCallback onAdd;
  final VoidCallback onChooseFile;

  /// Null while websites are switched off.
  final VoidCallback? onOpenSite;
  final VoidCallback? onFullScreen;

  /// What a press on the film does. Plays or pauses unless told otherwise.
  final VoidCallback? onPicture;

  @override
  Widget build(BuildContext context) =>
      ColoredBox(color: Palette.well, child: _content(context));

  Widget _content(BuildContext context) {
    final state = room.room!;
    final item = state.current;
    final choose = [
      if (state.canControl)
        FilledButton(onPressed: onAdd, child: const Text('Choose something')),
    ];
    if (item == null) {
      return _Lobby(room: room, onAdd: onAdd);
    }
    if (room.missingFile) {
      return EmptyNote(
        shrink: true,
        icon: Ic.folder,
        title: item.title,
        body: 'Everyone plays their own copy of this file. Choose yours to join in.',
        actions: [
          FilledButton(onPressed: onChooseFile, child: const Text('Choose your copy')),
        ],
      );
    }
    if (room.asksToOpenSite && onOpenSite != null) {
      final who = item.addedBy == null ? null : state.member(item.addedBy!)?.name;
      return EmptyNote(
        shrink: true,
        icon: Ic.globe,
        title: 'Open ${item.site}?',
        body: '${who ?? 'A friend'} chose a video on this website. It opens here as '
            'if you visited it yourself, so only continue if you know it.',
        actions: [
          FilledButton(onPressed: onOpenSite, child: const Text('Open website')),
          if (state.canControl)
            OutlinedButton(onPressed: onAdd, child: const Text('Choose something else')),
        ],
      );
    }
    final player = room.player;
    if (player == null) {
      return EmptyNote(
        shrink: true,
        icon: Ic.warning,
        title: "This can't be played right now",
        body: 'Pick something else, or try again later.',
        actions: choose,
      );
    }

    final problem = player.problem.value;
    if (problem != null) {
      return EmptyNote(
        shrink: true,
        icon: Ic.warning,
        title: problem.message,
        body: item.title,
        actions: [
          if (problem != PlayerProblem.needsComputer)
            FilledButton(onPressed: room.reloadPlayer, child: const Text('Try again')),
        ],
      );
    }

    final open = player.siteControls.value == true;
    final asks = player.needsAttention.value;
    final note = asks ??
        (open
            ? item.provider == MediaProvider.youtube
                ? isWide(context)
                    ? 'Use the gear on the video for quality or subtitles. '
                        'Done brings back automatic quality.'
                    : 'Gear: quality and subtitles'
                : "${item.service?.label ?? item.site}'s own controls are on. "
                    'Choose subtitles or audio, then press Done.'
            : null);
    return ColoredBox(
      color: Colors.black,
      child: Column(
        children: [
          if (note != null)
            _Note(
              key: ValueKey(note),
              // YouTube keeps a chosen quality only while its own controls are
              // on, so they can stay without this taking room from the film.
              brief: asks == null && item.provider == MediaProvider.youtube,
              child: Semantics(
              liveRegion: true,
              child: Container(
                width: double.infinity,
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
                decoration: const BoxDecoration(
                  color: Palette.raised,
                  border: Border(bottom: BorderSide(color: Palette.hairline)),
                ),
                child: Row(
                  children: [
                    Icon(
                      asks != null ? Ic.user : Ic.captions,
                      size: 17,
                      color: Palette.butter,
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Text(note, style: Type.label)),
                    if (asks != null && player.openTitle != null)
                      FilledButton(
                        style: slim,
                        onPressed: player.openTitle,
                        child: const Text('Open title'),
                      ),
                    if (open)
                      FilledButton(
                        style: slim,
                        onPressed: room.toggleSiteControls,
                        child: const Text('Done'),
                      ),
                  ],
                ),
              ),
              ),
            ),
          Expanded(child: _picture(context, player, state)),
        ],
      ),
    );
  }

  Widget _picture(BuildContext context, PartyPlayer player, RoomSnapshot state) {
    // The key keeps one native player alive while the layout around it changes.
    final view = KeyedSubtree(
      key: GlobalObjectKey(player),
      child: player.buildView(context),
    );
    final ours = !player.interactive;
    return PictureClicks(
      onClick: !ours
          ? null
          : state.canControl
              ? onPicture ?? room.togglePlay
              : isDesktop
                  ? room.explainNoControl
                  : null,
      onDoubleClick: ours && isDesktop ? onFullScreen : null,
      child: view,
    );
  }

  static String? waitingNote(RoomSnapshot state) {
    final timeline = state.timeline;
    if (timeline.state != TimelineState.waiting) return null;
    final names = [
      for (final id in timeline.waitingFor)
        id == state.me ? 'you' : state.member(id)?.name ?? 'a friend',
    ];
    if (names.isEmpty) return null;
    if (timeline.cause == 'load' && names.length > 2) return 'Getting everyone ready…';
    return 'Waiting for ${switch (names.length) {
      1 => names[0],
      2 => '${names[0]} and ${names[1]}',
      _ => '${names[0]} and ${names.length - 1} others',
    }}…';
  }
}

/// Before the film: the lights are half down, and there is something to pick.
class _Lobby extends StatelessWidget {
  const _Lobby({required this.room, required this.onAdd});
  final RoomController room;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final state = room.room!;
    final alone = state.members.length < 2;
    final can = state.canControl;
    return Stack(
      fit: StackFit.expand,
      children: [
        // The picture keeps to the upper part, clear of the words below it.
        Align(
          alignment: Alignment.topCenter,
          child: FractionallySizedBox(
            heightFactor: 0.66,
            widthFactor: 1,
            child: Image.asset(
              'assets/art/friends.webp',
              fit: BoxFit.cover,
              alignment: const Alignment(0.5, -0.4),
              excludeFromSemantics: true,
            ),
          ),
        ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x330A0406), Color(0x590A0406), Palette.well],
              stops: [0, 0.22, 0.62],
            ),
          ),
        ),
        LayoutBuilder(
          builder: (context, box) {
            final roomy = box.maxHeight > 440 && box.maxWidth > 560;
            final words = Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    can ? 'What are we watching?' : 'The host is choosing',
                    style: Type.display.copyWith(fontSize: roomy ? 44 : 30),
                  ),
                ),
                SizedBox(height: roomy ? 8 : 4),
                Text(
                  !can
                      ? 'The film starts here for everyone at the same moment.'
                      : alone
                          ? 'Pick a film now, or get your friends in first.'
                          : 'Pick something and it starts for everyone.',
                  style: Type.body.copyWith(
                    fontSize: roomy ? 16 : 15,
                    color: roomy ? Palette.soft : Palette.text,
                  ),
                ),
                SizedBox(height: roomy ? 20 : 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    if (can)
                      FilledButton(
                        onPressed: onAdd,
                        child: const Text('Choose something'),
                      ),
                    if (alone)
                      OutlinedButton.icon(
                        onPressed: () => showInvite(context, room),
                        icon: const Icon(Ic.invite),
                        label: Text(roomy ? 'Invite friends' : 'Invite'),
                      ),
                  ],
                ),
              ],
            );
            if (!roomy) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.bottomLeft,
                  child: SizedBox(width: max(280, box.maxWidth - 40), child: words),
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(36, 24, 36, 0),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.bottomLeft,
                      child: SizedBox(width: 520, child: words),
                    ),
                  ),
                ),
                if (can) ...[
                  const SizedBox(height: 26),
                  SizedBox(
                    height: 174 * 9 / 16 + 26 + MediaQuery.textScalerOf(context).scale(48),
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(36, 10, 36, 0),
                      itemCount: picks.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 14),
                      itemBuilder: (_, i) => Still(
                        url: picks[i].still,
                        title: picks[i].title,
                        detail: '${picks[i].about} · ${picks[i].minutes} min',
                        width: 174,
                        onTap: () => room.watchNow(picks[i].item),
                      ),
                    ),
                  ),
                ],
                const Padding(
                  padding: EdgeInsets.fromLTRB(36, 8, 36, 16),
                  child: StillCredit('Pictures'),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// One click plays or pauses, two go full screen. The framework's own double
/// tap misses clicks that Windows would count as a pair, so this counts them.
class PictureClicks extends StatefulWidget {
  const PictureClicks({
    required this.onClick,
    required this.onDoubleClick,
    required this.child,
    super.key,
  });

  final VoidCallback? onClick;
  final VoidCallback? onDoubleClick;
  final Widget child;

  @override
  State<PictureClicks> createState() => _PictureClicksState();
}

class _PictureClicksState extends State<PictureClicks> {
  static const _pair = Duration(milliseconds: 500);
  static const _wait = Duration(milliseconds: 220);

  Timer? _single;
  Timer? _window;
  bool _acted = false;

  void _click() {
    if (widget.onDoubleClick == null) return widget.onClick?.call();
    if (_window?.isActive ?? false) {
      _window!.cancel();
      _single?.cancel();
      // A slow second click: take back what the first one did.
      if (_acted) widget.onClick?.call();
      _acted = false;
      return widget.onDoubleClick!();
    }
    _acted = false;
    _window = Timer(_pair, () {});
    _single = Timer(_wait, () {
      _acted = true;
      widget.onClick?.call();
    });
  }

  @override
  void dispose() {
    _single?.cancel();
    _window?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onClick == null && widget.onDoubleClick == null
            ? null
            : _click,
        child: widget.child,
      );
}

/// A line above the film. A brief one leaves by itself.
class _Note extends StatefulWidget {
  const _Note({required this.brief, required this.child, super.key});
  final bool brief;
  final Widget child;

  @override
  State<_Note> createState() => _NoteState();
}

class _NoteState extends State<_Note> {
  Timer? _timer;
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    if (widget.brief) {
      _timer = Timer(const Duration(seconds: 12), () => setState(() => _gone = true));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _gone ? const SizedBox() : widget.child;
}
