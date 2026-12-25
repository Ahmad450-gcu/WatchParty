import 'package:flutter/material.dart';

import '../../room/models.dart';
import '../../room/room_controller.dart';
import '../../sync/sync_engine.dart';
import '../icons.dart';
import '../kit.dart';
import '../platform.dart';
import '../theme.dart';
import 'stage.dart';

/// Narrower than this, the controls take the whole row, and the status goes
/// under the film's name in the top bar.
bool controlsHoldStatus(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= 600;

/// The film's controls. Always below the picture, because some sources do not
/// allow anything on top of theirs.
class ControlBar extends StatelessWidget {
  const ControlBar({
    required this.room,
    required this.volume,
    required this.onVolume,
    required this.fullScreen,
    required this.onFullScreen,
    required this.onAdd,
    this.trailing,
    super.key,
  });

  final RoomController room;
  final double volume;
  final ValueChanged<double> onVolume;
  final bool fullScreen;
  final VoidCallback onFullScreen;
  final VoidCallback onAdd;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => _bar(context, box.maxWidth),
      );

  Widget _bar(BuildContext context, double width) {
    final state = room.room!;
    if (state.current == null) return const SizedBox();
    final can = state.canControl;
    final wide = isWide(context);
    // A phone on its side: one row, so the film keeps the height. With the chat
    // open beside it there is no room for that.
    final sideways = !wide &&
        controlsHoldStatus(context) &&
        MediaQuery.sizeOf(context).height < 480;
    final flat = sideways && width >= 600;
    final hasStatus = controlsHoldStatus(context) && (flat || !sideways);
    // YouTube's own controls come with its own bar, and one is enough.
    final bar = !(state.current!.provider == MediaProvider.youtube &&
        room.player?.siteControls.value == true);

    // Tips open over the seek bar, never over the film, which would hide them.
    return TooltipTheme(
      data: TooltipTheme.of(context).copyWith(
        preferBelow: false,
        verticalOffset: 20,
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(wide ? 16 : 8, 8, wide ? 12 : 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!flat && bar) ...[
              Padding(
                padding: EdgeInsets.symmetric(horizontal: wide ? 0 : 8),
                child: SeekBar(room: room, enabled: can),
              ),
              const SizedBox(height: 6),
            ],
            Row(
              children: [
                _PlayButton(room: room, enabled: can),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Back 10 seconds',
                  icon: const _Ten(Ic.rewind),
                  onPressed: can ? () => room.seekBy(-10000) : null,
                ),
                IconButton(
                  tooltip: 'Forward 10 seconds',
                  icon: const _Ten(Ic.skipAhead),
                  onPressed: can ? () => room.seekBy(10000) : null,
                ),
                // On a phone this is among the playback options.
                if (wide && state.queue.isNotEmpty)
                  IconButton(
                    tooltip: 'Play next: ${state.queue.first.title}',
                    icon: const Icon(Ic.next),
                    onPressed: can ? room.skip : null,
                  ),
                SizedBox(width: wide ? 10 : 2),
                Expanded(
                  child: flat && bar
                      ? Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: SeekBar(room: room, enabled: can),
                        )
                      : hasStatus
                          ? PartyStatus(room: room)
                          : const SizedBox(),
                ),
                if (wide) ...[
                  IconButton(
                    tooltip: volume == 0 ? 'Unmute film' : 'Mute film',
                    icon: Icon(
                      volume == 0
                          ? Ic.muted
                          : volume < 0.5
                              ? Ic.volumeLow
                              : Ic.volume,
                    ),
                    onPressed: () => onVolume(volume == 0 ? 1 : 0),
                  ),
                  const SizedBox(width: 4),
                  SizedBox(
                    width: 84,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        activeTrackColor: Palette.soft,
                      ),
                      child: Slider(
                        value: volume,
                        onChanged: onVolume,
                        semanticFormatterCallback: (v) =>
                            'Film volume ${(v * 100).round()} percent',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                PlaybackOptions(room: room, compact: !wide),
                if (room.player?.siteControls.value case final open?
                    when wide || open)
                  IconButton(
                    tooltip: open ? 'Done' : siteControlsLabel(room),
                    isSelected: open,
                    icon: const Icon(Ic.captions),
                    onPressed: room.toggleSiteControls,
                  ),
                if (can)
                  IconButton(
                    tooltip: 'Add something to watch',
                    icon: const Icon(Ic.plus),
                    onPressed: onAdd,
                  )
                else
                  IconButton(
                    tooltip: 'Why are the controls off?',
                    icon: const Icon(Ic.crown),
                    onPressed: room.explainNoControl,
                  ),
                ?trailing,
                IconButton(
                  tooltip: fullScreen ? 'Exit full screen' : 'Full screen',
                  icon: Icon(fullScreen ? Ic.shrink : Ic.expand),
                  onPressed: onFullScreen,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// What the source's own controls are good for.
String siteControlsLabel(RoomController room) =>
    switch (room.room?.current?.provider) {
      MediaProvider.youtube => 'Quality and subtitles',
      MediaProvider.web => 'Quality and more on the site',
      _ => 'Subtitles and audio',
    };

const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];

String speedLabel(double rate) =>
    '${rate.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}×';

/// The film's speed, which is the same for everyone. On a phone it also holds
/// what has no room of its own in the row.
class PlaybackOptions extends StatelessWidget {
  const PlaybackOptions({required this.room, required this.compact, super.key});
  final RoomController room;
  final bool compact;

  void _open(BuildContext context) {
    final state = room.room!;
    showActions(
      context,
      at: below(context),
      header: (menu) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
            child: Text(
              state.canControl ? 'Speed for everyone' : 'Speed, set by ${state.hostName}',
              style: Type.small,
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final speed in speeds)
                _Speed(
                  speed: speed,
                  chosen: (speed - room.rate).abs() < 0.01,
                  onTap: state.canControl
                      ? () {
                          Navigator.pop(menu);
                          room.setRate(speed);
                        }
                      : null,
                ),
            ],
          ),
          const SizedBox(height: 4),
        ],
      ),
      [
        if (compact) ...[
          if (room.player?.siteControls.value == false)
            MenuAction(Ic.captions, siteControlsLabel(room), room.toggleSiteControls),
          if (state.queue.isNotEmpty && state.canControl)
            MenuAction(Ic.next, 'Play next: ${state.queue.first.title}', room.skip),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Builder(
        builder: (context) => IconButton(
          tooltip: compact ? 'Speed and more' : 'Speed',
          icon: room.rate == 1
              ? Icon(compact ? Ic.more : Ic.gauge)
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    speedLabel(room.rate),
                    textScaler: TextScaler.noScaling,
                    style: Type.digits.copyWith(
                      color: Palette.butter,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
          onPressed: () => _open(context),
        ),
      );
}

class _Speed extends StatelessWidget {
  const _Speed({required this.speed, required this.chosen, required this.onTap});
  final double speed;
  final bool chosen;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: chosen,
        label: 'Speed ${speedLabel(speed)}',
        excludeSemantics: true,
        child: Pressable(
          onTap: onTap,
          radius: Shape.small,
          padding: EdgeInsets.zero,
          child: Container(
            alignment: Alignment.center,
            width: isDesktop ? 38 : 44,
            height: isDesktop ? 30 : 44,
            decoration: BoxDecoration(
              color: chosen ? Palette.butter : null,
              borderRadius: Shape.small,
            ),
            child: Text(
              speedLabel(speed).replaceFirst('×', ''),
              textScaler: TextScaler.noScaling,
              style: Type.digits.copyWith(
                color: chosen
                    ? Palette.onButter
                    : onTap == null
                        ? Palette.muted
                        : Palette.text,
              ),
            ),
          ),
        ),
      );
}

/// An arrow with the number of seconds inside it.
class _Ten extends StatelessWidget {
  const _Ten(this.icon);
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final size = theme.size! + 5;
    return Stack(
      alignment: Alignment.center,
      children: [
        Icon(icon, size: size),
        Text(
          '10',
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: size * 0.32,
            height: 1,
            fontWeight: FontWeight.w600,
            color: theme.color,
          ),
        ),
      ],
    );
  }
}

/// The one solid control. A ring turns around it while the film is loading, so
/// a press is always seen to have worked.
class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.room, required this.enabled});
  final RoomController room;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final playing = room.playing;
    final size = isDesktop ? 34.0 : 44.0;
    return SizedBox.square(
      dimension: size + 8,
      child: Stack(
        alignment: Alignment.center,
        children: [
          ValueListenableBuilder(
            valueListenable: room.health,
            builder: (context, health, _) =>
                room.player?.needsAttention.value == null &&
                        (health == SyncHealth.preparing ||
                            health == SyncHealth.stalled)
                    ? SizedBox.square(
                        dimension: size + 7,
                        child: const CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Palette.butter,
                        ),
                      )
                    : const SizedBox(),
          ),
          IconButton(
            tooltip: playing ? 'Pause for everyone' : 'Play for everyone',
            style: ButtonStyle(
              fixedSize: WidgetStatePropertyAll(Size.square(size)),
              minimumSize: WidgetStatePropertyAll(Size.square(size)),
              shape: const WidgetStatePropertyAll(CircleBorder()),
              backgroundColor: WidgetStateProperty.resolveWith(
                (s) => s.contains(WidgetState.disabled)
                    ? Palette.raised
                    : s.contains(WidgetState.hovered)
                        ? Colors.white
                        : Palette.butter,
              ),
              foregroundColor: WidgetStateProperty.resolveWith(
                (s) => s.contains(WidgetState.disabled)
                    ? Palette.muted
                    : Palette.onButter,
              ),
            ),
            icon: AnimatedSwitcher(
              duration: Motion.quick,
              child: Icon(
                playing ? Ic.pause : Ic.play,
                key: ValueKey(playing),
                size: size * 0.5,
              ),
            ),
            onPressed: enabled ? room.togglePlay : null,
          ),
        ],
      ),
    );
  }
}

