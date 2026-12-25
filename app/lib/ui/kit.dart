import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../room/models.dart';
import 'icons.dart';
import 'platform.dart';
import 'theme.dart';

/// The app's sign: a speech bubble that is also a screen.
class Mark extends StatelessWidget {
  const Mark({this.size = 20, this.color, super.key});
  final double size;

  /// Draws it in this one colour, for example printed on a ticket.
  final Color? color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: CustomPaint(
          size: Size.square(size),
          painter: _MarkPainter(color),
        ),
      );
}

/// A speech bubble swirled like a beach ball, around a play button.
class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.color);
  final Color? color;

  static const _swirl = [
    Color(0xFFFF4F6D),
    Color(0xFFFF8A3C),
    Color(0xFFFFC93C),
    Color(0xFF2FD08C),
    Color(0xFF2FB4FF),
    Color(0xFF7A5CFF),
    Color(0xFFFF6FC0),
  ];
  static const _middle = Offset(12, 10.2);

  static Offset _edge(int slice, double out) =>
      _middle +
      Offset.fromDirection(
        2 * pi * slice / _swirl.length - pi / 2 + out / 30 * 1.43,
        out,
      );

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final bubble = Path.combine(
      PathOperation.union,
      Path()
        ..addRRect(RRect.fromLTRBR(1.2, 1.6, 22.8, 18.8, const Radius.circular(6.4))),
      Path()
        ..addPolygon(const [Offset(5.2, 16), Offset(5, 23), Offset(13, 18)], true),
    );
    if (color case final color?) {
      final play = Path()
        ..addPolygon(const [Offset(9.6, 6.3), Offset(9.6, 14.1), Offset(16.4, 10.2)], true);
      canvas.drawPath(
        Path.combine(PathOperation.difference, bubble, play),
        Paint()..color = color,
      );
      return;
    }
    canvas
      ..save()
      ..clipPath(bubble);
    for (var i = 0; i < _swirl.length; i++) {
      canvas.drawPath(
        Path()
          ..addPolygon([
            for (var out = 0.0; out <= 20; out++) _edge(i, out),
            // Reaches a little under the next colour, so no gap shows.
            for (var out = 20.0; out >= 0; out--) _edge(i + 1, out) + Offset.fromDirection(2 * pi * (i + 1) / _swirl.length, 0.08),
          ], true),
        Paint()..color = _swirl[i],
      );
    }
    canvas
      ..restore()
      ..drawCircle(_middle, 5.5, Paint()..color = Colors.white);
    final play = Path()
      ..addPolygon([
        _middle + const Offset(-1.55, -2.35),
        _middle + const Offset(-1.55, 2.35),
        _middle + const Offset(2.55, 0),
      ], true);
    canvas
      ..drawPath(play, Paint()..color = const Color(0xFF3A0A2A))
      ..drawPath(
        play,
        Paint()
          ..color = const Color(0xFF3A0A2A)
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = 1.1,
      );
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.color != color;
}

/// The top edge of every screen. On a computer it is also the window's frame:
/// drag it to move, double-click it to maximize.
class WindowBar extends StatelessWidget {
  const WindowBar({
    this.leading = const [],
    this.trailing = const [],
    this.title,
    this.height = 48,
    super.key,
  });

  final List<Widget> leading;
  final Widget? title;
  final List<Widget> trailing;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        child: Stack(
          children: [
            if (isDesktop) const Positioned.fill(child: DragToMoveArea(child: SizedBox.expand())),
            Row(
              children: [
                const SizedBox(width: 8),
                ...leading,
                // Text lets the pointer through, so the bar can be dragged by it.
                Expanded(
                  child: IgnorePointer(
                    ignoring: isDesktop,
                    child: title ?? const SizedBox(),
                  ),
                ),
                ...trailing,
                if (isDesktop) const _WindowButtons() else const SizedBox(width: 4),
              ],
            ),
          ],
        ),
      );
}

