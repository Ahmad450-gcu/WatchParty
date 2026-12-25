import 'package:flutter/material.dart';

import '../app_model.dart';
import '../players/web_players.dart';
import '../room/api.dart';
import 'icons.dart';
import 'kit.dart';
import 'legal_text.dart';
import 'licences_screen.dart';
import 'picture_editor.dart';
import 'room/chat_background.dart';
import 'platform.dart';
import 'theme.dart';

Future<void> getUpdate(BuildContext context, AppModel model) async {
  final address = model.update?.address;
  if (address == null || await openInBrowser(address) || !context.mounted) return;
  showNotice(context, "Couldn't open your browser. Go to $address");
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({required this.model, super.key});
  final AppModel model;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final _name = TextEditingController(text: widget.model.profile!.name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _attempt(Future<void> Function() action, String done) async {
    try {
      await action();
      if (mounted) showNotice(context, done);
    } on ApiException catch (error) {
      if (mounted) showNotice(context, explainError(error.code));
    }
  }

  Future<void> _delete() async {
    final sure = await confirm(
      context,
      title: 'Delete your account?',
      detail: 'This erases your profile and every message you sent. '
          "It can't be undone.",
      yes: 'Delete account',
      no: 'Keep it',
      danger: true,
    );
    if (!sure || !mounted) return;
    final navigator = Navigator.of(context);
    try {
      await widget.model.deleteAccount();
      navigator.popUntil((route) => route.isFirst);
    } on ApiException catch (error) {
      if (mounted) showNotice(context, explainError(error.code));
    }
  }

  Future<void> _signOutOfServices() async {
    final sure = await confirm(
      context,
      title: 'Sign out everywhere?',
      detail: 'You will need to sign in to each site again to watch on this '
          'device.',
      yes: 'Sign out of all',
    );
    if (!sure || !mounted) return;
    await _attempt(
      () async {
        await WebProfile.signOutEverywhere();
        await widget.model.forgetSites();
      },
      'Signed out of every site.',
    );
  }

  Future<void> _choosePicture() async {
    final path = await pickImage();
    if (path == null || !mounted) return;
    try {
      final picture = await framePicture(context, path);
      if (picture == null || !mounted) return;
      await _attempt(() => widget.model.setPicture(picture), 'Picture saved.');
    } on Object {
      if (mounted) showNotice(context, "Couldn't open that picture. Try a JPG or PNG.");
    }
  }

  void _saveName() {
    final name = _name.text.trim();
    if (name.isEmpty || name == widget.model.profile!.name) return;
    _attempt(() => widget.model.rename(name), 'Name saved.');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Palette.velvet,
        body: SafeArea(
          child: Column(
            children: [
              WindowBar(
                leading: [
                  IconButton(
                    tooltip: 'Back',
                    icon: const Icon(Ic.back),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 6),
                ],
                title: const Text('Settings', style: Type.title),
              ),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: ListenableBuilder(
                      listenable: Listenable.merge([_name, widget.model]),
                      builder: (context, _) => _sections(context),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );

  Widget _sections(BuildContext context) {
    final me = widget.model.profile;
    if (me == null) return const SizedBox();
    final typed = _name.text.trim();
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 40),
      children: [
        _Group('Profile', [
          _Setting(
            title: 'Your picture',
            detail: 'Friends see it beside your name and messages.',
            stacked: true,
            control: Row(
              children: [
                Avatar(
                  id: me.id,
                  name: typed.isEmpty ? me.name : typed,
                  picture: widget.model.pictureUrl,
                  size: 72,
                  behind: Palette.velvetDeep,
                ),
                const SizedBox(width: 18),
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        onPressed: _choosePicture,
                        child: Text(me.picture == null ? 'Add a picture' : 'Change'),
                      ),
                      if (me.picture != null)
                        OutlinedButton(
                          onPressed: () => _attempt(
                            widget.model.removePicture,
                            'Picture removed.',
                          ),
                          child: const Text('Remove'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          _Setting(
            title: 'Your name',
            detail: 'Friends see this in every room.',
            stacked: true,
            control: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _name,
                    maxLength: 32,
                    onSubmitted: (_) => _saveName(),
                    decoration: const InputDecoration(counterText: ''),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: typed.isEmpty || typed == me.name ? null : _saveName,
                  child: const Text('Save'),
                ),
              ],
            ),
          ),
        ]),
        _Group('Chat', [
          _Setting(
            title: 'Background',
            detail: 'Only you see this one.',
            stacked: true,
            control: ChatLookPicker(model: widget.model),
          ),
        ]),
        _Group('Streaming services and websites', [
          _Setting(
            title: 'Signed-in sites',
            detail: 'Clears the sign-ins for every site from this device.',
            control: OutlinedButton(
              onPressed: _signOutOfServices,
              child: const Text('Sign out of all'),
            ),
          ),
        ]),
        _Group('About', [
          _Setting(
            title: 'Version $appVersion',
            detail: widget.model.update == null
                ? 'You have the newest version.'
                : 'Version ${widget.model.update!.version} is ready to download.',
            control: widget.model.update == null
                ? const SizedBox()
                : FilledButton(
                    onPressed: () => getUpdate(context, widget.model),
                    child: const Text('Download'),
                  ),
          ),
          _Setting(
            title: 'Terms, privacy and rules',
            detail: 'What we store, and what we ask of everyone.',
            control: OutlinedButton(
              onPressed: () => showLegal(context),
              child: const Text('Read'),
            ),
          ),
          _Setting(
            title: 'Open-source licences',
            detail: 'The free software this app is built with.',
            control: OutlinedButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const LicencesScreen()),
              ),
              child: const Text('View'),
            ),
          ),
        ]),
        _Group('Account', [
          _Setting(
            title: 'Delete account',
            detail: 'Erases your profile and your messages for good.',
            control: OutlinedButton(
              style: const ButtonStyle(
                foregroundColor: WidgetStatePropertyAll(Palette.bad),
              ),
              onPressed: _delete,
              child: const Text('Delete…'),
            ),
          ),
        ]),
      ],
    );
  }
}

class _Group extends StatelessWidget {
  const _Group(this.title, this.children);
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionLabel(title),
            const SizedBox(height: 8),
            DecoratedBox(
              decoration: BoxDecoration(
                color: Palette.velvetDeep,
                borderRadius: Shape.large,
              ),
              child: Column(
                children: [
                  for (final (i, child) in children.indexed) ...[
                    if (i > 0) const Divider(indent: 16, endIndent: 16),
                    child,
                  ],
                ],
              ),
            ),
          ],
        ),
      );
}

class _Setting extends StatelessWidget {
  const _Setting({
    required this.title,
    required this.detail,
    required this.control,
    this.stacked = false,
  });
  final String title;
  final String detail;
  final Widget control;
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Type.heading.copyWith(fontWeight: FontWeight.w500)),
        const SizedBox(height: 1),
        Text(detail, style: Type.small),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [words, const SizedBox(height: 12), control],
            )
          : Row(
              children: [
                Expanded(child: words),
                const SizedBox(width: 16),
                control,
              ],
            ),
    );
  }
}