class SeekBar extends StatefulWidget {
  const SeekBar({required this.room, required this.enabled, super.key});
  final RoomController room;
  final bool enabled;

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  /// Set while dragging, so the film's own progress does not fight the thumb.
  double? _dragging;
  bool _hover = false;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: widget.room.positionMs,
        builder: (context, position, _) {
          final item = widget.room.room?.current;
          final known = widget.room.player?.durationMs.value ?? 0;
          final duration = known > 0 ? known : item?.durationMs ?? 0;
          final value = (_dragging ?? position).clamp(0.0, duration).toDouble();
          final active = _hover || _dragging != null;
          return MouseRegion(
            onEnter: (_) => setState(() => _hover = true),
            onExit: (_) => setState(() => _hover = false),
            child: Row(
              children: [
                Text(
                  formatTime(value),
                  style: Type.digits.copyWith(
                    color: _dragging != null ? Palette.text : null,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SizedBox(
                    height: isDesktop ? 18 : 32,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: active ? 5 : 3,
                        thumbShape: RoundSliderThumbShape(
                          enabledThumbRadius: active || !isDesktop ? 6 : 0,
                          disabledThumbRadius: 0,
                          elevation: 0,
                          pressedElevation: 0,
                        ),
                      ),
                      child: Slider(
                        max: duration > 0 ? duration : 1,
                        value: duration > 0 ? value : 0,
                        semanticFormatterCallback: (v) =>
                            '${formatTime(v)} of ${formatTime(duration)}',
                        onChanged: widget.enabled && duration > 0
                            ? (v) => setState(() => _dragging = v)
                            : null,
                        onChangeEnd: (v) {
                          widget.room.seek(v);
                          setState(() => _dragging = null);
                        },
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  duration > 0 ? formatTime(duration) : '–:––',
                  style: Type.digits.copyWith(color: Palette.muted),
                ),
              ],
            ),
          );
        },
      );
}

/// Says plainly whether this person is with the group, who the room is waiting
/// for, and who did what last.
class PartyStatus extends StatelessWidget {
  const PartyStatus({required this.room, this.line = false, super.key});
  final RoomController room;