class _WindowButtons extends StatefulWidget {
  const _WindowButtons();

  @override
  State<_WindowButtons> createState() => _WindowButtonsState();
}

class _WindowButtonsState extends State<_WindowButtons> with WindowListener {
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    unawaited(_read());
  }

  Future<void> _read() async {
    try {
      final now = await windowManager.isMaximized();
      if (mounted) setState(() => _maximized = now);
    } on Object {
      // No window to ask, as in tests.
    }
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() => setState(() => _maximized = true);
  @override
  void onWindowUnmaximize() => setState(() => _maximized = false);

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topRight,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(width: 6),
            _WindowButton(Ic.minimize, 'Minimize', windowManager.minimize),
            _WindowButton(
              _maximized ? Ic.restore : Ic.maximize,
              _maximized ? 'Restore' : 'Maximize',
              () => _maximized ? windowManager.unmaximize() : windowManager.maximize(),
            ),
            _WindowButton(Ic.close, 'Close', windowManager.close, danger: true),
          ],
        ),
      );
}

class _WindowButton extends StatefulWidget {
  const _WindowButton(this.icon, this.label, this.onTap, {this.danger = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool danger;

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: widget.label,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            onTap: widget.onTap,
            child: Container(
              width: 44,
              height: 34,
              color: !_hover
                  ? Colors.transparent
                  : widget.danger
                      ? Palette.badFill
                      : Palette.line,
              child: Icon(
                widget.icon,
                size: 14,
                color: _hover ? Colors.white : Palette.soft,
              ),
            ),
          ),
        ),
      );
}

/// A person, always in their own colour.
class Avatar extends StatelessWidget {
  const Avatar({
    required this.id,
    required this.name,
    this.picture,
    this.size = 28,
    this.speaking = false,
    this.trouble = false,
    this.crown = false,
    this.behind = Palette.room,
    super.key,
  });

  final String id;
  final String name;

  /// Address of their picture. Without one, or until it loads, a letter shows.
  final String? picture;
  final double size;
  final bool speaking;

  /// Shown with an amber dot, because their video is not playing.
  final bool trouble;

  /// Worn by whoever controls the film.
  final bool crown;

  /// The surface underneath, so that rings and dots can be cut out of it.
  final Color behind;

