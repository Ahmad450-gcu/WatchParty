import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart'
    show VideoTrackRenderer, VideoViewFit;
import 'package:share_plus/share_plus.dart';

import '../../call/call_controller.dart';
import '../../call/device_switch.dart';
import '../../room/api.dart';
import '../../room/models.dart';
import '../../room/room_controller.dart';
import '../icons.dart';
import '../kit.dart';
import '../platform.dart';
import '../theme.dart';

bool _behind(Member member) =>
    member.playback == PlaybackStatus.stalled ||
    member.playback == PlaybackStatus.failed;

/// Who is here, small enough to stay out of the way. A ring means talking, an
/// amber dot means their film is not playing.
class Faces extends StatelessWidget {
  const Faces({
    required this.room,
    required this.call,
    required this.onTap,
    this.most = 5,
    this.size = 26,
    this.behind = Palette.room,
    super.key,
  });

  final RoomController room;
  final CallController call;
  final VoidCallback onTap;
  final int most;
  final double size;
  final Color behind;

  @override
  Widget build(BuildContext context) {
    final voices = {for (final m in call.members) m.userId: m};
    final people = [
      for (final m in room.room!.members)
        if (!room.blocked.contains(m.userId)) m,
    ];
    final extra = people.length - most;
    return Semantics(
      button: true,
      label:
          '${people.length} ${people.length == 1 ? 'person' : 'people'} here: '
          '${people.map((m) => m.name).join(', ')}',
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        message: people.map((m) => m.name).join(', '),
        child: Pressable(
          onTap: onTap,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, m) in people.take(most).indexed)
                Padding(
                  padding: EdgeInsets.only(left: i == 0 ? 0 : 5),
                  child: Avatar(
                    id: m.userId,
                    name: m.name,
                    picture: room.pictureOf(m.userId),
                    size: size,
                    behind: behind,
                    speaking: voices[m.userId]?.speaking ?? false,
                    trouble: _behind(m),
                    crown: room.room!.hasCrown(m.userId),
                  ),
                ),
              if (extra > 0)
                Padding(
                  padding: const EdgeInsets.only(left: 7),
                  child: Text('+$extra', style: Type.digits),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Everyone whose camera is on. Takes no space when nobody's is.
class Cameras extends StatelessWidget {
  const Cameras({
    required this.room,
    required this.call,
    required this.grid,
    super.key,
  });
  final RoomController room;
  final CallController call;

  /// Two columns in the side panel, or one row under the film.
  final bool grid;

  @override
  Widget build(BuildContext context) {
    final on = [
      for (final m in call.members)
        if (m.video != null) m,
    ];
    if (on.isEmpty) return const SizedBox();
    final tiles = [for (final m in on) _Camera(room: room, voice: m)];
    if (!grid) {
      return SizedBox(
        height: 100,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          itemCount: tiles.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (_, i) =>
              AspectRatio(aspectRatio: 4 / 3, child: tiles[i]),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: GridView.count(
        crossAxisCount: on.length == 1 ? 1 : 2,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: on.length == 1 ? 16 / 9 : 4 / 3,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        children: tiles,
      ),
    );
  }
}

class _Camera extends StatelessWidget {
  const _Camera({required this.room, required this.voice});
  final RoomController room;
  final CallMember voice;

  @override
  Widget build(BuildContext context) {
    final state = room.room!;
    final me = voice.userId == state.me;
    final name = me ? 'You' : state.member(voice.userId)?.name ?? 'Friend';
    return Semantics(
      label: "$name, camera on${voice.speaking ? ', speaking' : ''}",
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: Motion.quick,
        clipBehavior: Clip.antiAlias,
        decoration: const BoxDecoration(
          color: Palette.raised,
          borderRadius: Shape.control,
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: Shape.control,
          border: Border.all(
            width: voice.speaking ? 2 : 1,
            color: voice.speaking
                ? Palette.seat(voice.userId)
                : Palette.hairline,
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            VideoTrackRenderer(voice.video!, fit: VideoViewFit.cover),
            Align(
              alignment: Alignment.bottomLeft,
              child: Container(
                margin: const EdgeInsets.all(6),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: const BoxDecoration(
                  color: Color(0xB3000000),
                  borderRadius: BorderRadius.all(Radius.circular(5)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (voice.muted) ...[
                      const Icon(Ic.micOff, size: 12, color: Colors.white),
                      const SizedBox(width: 4),
                    ],
                    Flexible(
                      child: Text(
                        name,
                        overflow: TextOverflow.ellipsis,
                        style: Type.small.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class CallButtons extends StatelessWidget {
  const CallButtons({required this.call, super.key});
  final CallController call;

  @override
  Widget build(BuildContext context) {
    if (!call.joined) {
      final busy = call.state == CallState.connecting;
      return OutlinedButton.icon(
        style: slim,
        onPressed: busy ? null : call.join,
        icon: busy ? const Spinner(size: 14) : const Icon(Ic.voice),
        label: Text(busy ? 'Joining…' : 'Join voice'),
      );
    }
    Widget toggle(
      DeviceSwitch device,
      IconData yes,
      IconData no,
      String tip,
      VoidCallback tap,
    ) {
      final on = device.on;
      return IconButton(
        tooltip: tip,
        isSelected: on,
        icon: device.busy ? Spinner(size: 16, color: on ? Palette.onButter : Palette.soft) : Icon(on ? yes : no),
        style: on
            ? const ButtonStyle(
                backgroundColor: WidgetStatePropertyAll(Palette.butter),
                foregroundColor: WidgetStatePropertyAll(Palette.onButter),
              )
            : null,
        onPressed: tap,
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: Palette.raised,
        borderRadius: const BorderRadius.all(Radius.circular(10)),
        border: Border.all(color: Palette.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          toggle(
            call.mic,
            Ic.micFill,
            Ic.micOff,
            call.micOn ? 'Mute microphone' : 'Unmute microphone',
            () => call.setMic(!call.micOn),
          ),
          const SizedBox(width: 2),
          toggle(
            call.camera,
            Ic.cameraFill,
            Ic.cameraOff,
            call.camera.on ? 'Turn camera off' : 'Turn camera on',
            () => call.camera.set(!call.camera.on),
          ),
          const SizedBox(width: 2),
          IconButton(
            tooltip: 'Leave voice',
            icon: const Icon(Ic.hangUpFill, color: Palette.bad),
            onPressed: call.leave,
          ),
        ],
      ),
    );
  }
}

class PeoplePanel extends StatelessWidget {
  const PeoplePanel({required this.room, required this.call, super.key});
  final RoomController room;
  final CallController call;

  @override
  Widget build(BuildContext context) {
    final state = room.room!;
    final voices = {for (final m in call.members) m.userId: m};
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            children: [
              for (final member in state.members)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  child: Row(
                    children: [
                      Opacity(
                        opacity: room.blocked.contains(member.userId) ? 0.4 : 1,
                        child: Avatar(
                          id: member.userId,
                          name: member.name,
                          picture: room.pictureOf(member.userId),
                          size: 32,
                          behind: Palette.panel,
                          speaking: voices[member.userId]?.speaking ?? false,
                          trouble: _behind(member),
                          crown: state.hasCrown(member.userId),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              member.userId == state.me
                                  ? '${member.name} (you)'
                                  : member.name,
                              overflow: TextOverflow.ellipsis,
                              style: Type.label,
                            ),
                            Text(
                              _describe(state, member),
                              overflow: TextOverflow.ellipsis,
                              style: Type.small.copyWith(
                                color: _behind(member) ? Palette.warn : null,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (voices[member.userId] case final voice?)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Icon(
                            voice.muted ? Ic.micOff : Ic.micFill,
                            size: 15,
                            color: voice.muted ? Palette.muted : Palette.good,
                            semanticLabel: voice.muted
                                ? 'Muted'
                                : 'Microphone on',
                          ),
                        ),
                      if (state.isHost && member.userId != state.me)
                        IconButton(
                          tooltip: state.hasCrown(member.userId)
                              ? "Take back ${member.name}'s crown"
                              : 'Give ${member.name} a crown',
                          isSelected: state.hasCrown(member.userId),
                          icon: const Icon(Ic.crown),
                          selectedIcon: const Icon(
                            Ic.crownFill,
                            color: Palette.butter,
                          ),
                          onPressed: () => room.setCrown(
                            member.userId,
                            on: !state.hasCrown(member.userId),
                          ),
                        ),
                      if (member.userId != state.me)
                        PersonMenu(
                          room: room,
                          userId: member.userId,
                          name: member.name,
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (state.settings.hostOnly && state.members.length > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
            child: Text(
              state.isHost
                  ? 'Press the crown beside a name to let that person play, pause, '
                        'skip and choose films.'
                  : 'People with a crown control the film. ${state.hostName} hands them out.',
              style: Type.small,
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => showInvite(context, room),
              icon: const Icon(Ic.invite),
              label: const Text('Invite a friend'),
            ),
          ),
        ),
      ],
    );
  }

  String _describe(RoomSnapshot state, Member member) => [
    if (member.userId == state.hostId)
      'Host'
    else if (state.hasCrown(member.userId))
      'Has a crown',
    if (room.blocked.contains(member.userId)) 'Blocked',
    if (state.current != null)
      switch (member.playback) {
        PlaybackStatus.ready => 'Watching',
        PlaybackStatus.loading => 'Getting ready',
        PlaybackStatus.stalled => 'Buffering',
        PlaybackStatus.failed => member.reason ?? "Can't play this",
      }
    else
      'Here',
  ].join(' · ');
}

class PersonMenu extends StatelessWidget {
  const PersonMenu({
    required this.room,
    required this.userId,
    required this.name,
    super.key,
  });

  final RoomController room;
  final String userId;
  final String name;

  @override
  Widget build(BuildContext context) => Builder(
    builder: (button) => IconButton(
      tooltip: 'Options for $name',
      icon: const Icon(Ic.more),
      onPressed: () =>
          showActions(context, _entries(context), at: below(button)),
    ),
  );

  List<MenuAction> _entries(BuildContext context) {
    final state = room.room!;
    final blocked = room.blocked.contains(userId);
    return [
      if (state.isHost && state.member(userId) != null) ...[
        MenuAction(
          Ic.crown,
          'Hand over the room…',
          () => _confirmHost(context),
        ),
        MenuAction(Ic.kick, 'Remove from room', () => _confirmRemove(context)),
      ],
      MenuAction(
        Ic.block,
        blocked ? 'Unblock' : 'Block',
        () => _block(context, !blocked),
      ),
      MenuAction(
        Ic.flag,
        'Report…',
        () => showReport(context, room, userId, name, null),
        danger: true,
      ),
    ];
  }

  Future<void> _block(BuildContext context, bool block) async {
    try {
      await room.setBlocked(userId, blocked: block);
      if (context.mounted) {
        showNotice(
          context,
          block
              ? "$name is blocked. You won't see or hear them."
              : '$name is unblocked.',
        );
      }
    } on ApiException catch (error) {
      if (context.mounted) showNotice(context, explainError(error.code));
    }
  }

  Future<void> _confirmHost(BuildContext context) async {
    final sure = await confirm(
      context,
      title: 'Make $name the host?',
      detail:
          'The room becomes theirs: they hand out crowns, lock the room and '
          'remove people. You keep a crown.',
      yes: 'Make host',
    );
    if (sure) room.makeHost(userId);
  }

  Future<void> _confirmRemove(BuildContext context) async {
    final sure = await confirm(
      context,
      title: 'Remove $name?',
      detail: "They won't be able to rejoin this room.",
      yes: 'Remove',
      danger: true,
    );
    if (sure) room.removeMember(userId);
  }
}

Future<void> showReport(
  BuildContext context,
  RoomController room,
  String userId,
  String name,
  ChatMessage? message,
) async {
  const reasons = {
    'harassment': 'Harassment or bullying',
    'hate': 'Hate',
    'sexual': 'Sexual content',
    'child_safety': 'Danger to a child',
    'violence': 'Threats or violence',
    'spam': 'Spam or scam',
    'other': 'Something else',
  };
  final reason = await showPanel<String>(
    context,
    (context) => Panel(
      title: 'Report $name',
      detail: "What's wrong? $name won't be told who reported them.",
      flush: true,
      width: 380,
      child: Column(
        children: [
          for (final MapEntry(:key, :value) in reasons.entries)
            Pressable(
              onTap: () => Navigator.pop(context, key),
              padding: EdgeInsets.symmetric(
                horizontal: 10,
                vertical: isDesktop ? 9 : 14,
              ),
              child: Row(
                children: [
                  Expanded(child: Text(value, style: Type.label)),
                  const Icon(Ic.chevronRight, size: 14, color: Palette.muted),
                ],
              ),
            ),
        ],
      ),
    ),
  );
  if (reason == null || !context.mounted) return;
  try {
    await room.api.report(
      roomId: room.room!.roomId,
      userId: userId,
      category: reason,
      messageId: message?.id,
    );
    if (context.mounted) {
      showNotice(
        context,
        "Report sent. You can also block $name so you don't see them.",
      );
    }
  } on ApiException catch (error) {
    if (context.mounted) showNotice(context, explainError(error.code));
  }
}

Future<void> showInvite(
  BuildContext context,
  RoomController room,
) => showPanel<void>(
  context,
  (context) => ListenableBuilder(
    listenable: room,
    builder: (context, _) {
      final state = room.room;
      final link = room.inviteLink;
      if (state == null || link == null) return const SizedBox();
      return Panel(
        title: 'Invite friends',
        detail: state.settings.locked
            ? null
            : 'Anyone with the link or code can join this room.',
        width: 400,
        actions: [
          if (state.isHost)
            TextButton(
              onPressed: room.renewInvite,
              child: const Text('Replace link and code'),
            ),
          OutlinedButton(
            onPressed: () => Navigator.maybePop(context),
            child: const Text('Done'),
          ),
        ],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (state.settings.locked)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Row(
                  children: [
                    const Icon(Ic.lock, size: 16, color: Palette.warn),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'The room is locked, so new people cannot join yet.',
                        style: Type.label.copyWith(color: Palette.warn),
                      ),
                    ),
                  ],
                ),
              ),
            Ticket(
              stubWidth: 76,
              stub: const Center(
                child: Mark(size: 34, color: Palette.onButter),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 8, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Room code',
                      style: Type.label.copyWith(color: Palette.onButter),
                    ),
                    const SizedBox(height: 2),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: SelectableText(
                        state.invite.spokenCode,
                        style: Type.display.copyWith(
                          fontSize: 34,
                          letterSpacing: 1.5,
                          color: Palette.onButter,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),
            if (isDesktop)
              CopyButton(text: link, label: 'Copy invite link', filled: true)
            else
              FilledButton.icon(
                style: lightButton,
                onPressed: () => SharePlus.instance.share(
                  ShareParams(text: 'Watch with me: $link'),
                ),
                icon: const Icon(Ic.invite),
                label: const Text('Share invite link'),
              ),
            const SizedBox(height: 6),
          ],
        ),
      );
    },
  ),
);