  /// One quiet line under the film's name, instead of a button in a row.
  final bool line;

  String? _lastAction() {
    final state = room.room!;
    final by = state.timeline.by;
    if (by == null) return null;
    final name = by == state.me ? 'You' : state.member(by)?.name;
    if (name == null) return null;
    return switch (state.timeline.cause) {
      'play' => '$name pressed play',
      'pause' => '$name paused',
      'seek' => '$name moved to ${formatTime(state.timeline.positionMs)}',
      'rate' => '$name set the speed to ${speedLabel(state.timeline.rate)}',
      'load' => '$name chose this',
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: room.health,
        builder: (context, health, _) {
          final waiting = Stage.waitingNote(room.room!);
          final (color, label) = waiting != null
              ? (Palette.warn, waiting)
              : room.player?.needsAttention.value != null
              ? (Palette.warn, 'Waiting for you')
              : switch (health) {
                  SyncHealth.synced => (Palette.good, 'In sync'),
                  SyncHealth.correcting => (Palette.warn, 'Catching up…'),
                  SyncHealth.stalled => (Palette.warn, 'Buffering…'),
                  SyncHealth.preparing => (Palette.soft, 'Loading…'),
                  SyncHealth.idle => (Palette.soft, ''),
                };
          if (label.isEmpty) {
            return line
                ? Text(
                    room.room!.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Type.small.copyWith(height: 1.3),
                  )
                : const SizedBox();
          }
          final action = waiting == null &&
                  room.player?.needsAttention.value == null
              ? _lastAction()
              : null;
          final small = !line && !isWide(context);
          return Align(
            alignment: Alignment.centerLeft,
            child: Tooltip(
              message: 'Sync again',
              child: Pressable(
                onTap: room.resync,
                radius: Shape.small,
                padding: line
                    ? EdgeInsets.zero
                    : EdgeInsets.symmetric(horizontal: 8, vertical: small ? 3 : 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedContainer(
                      duration: Motion.settle,
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Semantics(
                        liveRegion: waiting != null,
                        child: Text.rich(
                          TextSpan(
                            text: label,
                            children: [
                              if (action != null)
                                TextSpan(
                                  text: small ? '\n$action' : '   $action',
                                  style: Type.small,
                                ),
                            ],
                          ),
                          maxLines: small ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: Type.label.copyWith(fontSize: 12.5, height: 1.3),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
}