  @override
  Widget build(BuildContext context) {
    final color = Palette.seat(id);
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedContainer(
            duration: Motion.quick,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color,
              boxShadow: [
                BoxShadow(color: speaking ? color : behind, spreadRadius: speaking ? 3.5 : 2),
                if (speaking) BoxShadow(color: behind, spreadRadius: 1.8),
              ],
            ),
            child: Text(
              name.isEmpty ? '?' : name.characters.first.toUpperCase(),
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: size * 0.42,
                height: 1,
                fontFamily: 'WatchParty Display',
                fontWeight: FontWeight.w800,
                color: Palette.onButter,
              ),
            ),
          ),
          if (picture case final address?)
            ClipOval(
              child: Image.network(
                address,
                width: size,
                height: size,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                filterQuality: FilterQuality.medium,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => const SizedBox(),
              ),
            ),
          if (crown)
            Positioned(
              top: -size * 0.3,
              left: 0,
              right: 0,
              child: Icon(
                Ic.crownFill,
                size: size * 0.5,
                color: Palette.butter,
                shadows: [
                  for (final d in const [Offset(1, 0), Offset(-1, 0), Offset(0, 1), Offset(0, -1)])
                    Shadow(color: behind, offset: d * 1.5),
                ],
              ),
            ),
          if (trouble)
            Positioned(
              right: -1,
              bottom: -1,
              child: Container(
                width: size * 0.36,
                height: size * 0.36,
                decoration: BoxDecoration(
                  color: Palette.warn,
                  shape: BoxShape.circle,
                  border: Border.all(color: behind, width: 2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A still from whatever is playing. When there is none, a small poster is made
/// from the title, in a colour that title always gets.
class Cover extends StatelessWidget {
  const Cover({
    required this.url,
    required this.title,
    this.width = 72,
    this.radius = Shape.small,
    super.key,
  });

  Cover.of(MediaItem item, {double width = 72, Key? key})
      : this(url: art(item), title: item.title, width: width, key: key);

  static String? art(MediaItem item) =>
      item.thumbnail ??
      (item.provider == MediaProvider.youtube
          ? 'https://i.ytimg.com/vi/${item.ref}/mqdefault.jpg'
          : null);

  final String? url;
  final String title;
  final double width;
  final BorderRadius radius;

  static const _inks = [
    (Color(0xFFF2542D), Color(0xFFFFE3C2)),
    (Color(0xFF1F6F5C), Color(0xFFD8F5B0)),
    (Color(0xFF2B50C8), Color(0xFFFFD9EC)),
    (Color(0xFFF3A6C0), Color(0xFF5A0B2B)),
    (Color(0xFFF0B429), Color(0xFF4A1206)),
    (Color(0xFF6C3BAA), Color(0xFFFFE08A)),
    (Color(0xFF9BD5F2), Color(0xFF10275E)),
    (Color(0xFFC21F4E), Color(0xFFFFD25A)),
  ];

  @override
  Widget build(BuildContext context) {
    final source = url;
    return ClipRRect(
      borderRadius: radius,
      child: SizedBox(
        width: width,
        height: width * 9 / 16,
        child: source == null
            ? _poster()
            : source.startsWith('assets/')
                ? Image.asset(source, fit: BoxFit.cover, excludeFromSemantics: true)
                : Image.network(
                    source,
                    fit: BoxFit.cover,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) => _poster(),
                  ),
      ),
    );
  }

  Widget _poster() {
    final (paper, ink) =
        _inks[(title.codeUnits.fold(7, (a, b) => ((a ^ b) * 16777619) & 0xffffffff) >> 9) %
            _inks.length];
    return ExcludeSemantics(
      child: Container(
        color: paper,
        alignment: Alignment.bottomLeft,
        padding: EdgeInsets.all(width * 0.07),
        child: Text(
          title,
          maxLines: width < 130 ? 2 : 3,
          overflow: TextOverflow.ellipsis,
          textScaler: TextScaler.noScaling,
          style: Type.display.copyWith(
            color: ink,
            fontSize: width * 0.105,
            height: 1,
            letterSpacing: -width * 0.003,
          ),
        ),
      ),
    );
  }
}

/// A cinema ticket: notched where the stub tears off.
class Ticket extends StatelessWidget {
  const Ticket({
    required this.child,
    required this.stub,
    this.stubWidth = 104,
    super.key,
  });

  final Widget child;
  final Widget stub;
  final double stubWidth;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _TicketPainter(stubWidth),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: child),
              SizedBox(width: stubWidth, child: stub),
            ],
          ),
        ),
      );
}

class _TicketPainter extends CustomPainter {
  const _TicketPainter(this.stub);
  final double stub;

  @override
  void paint(Canvas canvas, Size size) {
    const notch = 9.0;
    final tear = size.width - stub;
    var paper = Path()
      ..addRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(14)));
    for (final y in [0.0, size.height]) {
      paper = Path.combine(
        PathOperation.difference,
        paper,
        Path()..addOval(Rect.fromCircle(center: Offset(tear, y), radius: notch)),
      );
    }
    canvas
      ..drawPath(
        paper.shift(const Offset(0, 10)),
        Paint()
          ..color = const Color(0x59000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16),
      )
      ..drawPath(paper, Paint()..color = Palette.butter);
    final dash = Paint()
      ..color = Palette.onButter.withValues(alpha: 0.45)
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    for (var y = notch + 7; y < size.height - notch - 5; y += 8) {
      canvas.drawLine(Offset(tear, y), Offset(tear, y + 3), dash);
    }
  }

  @override
  bool shouldRepaint(_TicketPainter old) => old.stub != stub;
}

