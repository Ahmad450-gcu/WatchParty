import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'platform.dart';

/// A cinema. The lobby is velvet and full of pictures; the room where the film
/// plays is dark, so the film is the brightest thing in it.
///
/// Butter, the colour of popcorn and of a lit screen, marks what to press and
/// how far along the film is. Green, orange and red always report real status.
abstract final class Palette {
  /// The lobby: opening, home and settings.
  static const velvet = Color(0xFF3A0A19);
  static const velvetDeep = Color(0xFF24050F);
  static const velvetRaised = Color(0xFF561429);
  static const velvetHover = Color(0xFF6A1D35);
  static const blush = Color(0xFFF0B9B9);

  /// The room.
  static const well = Color(0xFF0A0406);
  static const room = Color(0xFF16090D);
  static const panel = Color(0xFF1F0E13);
  static const raised = Color(0xFF301820);
  static const hover = Color(0xFF40222C);

  static const hairline = Color(0x14FFE3DC);
  static const line = Color(0x26FFE3DC);

  static const text = Color(0xFFFFF5EA);
  static const soft = Color(0xFFD9BFBC);
  static const muted = Color(0xFFAB8E8D);

  static const butter = Color(0xFFFFD25A);
  static const butterLight = Color(0xFFFFE08A);
  static const onButter = Color(0xFF33070F);

  static const good = Color(0xFF63D69A);
  static const warn = Color(0xFFFF9D5C);
  static const bad = Color(0xFFFF8178);
  static const badFill = Color(0xFFD63B36);

  /// Each person keeps one colour everywhere.
  static const _seats = [
    Color(0xFFFF8162),
    Color(0xFF62C6FF),
    Color(0xFF7FDF8E),
    Color(0xFFC8A2FF),
    Color(0xFFFF93C9),
    Color(0xFF4FDDCB),
    Color(0xFFFFB054),
    Color(0xFFABB9FF),
  ];

  static Color seat(String userId) {
    var hash = 0;
    for (final unit in userId.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return _seats[hash % _seats.length];
  }
}

/// A wide, heavy cut for headlines and film titles; one plain face for the rest.
abstract final class Type {
  static const family = 'WatchParty Sans';
  static const _wide = 'WatchParty Display';
  static const _figures = [FontFeature.tabularFigures()];

  static const display = TextStyle(
    fontFamily: _wide,
    fontSize: 46,
    height: 1.04,
    fontWeight: FontWeight.w800,
    letterSpacing: -1.6,
    color: Palette.text,
  );
  static const title = TextStyle(
    fontFamily: _wide,
    fontSize: 20,
    height: 1.2,
    fontWeight: FontWeight.w800,
    letterSpacing: -0.4,
    color: Palette.text,
  );
  static const heading = TextStyle(
    fontSize: 15,
    height: 1.35,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.1,
    color: Palette.text,
  );
  static const body = TextStyle(
    fontSize: 15,
    height: 1.45,
    color: Palette.text,
  );
  static const label = TextStyle(
    fontSize: 14,
    height: 1.4,
    fontWeight: FontWeight.w500,
    color: Palette.text,
  );
  static const small = TextStyle(
    fontSize: 12.5,
    height: 1.4,
    color: Palette.muted,
  );
  static const digits = TextStyle(
    fontSize: 12.5,
    height: 1.4,
    fontWeight: FontWeight.w600,
    color: Palette.soft,
    fontFeatures: _figures,
  );
}

abstract final class Shape {
  static const small = BorderRadius.all(Radius.circular(8));
  static const control = BorderRadius.all(Radius.circular(12));
  static const large = BorderRadius.all(Radius.circular(20));

