import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../app_model.dart';
import '../icons.dart';
import '../kit.dart';
import '../picture_editor.dart';
import '../theme.dart';

/// What sits behind the chat. Each person chooses their own.
enum ChatLook {
  plain('Plain'),
  curtain('Curtain'),
  popcorn('Popcorn'),
  midnight('Midnight'),
  dusk('Dusk'),
  frontRow('Front row'),
  spring('Spring', picture: 'assets/art/spring.webp'),
  own('Yours');

  const ChatLook(this.label, {this.picture});
  final String label;
  final String? picture;

  /// Whether words need a surface of their own to stay readable.
  bool get busy => picture != null || this == own;

  static ChatLook named(String? name) => values.asNameMap()[name] ?? plain;
}

/// The person's chosen background, filling whatever it is placed in.
class ChatBackground extends StatelessWidget {
  const ChatBackground({required this.look, this.own, super.key});
  final ChatLook look;

  /// The file behind [ChatLook.own].
  final String? own;

  @override
  Widget build(BuildContext context) {
    final image = switch (look) {
      ChatLook.own when own != null => FileImage(File(own!)) as ImageProvider,
      _ when look.picture != null => AssetImage(look.picture!),
      _ => null,
    };
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: image == null
            ? CustomPaint(painter: _Painted(look), size: Size.infinite)
            : Stack(
                fit: StackFit.expand,
                children: [
                  Image(
                    image: image,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => const SizedBox(),
                  ),
                  const ColoredBox(color: Color(0x4716090D)),
                ],
              ),
      ),
    );
  }
}

class _Painted extends CustomPainter {
  const _Painted(this.look);
  final ChatLook look;

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    canvas
      ..save()
      ..clipRect(all);
    // The same marks everywhere, larger in the panel than on a small sample.
    final unit = size.width < 150 ? 0.42 : 1.0;
    final random = Random(7);
    void wash(List<Color> colors) => canvas.drawRect(
          all,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: colors,
            ).createShader(all),
        );

    switch (look) {
      case ChatLook.curtain:
        final fold = 46 * unit;
        for (var x = 0.0; x < size.width; x += fold) {
          final strip = Rect.fromLTWH(x, 0, fold + 1, size.height);
          canvas.drawRect(
            strip,
            Paint()
              ..shader = const LinearGradient(
                colors: [Color(0xFF2A0913), Color(0xFF4A1021), Color(0xFF33091A), Color(0xFF240711)],
                stops: [0, 0.35, 0.7, 1],
              ).createShader(strip),
          );
        }
      case ChatLook.popcorn:
        wash(const [Color(0xFF3B1420), Color(0xFF220B12)]);
        const icons = [Ic.popcorn, Ic.film, Ic.crown, Ic.smiley];
        final step = 62 * unit;
        var n = 0;
        for (var y = -step / 4; y < size.height; y += step) {
          for (var x = (n.isEven ? 0.0 : -step / 2); x < size.width; x += step) {
            final icon = icons[random.nextInt(icons.length)];
            final glyph = TextPainter(
              text: TextSpan(
                text: String.fromCharCode(icon.codePoint),
                style: TextStyle(
                  fontFamily: icon.fontFamily,
                  fontSize: 25 * unit,
                  color: const Color(0x26FFD25A),
                ),
              ),
              textDirection: TextDirection.ltr,
            )..layout();
            canvas
              ..save()
              ..translate(x + step / 2, y + step / 2)
              ..rotate((random.nextDouble() - 0.5) * 0.9);
            glyph.paint(canvas, Offset(-glyph.width / 2, -glyph.height / 2));
            canvas.restore();
            glyph.dispose();
          }
          n++;
        }
      case ChatLook.midnight:
        wash(const [Color(0xFF0B1230), Color(0xFF1B1F47), Color(0xFF38234E)]);
        for (var i = 0; i < 90; i++) {
          canvas.drawCircle(
            Offset(random.nextDouble() * size.width, random.nextDouble() * size.height * 0.92),
            (0.5 + random.nextDouble() * 1.1) * max(unit, 0.6),
            Paint()..color = Colors.white.withValues(alpha: 0.12 + random.nextDouble() * 0.4),
          );
        }
      case ChatLook.dusk:
        wash(const [Color(0xFF2B1538), Color(0xFF52203A), Color(0xFF6E3130)]);
        const hills = [Color(0xFF451B33), Color(0xFF311428), Color(0xFF1E0B18)];
        for (final (i, color) in hills.indexed) {
          final base = size.height * (0.66 + i * 0.11);
          final path = Path()..moveTo(0, size.height);
          for (var x = 0.0; x <= size.width + 4; x += 4) {
            final t = x / size.width * pi;
            path.lineTo(
              x,
              base - size.height * 0.05 * (sin(t * (1.6 + i * 0.7) + i * 2.1) + 0.4 * sin(t * 5 + i)),
            );
          }
          path
            ..lineTo(size.width, size.height)
            ..close();
          canvas.drawPath(path, Paint()..color = color);
        }
      case ChatLook.frontRow:
        wash(const [Color(0xFF18383A), Color(0xFF0E1F24), Color(0xFF0A1216)]);
        final seat = 58 * unit;
        for (var row = 0; row < 4; row++) {
          final y = size.height - seat * (2.3 - row * 0.62);
          final shade = Color.lerp(const Color(0xFF16302F), const Color(0xFF060B0D), row / 3)!;
          for (var x = -seat * (row.isEven ? 0.5 : 1); x < size.width; x += seat) {
            canvas.drawRRect(
              RRect.fromRectAndCorners(
                Rect.fromLTWH(x + 2 * unit, y, seat - 4 * unit, seat * 3),
                topLeft: Radius.circular(seat * 0.34),
                topRight: Radius.circular(seat * 0.34),
              ),
              Paint()..color = shade,
            );
          }
        }
      case _:
        canvas.drawRect(all, Paint()..color = Palette.panel);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Painted old) => old.look != look;
}