/// Says whose picture is on screen, as its licence asks.
class StillCredit extends StatelessWidget {
  const StillCredit(this.film, {super.key});
  final String film;

  @override
  Widget build(BuildContext context) => Text(
        '$film: (CC BY) Blender Foundation, studio.blender.org',
        style: Type.small.copyWith(fontSize: 11, color: const Color(0x99FFFFFF)),
      );
}

class Spinner extends StatelessWidget {
  const Spinner({this.size = 16, this.color = Palette.soft, super.key});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: CircularProgressIndicator(strokeWidth: size / 9 + 0.3, color: color),
      );
}

/// What to show where there is nothing yet: what belongs here, and the next step.
class EmptyNote extends StatelessWidget {
  const EmptyNote({
    required this.title,
    required this.body,
    this.icon,
    this.actions = const [],
    this.shrink = false,
    super.key,
  });

  /// Shrinks to fit instead of scrolling, for areas that may be very small.
  final bool shrink;

  final IconData? icon;
  final String title;
  final String body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Center(
        child: shrink
            ? Padding(
                padding: const EdgeInsets.all(16),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(width: 340, child: _content()),
                ),
              )
            : SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 300),
                  child: _content(),
                ),
              ),
      );

  Widget _content() => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 26, color: Palette.muted),
                  const SizedBox(height: 12),
                ],
                Text(title, textAlign: TextAlign.center, style: Type.title),
                const SizedBox(height: 4),
                Text(
                  body,
                  textAlign: TextAlign.center,
                  style: Type.label.copyWith(
                    color: Palette.muted,
                    fontWeight: FontWeight.w400,
                  ),
                ),
                if (actions.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: actions,
                  ),
                ],
              ],
            );
}

/// Names a group of rows.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {this.trailing, super.key});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                text,
                style: Type.label.copyWith(
                  color: Palette.blush,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          ?trailing,
        ],
      );
}

/// A row that reacts to the pointer and the keyboard.
class Pressable extends StatelessWidget {
  const Pressable({
    required this.child,
    required this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    this.radius = Shape.control,
    super.key,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets padding;
  final BorderRadius radius;

  @override
  Widget build(BuildContext context) => Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          hoverColor: Palette.hairline,
          focusColor: Palette.line,
          highlightColor: Palette.hairline,
          hoverDuration: Motion.quick,
          child: Padding(padding: padding, child: child),
        ),
      );
}

/// One setting, with its effect in plain words.
class SwitchRow extends StatelessWidget {
  const SwitchRow({
    required this.title,
    required this.value,
    required this.onChanged,
    this.detail,
    super.key,
  });

