import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../app_model.dart';
import '../room/api.dart';
import 'kit.dart';
import 'legal_text.dart';
import 'platform.dart';
import 'theme.dart';

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({required this.model, super.key});
  final AppModel model;

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  final _name = TextEditingController();
  late final _readTerms = TapGestureRecognizer()..onTap = () => showLegal(context);
  bool _agreed = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _readTerms.dispose();
    super.dispose();
  }

  bool get _canContinue => _agreed && !_busy && _name.text.trim().isNotEmpty;

  Future<void> _continue() async {
    if (!_canContinue) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.model.createProfile(_name.text.trim());
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = explainError(error.code));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = isWide(context);
    final height = MediaQuery.sizeOf(context).height;
    return Scaffold(
      backgroundColor: const Color(0xFF020B0C),
      body: Stack(
        children: [
          // Friends in the dark around one light. On a phone they stand above
          // the form, on a wide window beside it.
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            bottom: wide ? 0 : null,
            height: wide ? null : height * 0.46,
            child: Image.asset(
              'assets/art/friends.webp',
              fit: BoxFit.cover,
              alignment: Alignment(wide ? -0.9 : 0.28, 0),
              excludeFromSemantics: true,
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: wide
                    ? const LinearGradient(
                        colors: [Color(0xF2020B0C), Color(0xB3020B0C), Color(0x00020B0C)],
                        stops: [0, 0.34, 0.62],
                      )
                    : const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x66020B0C), Color(0x00020B0C), Color(0xFF020B0C)],
                        stops: [0, 0.16, 0.44],
                      ),
              ),
            ),
          ),
          SafeArea(
            child: Align(
              alignment: wide ? Alignment.centerLeft : Alignment.bottomCenter,
              child: Padding(
                // The form scrolls below the name of the app, never under it.
                padding: const EdgeInsets.only(top: 60),
                child: SingleChildScrollView(
                  reverse: !wide,
                  padding: EdgeInsets.fromLTRB(wide ? 64 : 22, 12, 22, wide ? 40 : 24),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: wide ? 470 : 480),
                    child: _form(context),
                  ),
                ),
              ),
            ),
          ),
          if (wide)
            const Positioned(
              right: 20,
              bottom: 14,
              child: StillCredit('Sprite Fright'),
            ),
          const SafeArea(child: AppBarMark()),
        ],
      ),
    );
  }

  Widget _form(BuildContext context) {
    final invited = widget.model.pendingInvite != null;
    final typed = _name.text.trim();
    final big = isWide(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          invited ? 'Your friends saved you a seat' : 'Nobody watches alone tonight',
          style: Type.display.copyWith(fontSize: big ? 54 : 36),
        ),
        const SizedBox(height: 14),
        Text(
          // Netflix does not play in other apps on phones.
          '${isDesktop ? 'Netflix, YouTube' : 'YouTube, websites'} or your own films, in step with your friends, '
          'with everyone talking over the good parts.',
          style: Type.body.copyWith(
            fontSize: big ? 17 : 15.5,
            color: const Color(0xFFD5DEDC),
          ),
        ),
        SizedBox(height: big ? 32 : 24),
        Ticket(
          stubWidth: 92,
          stub: Center(
            child: AnimatedSwitcher(
              duration: Motion.settle,
              child: typed.isEmpty
                  ? const Mark(key: ValueKey(''), size: 38, color: Palette.onButter)
                  : Text(
                      typed.characters.first.toUpperCase(),
                      key: ValueKey(typed.characters.first),
                      textScaler: TextScaler.noScaling,
                      style: Type.display.copyWith(color: Palette.onButter),
                    ),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 18, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Admit one',
                  style: Type.label.copyWith(
                    color: Palette.onButter,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                TextField(
                  controller: _name,
                  autofocus: isDesktop,
                  maxLength: 32,
                  textInputAction: TextInputAction.done,
                  textCapitalization: TextCapitalization.words,
                  cursorColor: Palette.onButter,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _continue(),
                  style: Type.title.copyWith(fontSize: 27, color: Palette.onButter),
                  decoration: InputDecoration(
                    hintText: 'Your name',
                    hintStyle: Type.title.copyWith(
                      fontSize: 27,
                      color: Palette.onButter.withValues(alpha: 0.5),
                    ),
                    counterText: '',
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 6),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1, right: 12),
              child: Semantics(
                label: "I'm 13 or older and I agree to the terms, privacy policy "
                    'and community rules',
                child: SizedBox.square(
                  dimension: isDesktop ? 20 : 24,
                  child: Checkbox(
                    value: _agreed,
                    onChanged: (v) => setState(() => _agreed = v ?? false),
                  ),
                ),
              ),
            ),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _agreed = !_agreed),
                child: Text.rich(
                  TextSpan(
                    text: "I'm 13 or older and I agree to the ",
                    children: [
                      TextSpan(
                        text: 'terms, privacy policy and community rules',
                        recognizer: _readTerms,
                        mouseCursor: SystemMouseCursors.click,
                        style: const TextStyle(
                          color: Palette.text,
                          decoration: TextDecoration.underline,
                          decorationColor: Color(0x99FFFFFF),
                          decorationThickness: 0.5,
                        ),
                      ),
                      const TextSpan(text: '.'),
                    ],
                  ),
                  style: Type.label.copyWith(
                    color: const Color(0xFFC3CFCD),
                    fontWeight: FontWeight.w400,
                    height: 1.5,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),
        Align(
          alignment: big ? Alignment.centerLeft : Alignment.center,
          child: SizedBox(
            width: big ? 190 : double.infinity,
            height: 50,
            child: FilledButton(
              onPressed: _canContinue ? _continue : null,
              style: lightButton.copyWith(
                textStyle: WidgetStatePropertyAll(
                  Type.heading.copyWith(fontFamily: Type.family, fontSize: 16),
                ),
              ),
              child: _busy
                  ? const Spinner(color: Palette.onButter)
                  : Text(invited ? 'Join them' : 'Continue'),
            ),
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Semantics(
              liveRegion: true,
              child: Text(_error!, style: Type.label.copyWith(color: Palette.bad)),
            ),
          ),
      ],
    );
  }
}

/// The window's top edge where there is nowhere to go back to.
class AppBarMark extends StatelessWidget {
  const AppBarMark({
    this.wordmark = true,
    this.trailing = const [],
    this.height = 48,
    super.key,
  });
  final List<Widget> trailing;
  final double height;

  /// Off where the window is too narrow for the name.
  final bool wordmark;

  @override
  Widget build(BuildContext context) => WindowBar(
        height: height,
        trailing: trailing,
        leading: const [
          SizedBox(width: 14),
          IgnorePointer(child: Mark(size: 22)),
          SizedBox(width: 9),
        ],
        title: wordmark ? const Text('WatchParty', style: Type.title) : null,
      );
}