  static const lifted = [
    BoxShadow(color: Color(0x66000000), blurRadius: 32, offset: Offset(0, 12)),
    BoxShadow(color: Color(0x40000000), blurRadius: 6, offset: Offset(0, 2)),
  ];
}

/// Quick enough never to be waited for.
abstract final class Motion {
  static const quick = Duration(milliseconds: 110);
  static const settle = Duration(milliseconds: 220);
  static const curve = Curves.easeOutCubic;
}

/// Compact for a mouse, taller for a thumb.
final double controlHeight = isDesktop ? 42 : 48;

ThemeData buildTheme() {
  const scheme = ColorScheme.dark(
    surface: Palette.room,
    surfaceContainer: Palette.panel,
    surfaceContainerHigh: Palette.raised,
    onSurface: Palette.text,
    onSurfaceVariant: Palette.soft,
    primary: Palette.butter,
    onPrimary: Palette.onButter,
    secondary: Palette.butter,
    onSecondary: Palette.onButter,
    error: Palette.bad,
    onError: Palette.onButter,
    outline: Palette.line,
    outlineVariant: Palette.hairline,
  );
  final base = ThemeData(
    colorScheme: scheme,
    fontFamily: Type.family,
    fontFamilyFallback: const ['Segoe UI', 'Roboto', 'Segoe UI Emoji'],
    splashFactory: isDesktop ? NoSplash.splashFactory : InkSparkle.splashFactory,
    visualDensity: VisualDensity.standard,
    materialTapTargetSize:
        isDesktop ? MaterialTapTargetSize.shrinkWrap : MaterialTapTargetSize.padded,
  );
  const shape = StadiumBorder();

  Color over(Set<WidgetState> s, Color rest, Color hover, Color press) =>
      s.contains(WidgetState.pressed)
          ? press
          : s.contains(WidgetState.hovered) || s.contains(WidgetState.focused)
              ? hover
              : rest;

  // A clear ring for people who move with the keyboard.
  final ring = WidgetStateProperty.resolveWith(
    (s) => s.contains(WidgetState.focused)
        ? const BorderSide(color: Palette.butter, width: 1.5)
        : null,
  );

  ButtonStyle button({
    required WidgetStateProperty<Color?> background,
    required WidgetStateProperty<Color?> foreground,
    WidgetStateProperty<BorderSide?>? side,
    double padding = 18,
  }) =>
      ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size(0, controlHeight)),
        padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: padding)),
        shape: const WidgetStatePropertyAll(shape),
        side: side ?? ring,
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: background,
        foregroundColor: foreground,
        iconColor: foreground,
        iconSize: const WidgetStatePropertyAll(18),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        textStyle: WidgetStatePropertyAll(
          Type.label.copyWith(
            fontFamily: Type.family,
            fontSize: isDesktop ? 14 : 15.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        animationDuration: Motion.quick,
      );

  final onSolid = WidgetStateProperty.resolveWith(
    (s) => s.contains(WidgetState.disabled) ? Palette.muted : Palette.onButter,
  );
  final onQuiet = WidgetStateProperty.resolveWith(
    (s) => s.contains(WidgetState.disabled)
        ? Palette.muted.withValues(alpha: 0.6)
        : Palette.text,
  );

  return base.copyWith(
    scaffoldBackgroundColor: Palette.room,
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        for (final platform in TargetPlatform.values) platform: const _SoftPage(),
      },
    ),
    textTheme: base.textTheme.copyWith(
      headlineLarge: Type.display.copyWith(fontFamily: Type.family),
      titleLarge: Type.title.copyWith(fontFamily: Type.family),
      titleMedium: Type.heading.copyWith(fontFamily: Type.family),
      bodyLarge: Type.body.copyWith(fontFamily: Type.family),
      bodyMedium: Type.body.copyWith(fontFamily: Type.family),
      bodySmall: Type.small.copyWith(fontFamily: Type.family),
      labelLarge: Type.label.copyWith(fontFamily: Type.family),
    ),
    iconTheme: const IconThemeData(size: 18, color: Palette.soft),
    dividerTheme: const DividerThemeData(
      color: Palette.hairline,
      space: 1,
      thickness: 1,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: button(
        background: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled)
              ? Palette.raised
              : over(s, Palette.butter, Palette.butterLight, const Color(0xFFE9B93A)),
        ),
        foreground: onSolid,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: button(
        background: WidgetStateProperty.resolveWith(
          (s) => over(s, Palette.raised, Palette.hover, Palette.raised),
        ),
        foreground: onQuiet,
        side: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.focused)
              ? const BorderSide(color: Palette.butter, width: 1.5)
              : const BorderSide(color: Palette.hairline),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: button(
        background: WidgetStateProperty.resolveWith(
          (s) => over(s, Colors.transparent, Palette.hairline, Palette.line),
        ),
        foreground: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.hovered) || s.contains(WidgetState.focused)
              ? Palette.text
              : Palette.soft,
        ),
        padding: 10,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size.square(isDesktop ? 36 : 44)),
        fixedSize: WidgetStatePropertyAll(Size.square(isDesktop ? 36 : 44)),
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        shape: const WidgetStatePropertyAll(shape),
        side: ring,
        iconSize: WidgetStatePropertyAll(isDesktop ? 20 : 22),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? over(s, Palette.hover, Palette.hover, Palette.raised)
              : over(s, Colors.transparent, Palette.hairline, Palette.line),
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled)
              ? Palette.muted.withValues(alpha: 0.45)
              : s.contains(WidgetState.selected) ||
                      s.contains(WidgetState.hovered) ||
                      s.contains(WidgetState.focused)
                  ? Palette.text
                  : Palette.soft,
        ),
        animationDuration: Motion.quick,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      isDense: true,
      fillColor: Palette.raised,
      hoverColor: Colors.transparent,
      hintStyle: Type.body.copyWith(color: Palette.muted),
      errorStyle: Type.small.copyWith(color: Palette.bad),
      errorMaxLines: 3,
      prefixIconColor: Palette.muted,
      suffixIconColor: Palette.muted,
      border: _field(Palette.line),
      enabledBorder: _field(Palette.line),
      disabledBorder: _field(Palette.hairline),
      focusedBorder: _field(Palette.butter, 1.5),
      errorBorder: _field(Palette.bad),
      focusedErrorBorder: _field(Palette.bad, 1.5),
      contentPadding: EdgeInsets.symmetric(
        horizontal: 16,
        vertical: isDesktop ? 12 : 15,
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: Palette.butter,
      selectionColor: Palette.butter.withValues(alpha: 0.35),
      selectionHandleColor: Palette.butter,
    ),
    checkboxTheme: CheckboxThemeData(
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(5)),
      ),
      side: const BorderSide(color: Palette.muted, width: 1.3),
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? Palette.butter : Colors.transparent,
      ),
      checkColor: const WidgetStatePropertyAll(Palette.onButter),
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: Palette.raised,
      surfaceTintColor: Colors.transparent,
      elevation: 12,
      shadowColor: Colors.black,
      menuPadding: const EdgeInsets.all(5),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(10)),
        side: BorderSide(color: Palette.line),
      ),
      textStyle: Type.label.copyWith(fontFamily: Type.family),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 450),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      textStyle: Type.small.copyWith(
        fontFamily: Type.family,
        color: Palette.text,
        fontWeight: FontWeight.w500,
      ),
      decoration: BoxDecoration(
        color: Palette.hover,
        borderRadius: Shape.small,
        border: Border.all(color: Palette.line),
      ),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: Palette.soft,
      strokeWidth: 2,
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 4,
      padding: EdgeInsets.zero,
      activeTrackColor: Palette.butter,
      inactiveTrackColor: Palette.line,
      disabledActiveTrackColor: Palette.butter,
      disabledInactiveTrackColor: Palette.line,
      thumbColor: Colors.white,
      disabledThumbColor: Colors.transparent,
      overlayColor: Colors.transparent,
      overlayShape: SliderComponentShape.noOverlay,
      thumbShape: const RoundSliderThumbShape(
        enabledThumbRadius: 6,
        disabledThumbRadius: 0,
        elevation: 0,
        pressedElevation: 0,
      ),
      trackShape: const RoundedRectSliderTrackShape(),
    ),
    scrollbarTheme: const ScrollbarThemeData(
      thickness: WidgetStatePropertyAll(6),
      radius: Radius.circular(3),
      thumbColor: WidgetStatePropertyAll(Color(0x2EFFFFFF)),
      crossAxisMargin: 2,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      elevation: 12,
      backgroundColor: Palette.hover,
      contentTextStyle: Type.label.copyWith(fontFamily: Type.family),
      shape: const RoundedRectangleBorder(
        borderRadius: Shape.control,
        side: BorderSide(color: Palette.line),
      ),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Palette.room,
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: SystemUiOverlayStyle.light,
    ),
  );
}