/// Samples to choose from, and a place for the person's own picture.
class ChatLookPicker extends StatelessWidget {
  const ChatLookPicker({required this.model, super.key});
  final AppModel model;

  Future<void> _own(BuildContext context) async {
    final path = await pickImage();
    if (path == null) return;
    try {
      await model.useChatPicture(await backgroundFrom(path));
    } on Object {
      if (context.mounted) {
        showNotice(context, "Couldn't open that picture. Try a JPG or PNG.");
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: model,
        builder: (context, _) => LayoutBuilder(
          builder: (context, box) {
            final columns = (box.maxWidth / 72).floor().clamp(4, 8);
            final width = (box.maxWidth - 8 * (columns - 1)) / columns;
            final chosen = ChatLook.named(model.chatLook);
            return Wrap(
              spacing: 8,
              runSpacing: 10,
              children: [
                for (final look in ChatLook.values)
                  if (look != ChatLook.own || model.chatPicture != null)
                    _Sample(
                      width: width,
                      label: look.label,
                      chosen: look == chosen,
                      onTap: () => model.setChatLook(look.name),
                      child: ChatBackground(look: look, own: model.chatPicture),
                    ),
                _Sample(
                  width: width,
                  label: model.chatPicture == null ? 'Add yours' : 'Change',
                  chosen: false,
                  onTap: () => _own(context),
                  child: const ColoredBox(
                    color: Palette.raised,
                    child: Icon(Ic.image, size: 22, color: Palette.butter),
                  ),
                ),
              ],
            );
          },
        ),
      );
}

class _Sample extends StatelessWidget {
  const _Sample({
    required this.width,
    required this.label,
    required this.chosen,
    required this.onTap,
    required this.child,
  });
  final double width;
  final String label;
  final bool chosen;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        child: Semantics(
          button: true,
          selected: chosen,
          label: '$label chat background',
          excludeSemantics: true,
          child: Pressable(
            onTap: onTap,
            padding: const EdgeInsets.all(2),
            child: Column(
              children: [
                AnimatedContainer(
                  duration: Motion.quick,
                  height: width * 1.15,
                  width: width,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    borderRadius: Shape.control,
                    border: Border.all(
                      width: 2,
                      color: chosen ? Palette.butter : Palette.hairline,
                    ),
                  ),
                  child: ClipRRect(borderRadius: Shape.small, child: child),
                ),
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: Type.small.copyWith(color: chosen ? Palette.text : null),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