  final String title;
  final String? detail;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final on = onChanged != null;
    return MergeSemantics(
      child: Semantics(
        toggled: value,
        enabled: on,
        child: Pressable(
          onTap: on ? () => onChanged!(!value) : null,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Opacity(
            opacity: on ? 1 : 0.5,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: Type.label),
                      if (detail != null) Text(detail!, style: Type.small),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                AnimatedContainer(
                  duration: Motion.quick,
                  width: 38,
                  height: 22,
                  padding: const EdgeInsets.all(2),
                  alignment: value ? Alignment.centerRight : Alignment.centerLeft,
                  decoration: BoxDecoration(
                    color: value ? Palette.butter : Palette.line,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: value ? Palette.onButter : Palette.soft,
                      shape: BoxShape.circle,
                    ),
                    child: const SizedBox.square(dimension: 18),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One entry in a menu.
class MenuAction {
  const MenuAction(this.icon, this.label, this.onTap, {this.danger = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool danger;
}

Widget _menuRow(MenuAction action, {double iconSize = 16}) => Row(
      children: [
        Icon(
          action.icon,
          size: iconSize,
          color: action.danger ? Palette.bad : Palette.soft,
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            action.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Type.label.copyWith(color: action.danger ? Palette.bad : null),
          ),
        ),
      ],
    );

/// Opens beside the pointer on a computer and as a sheet on a phone.
/// [header] is a row of quick choices above the entries.
Future<void> showActions(
  BuildContext context,
  List<MenuAction> actions, {
  Offset? at,
  Widget Function(BuildContext menu)? header,
}) async {
  if (at == null || isNarrow(context)) {
    final chosen = await showModalBottomSheet<MenuAction>(
      context: context,
      backgroundColor: Palette.panel,
      constraints: const BoxConstraints(maxWidth: 480),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (header != null) ...[header(sheet), const SizedBox(height: 8)],
              for (final action in actions)
                Pressable(
                  onTap: () => Navigator.pop(sheet, action),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                  child: _menuRow(action, iconSize: 20),
                ),
            ],
          ),
        ),
      ),
    );
    chosen?.onTap();
    return;
  }
  final box = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final chosen = await showMenu<MenuAction>(
    context: context,
    position: RelativeRect.fromRect(at & Size.zero, Offset.zero & box.size),
    constraints: const BoxConstraints(minWidth: 190, maxWidth: 280),
    popUpAnimationStyle: const AnimationStyle(duration: Motion.quick),
    items: [
      if (header != null) ...[
        _MenuHeader(header),
        if (actions.isNotEmpty) const PopupMenuDivider(height: 9),
      ],
      for (final action in actions)
        PopupMenuItem(
          value: action,
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          child: _menuRow(action),
        ),
    ],
  );
  chosen?.onTap();
}

class _MenuHeader extends PopupMenuEntry<MenuAction> {
  const _MenuHeader(this.builder);
  final Widget Function(BuildContext menu) builder;

  @override
  double get height => 40;
  @override
  bool represents(MenuAction? value) => false;
  @override
  State<_MenuHeader> createState() => _MenuHeaderState();
}

class _MenuHeaderState extends State<_MenuHeader> {
  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// Where a menu opened from this widget's button should appear.
Offset below(BuildContext context) {
  final box = context.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset(0, box.size.height + 4));
}

/// The one kind of dialog. On a phone it rises from the bottom, in reach.
Future<T?> showPanel<T>(BuildContext context, WidgetBuilder builder) =>
    showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: const Color(0x99000000),
      transitionDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : Motion.settle,
      pageBuilder: (context, _, _) => builder(context),
      transitionBuilder: (context, animation, _, child) {
        final t = CurvedAnimation(parent: animation, curve: Motion.curve);
        return FadeTransition(
          opacity: t,
          child: isNarrow(context)
              ? SlideTransition(
                  position: Tween(begin: const Offset(0, 0.08), end: Offset.zero)
                      .animate(t),
                  child: child,
                )
              : ScaleTransition(
                  scale: Tween(begin: 0.98, end: 1.0).animate(t),
                  child: child,
                ),
        );
      },
    );

class Panel extends StatelessWidget {
  const Panel({
    required this.title,
    this.detail,
    this.child,
    this.actions = const [],
    this.width = 420,
    this.flush = false,
    super.key,
  });

  final String title;
  final String? detail;
  final Widget? child;
  final List<Widget> actions;
  final double width;

  /// Lets rows reach nearly to the edge, so their highlight lines up with text.
  final bool flush;