OutlineInputBorder _field(Color color, [double width = 1]) => OutlineInputBorder(
      borderRadius: Shape.control,
      borderSide: BorderSide(color: color, width: width),
    );

/// Pages fade and rise a few pixels, the same on every platform.
class _SoftPage extends PageTransitionsBuilder {
  const _SoftPage();

  @override
  Duration get transitionDuration => Motion.settle;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    // Nothing may move: a film's window takes its place from the first layout.
    return FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Motion.curve),
      child: child,
    );
  }
}

String formatTime(double ms) {
  final total = (ms / 1000).floor().clamp(0, 359999);
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = '${total % 60}'.padLeft(2, '0');
  return h > 0 ? '$h:${'$m'.padLeft(2, '0')}:$s' : '$m:$s';
}

/// Words for every failure a person can meet, saying what to do next.
String explainError(String code) => switch (code) {
      'offline' => "Can't reach the server. Check your connection and try again.",
      'not_found' => "That invitation doesn't work. Ask your friend for a new one.",
      'removed' => 'The host removed you from this room.',
      'locked' => 'The host has locked this room. Ask them to let you in.',
      'full' => 'This room is full. It holds 8 people.',
      'rate_limited' => 'Too many tries. Wait a minute, then try again.',
      'signed_out' => 'Your session has ended. Restart the app to continue.',
      'suspended' => 'This account has been suspended.',
      'disabled' => 'This is switched off right now. Try again later.',
      _ => 'Something went wrong. Try again.',
    };

/// A short message in the bottom corner, away from the film.
void showNotice(BuildContext context, String text) {
  final width = MediaQuery.sizeOf(context).width;
  final side = width < 600 ? 12.0 : 16.0;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        margin: EdgeInsets.fromLTRB(
          width < 600 ? side : width - 308 - side,
          0,
          side,
          side,
        ),
      ),
    );
}

/// Phones held upright, and windows made as small.
bool isNarrow(BuildContext context) => MediaQuery.sizeOf(context).width < 600;
