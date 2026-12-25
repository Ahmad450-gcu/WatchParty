import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../room/room_controller.dart';
import '../platform.dart';
import '../theme.dart';

/// Reactions to the film, floating up for a moment with the sender's name.
class Cheers extends StatefulWidget {
  const Cheers({required this.room, super.key});
  final RoomController room;

  @override
  State<Cheers> createState() => _CheersState();
}

class _CheersState extends State<Cheers> with TickerProviderStateMixin {
  static const _most = 14;
  final _random = Random();
  final _flying = <({String emoji, String name, double x, AnimationController rise})>[];
  late final StreamSubscription<Cheer> _incoming = widget.room.cheers.listen(_add);

  @override
  void initState() {
    super.initState();
    _incoming;
  }

  @override
  void dispose() {
    _incoming.cancel();
    for (final f in _flying) {
      f.rise.dispose();
    }
    super.dispose();
  }

  void _add(Cheer cheer) {
    if (_flying.length >= _most) return;
    final rise = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));
    final one = (
      emoji: cheer.emoji,
      name: cheer.name,
      x: 0.12 + _random.nextDouble() * 0.68,
      rise: rise,
    );
    setState(() => _flying.add(one));
    rise.forward().whenComplete(() {
      if (!mounted) return;
      setState(() => _flying.remove(one));
      rise.dispose();
    });
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return IgnorePointer(
      child: ExcludeSemantics(
        child: ClipRect(
          child: LayoutBuilder(
            builder: (context, box) => Stack(
              children: [
                for (final f in _flying)
                  AnimatedBuilder(
                    key: ObjectKey(f.rise),
                    animation: f.rise,
                    builder: (context, child) {
                      final t = f.rise.value;
                      return Positioned(
                        left: f.x * box.maxWidth + (still ? 0 : sin(t * 7 + f.x * 9) * 9),
                        bottom: still ? 24 : t * min(box.maxHeight * 0.8, 340),
                        child: Opacity(
                          opacity: t < 0.1 ? t * 10 : ((1 - t) / 0.35).clamp(0, 1),
                          child: child,
                        ),
                      );
                    },
                    child: Column(
                      children: [
                        Text(f.emoji, style: const TextStyle(fontSize: 34, height: 1.2)),
                        Text(
                          f.name,
                          style: Type.small.copyWith(
                            color: Palette.text,
                            fontWeight: FontWeight.w600,
                            shadows: const [Shadow(blurRadius: 4), Shadow(blurRadius: 2)],
                          ),
                        ),
                      ],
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

/// One press sends a reaction to everyone. Beside it, who is typing.
class CheerBar extends StatelessWidget {
  const CheerBar({required this.room, super.key});
  final RoomController room;

  @override
  Widget build(BuildContext context) {
    final typing = room.typing;
    return SizedBox(
      height: isDesktop ? 34 : 42,
      child: Row(
        children: [
          if (room.room?.current != null)
            for (final (i, emoji) in cheerEmoji.indexed)
              IconButton(
                tooltip: isDesktop ? 'React to the film (${i + 1})' : 'React to the film',
                style: ButtonStyle(
                  fixedSize: WidgetStatePropertyAll(Size.square(isDesktop ? 32 : 40)),
                  minimumSize: WidgetStatePropertyAll(Size.square(isDesktop ? 32 : 40)),
                  padding: const WidgetStatePropertyAll(EdgeInsets.zero),
                ),
                onPressed: () => room.cheer(emoji),
                icon: Text(emoji, style: const TextStyle(fontSize: 17, height: 1.2)),
              ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              switch (typing.length) {
                0 => '',
                1 => '${typing.first} is typing…',
                _ => '${typing.length} are typing…',
              },
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: Type.small,
            ),
          ),
        ],
      ),
    );
  }
}
