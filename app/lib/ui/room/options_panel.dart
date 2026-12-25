import 'package:flutter/material.dart';

import '../../app_model.dart';
import '../../call/call_controller.dart';
import '../../room/room_controller.dart';
import '../kit.dart';
import '../platform.dart';
import '../theme.dart';
import 'chat_background.dart';

/// Room options live in the side panel, so changing one never hides the film.
class OptionsPanel extends StatelessWidget {
  const OptionsPanel({
    required this.model,
    required this.room,
    required this.call,
    required this.duck,
    required this.onDuck,
    super.key,
  });

  final AppModel model;
  final RoomController room;
  final CallController call;
  final bool duck;
  final ValueChanged<bool> onDuck;

  @override
  Widget build(BuildContext context) {
    final state = room.room!;
    final settings = state.settings;
    final host = state.isHost;
    return ListView(
      padding: const EdgeInsets.fromLTRB(6, 14, 6, 16),
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(10, 0, 10, 4),
          child: SectionLabel('For you'),
        ),
        SwitchRow(
          title: 'Lower the film when friends talk',
          value: duck,
          onChanged: onDuck,
        ),
        if (isDesktop)
          SwitchRow(
            title: 'Hold T to talk',
            detail: call.joined
                ? 'Your microphone is on only while you hold the key.'
                : 'Available once you join voice.',
            value: call.pushToTalk,
            onChanged: call.joined ? call.setPushToTalk : null,
          ),
        const Padding(
          padding: EdgeInsets.fromLTRB(10, 10, 10, 8),
          child: Text('Chat background', style: Type.label),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: ChatLookPicker(model: model),
        ),
        const SizedBox(height: 18),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
          child: SectionLabel(host ? 'For everyone' : 'Set by the host'),
        ),
        SwitchRow(
          title: 'Let everyone control the film',
          detail: 'When this is off, only people with a crown can.',
          value: !settings.hostOnly,
          onChanged: host ? (v) => room.updateSettings(hostOnly: !v) : null,
        ),
        SwitchRow(
          title: 'Pause when someone is buffering',
          detail: 'Waits up to 30 seconds, then carries on.',
          value: settings.waitForAll,
          onChanged: host ? (v) => room.updateSettings(waitForAll: v) : null,
        ),
        SwitchRow(
          title: 'Lock the room',
          detail: 'Nobody new can join, even with the link.',
          value: settings.locked,
          onChanged: host ? (v) => room.updateSettings(locked: v) : null,
        ),
        if (isDesktop) ...[
          const SizedBox(height: 18),
          const Padding(
            padding: EdgeInsets.fromLTRB(10, 0, 10, 6),
            child: SectionLabel('Keyboard'),
          ),
          for (final (keys, what) in const [
            ('Space', 'Play or pause'),
            ('←  →', 'Skip 10 seconds'),
            ('1 – 6', 'React to the film'),
            ('F', 'Full screen'),
            ('M', 'Mute microphone'),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Row(
                children: [
                  Expanded(
                    child: Text(what, style: Type.label.copyWith(color: Palette.soft, fontWeight: FontWeight.w400)),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: Palette.raised,
                      borderRadius: const BorderRadius.all(Radius.circular(5)),
                      border: Border.all(color: Palette.hairline),
                    ),
                    child: Text(keys, style: Type.digits.copyWith(fontSize: 11.5)),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}
