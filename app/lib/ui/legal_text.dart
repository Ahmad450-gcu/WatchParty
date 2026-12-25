import 'package:flutter/material.dart';

import 'kit.dart';
import 'theme.dart';

/// Plain-language working text. It needs a lawyer's review, and a contact
/// address, before the app is released to the public.
const _sections = [
  (
    'Community rules',
    'Be kind. No harassment, hate, threats, sexual content involving minors, or '
        'sharing private images of anyone. You can report or block anyone from '
        'their name or message. We may remove accounts that break these rules.',
  ),
  (
    'What you watch',
    'Only play things you have the right to watch. Streaming services and other '
        'websites open as if you visited them yourself: they may need your own '
        'account, and their own terms and privacy rules apply. This app is independent and is '
        'not affiliated with any of them.',
  ),
  (
    'YouTube',
    'YouTube videos play through YouTube API Services. By watching them you agree '
        'to the YouTube Terms of Service (youtube.com/t/terms). Google\'s privacy '
        'policy is at policies.google.com/privacy.',
  ),
  (
    'Your privacy',
    'We store your name and profile picture, the rooms you have joined, their chat and queue, '
        'what each room last played, people '
        'you block and reports you make. Rooms are erased 30 days after they were '
        'last used. Voice and camera are relayed live and never recorded. Files '
        'you play stay on your device. Sign-ins to websites stay inside the app\'s '
        'browser on your device and are never sent to us. Calls and chat are '
        'encrypted on their way to our servers, but are not end-to-end encrypted.',
  ),
  (
    'Leaving',
    'You can delete your account in Settings at any time. That erases your '
        'profile and your messages. Reports are kept for safety.',
  ),
];

Future<void> showLegal(BuildContext context) => showPanel<void>(
      context,
      (context) => Panel(
        title: 'Terms, privacy and rules',
        width: 560,
        child: SelectionArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (title, body) in _sections)
                Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: Type.heading),
                      const SizedBox(height: 4),
                      Text(
                        body,
                        style: Type.body.copyWith(color: Palette.soft, height: 1.55),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