  @override
  Widget build(BuildContext context) {
    final narrow = isNarrow(context);
    final inset = flush ? 14.0 : 24.0;
    return SafeArea(
      child: Padding(
        padding: MediaQuery.viewInsetsOf(context) +
            (narrow ? EdgeInsets.zero : const EdgeInsets.all(24)),
        child: Align(
          alignment: narrow ? Alignment.bottomCenter : const Alignment(0, -0.15),
          child: Container(
            constraints: BoxConstraints(maxWidth: narrow ? double.infinity : width),
            width: double.infinity,
            decoration: BoxDecoration(
              color: Palette.panel,
              borderRadius: narrow
                  ? const BorderRadius.vertical(top: Radius.circular(16))
                  : Shape.large,
              border: Border.all(color: Palette.line),
              boxShadow: Shape.lifted,
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Semantics(
                scopesRoute: true,
                namesRoute: true,
                label: title,
                explicitChildNodes: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 18, 14, 0),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: Text(
                                title,
                                style: Type.title,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Close',
                            icon: const Icon(Ic.close, size: 16),
                            onPressed: () => Navigator.maybePop(context),
                          ),
                        ],
                      ),
                    ),
                    if (detail != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 4, 40, 0),
                        child: Text(
                          detail!,
                          style: Type.label.copyWith(
                            color: Palette.soft,
                            fontWeight: FontWeight.w400,
                            height: 1.5,
                          ),
                        ),
                      ),
                    if (child != null)
                      Flexible(
                        child: SingleChildScrollView(
                          padding: EdgeInsets.fromLTRB(
                            inset,
                            16,
                            inset,
                            actions.isEmpty ? inset : 4,
                          ),
                          child: child,
                        ),
                      ),
                    if (actions.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          runSpacing: 8,
                          children: actions,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Asks before something that is hard to undo.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String detail,
  required String yes,
  String no = 'Cancel',
  bool danger = false,
}) async =>
    await showPanel<bool>(
      context,
      (context) => Panel(
        title: title,
        detail: detail,
        width: 400,
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(no),
          ),
          FilledButton(
            style: danger ? dangerButton : null,
            onPressed: () => Navigator.pop(context, true),
            child: Text(yes),
          ),
        ],
      ),
    ) ??
    false;

/// For buttons that sit inside a bar.
final slim = ButtonStyle(
  minimumSize: WidgetStatePropertyAll(Size(0, isDesktop ? 34 : 44)),
  padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14)),
);

/// The main action where butter is already taken by a ticket.
final lightButton = ButtonStyle(
  backgroundColor: WidgetStateProperty.resolveWith(
    (s) => s.contains(WidgetState.disabled)
        ? const Color(0x33FFFFFF)
        : s.contains(WidgetState.hovered)
            ? Palette.butterLight
            : Colors.white,
  ),
  foregroundColor: WidgetStateProperty.resolveWith(
    (s) => s.contains(WidgetState.disabled)
        ? const Color(0xB3FFFFFF)
        : Palette.onButter,
  ),
);

final dangerButton = ButtonStyle(
  backgroundColor: WidgetStateProperty.resolveWith(
    (s) => s.contains(WidgetState.hovered)
        ? const Color(0xFFD6524A)
        : Palette.badFill,
  ),
  foregroundColor: const WidgetStatePropertyAll(Colors.white),
);

/// Copies [text] and says so on the button itself, where the eye already is.
class CopyButton extends StatefulWidget {
  const CopyButton({
    required this.text,
    required this.label,
    this.filled = false,
    super.key,
  });
  final String text;
  final String label;
  final bool filled;

  @override
  State<CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<CopyButton> {
  Timer? _done;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (!mounted) return;
    _done?.cancel();
    setState(() {
      _done = Timer(const Duration(seconds: 2), () => setState(() => _done = null));
    });
  }

  @override
  void dispose() {
    _done?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final done = _done != null;
    final icon = Icon(done ? Ic.check : Ic.copy);
    final label = Semantics(
      liveRegion: done,
      child: Text(done ? 'Copied' : widget.label),
    );
    return widget.filled
        ? FilledButton.icon(
            style: lightButton,
            onPressed: _copy,
            icon: icon,
            label: label,
          )
        : OutlinedButton.icon(onPressed: _copy, icon: icon, label: label);
  }
}
