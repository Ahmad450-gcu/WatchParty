import 'package:flutter/material.dart';

import '../room/models.dart';
import 'icons.dart';
import 'kit.dart';
import 'theme.dart';

/// Free short films, so a first room can start with one press.
class Pick {
  const Pick(this.title, this.about, this.minutes, this.id, this.still);
  final String title;
  final String about;
  final int minutes;
  final String id;
  final String still;

  MediaItem get item => MediaItem(
        provider: MediaProvider.youtube,
        ref: id,
        title: title,
        thumbnail: 'https://i.ytimg.com/vi/$id/mqdefault.jpg',
      );
}

const picks = [
  Pick('Sprite Fright', 'Horror comedy', 10, '_cMxraX_5RE', 'assets/art/pick-sprite-fright.webp'),
  Pick('Spring', 'Fantasy', 8, 'WhWc3b3KhnY', 'assets/art/pick-spring.webp'),
  Pick('Wing It!', 'Comedy', 4, 'u9lj-c29dxI', 'assets/art/pick-wing-it.webp'),
  Pick('Charge', 'Science fiction', 4, 'UXqq0ZvbOnk', 'assets/art/pick-charge.webp'),
  Pick('Coffee Run', 'Romance', 3, 'PVGeM40dABA', 'assets/art/pick-coffee-run.webp'),
  Pick('Cosmos Laundromat', 'Absurd drama', 12, 'Y-rmzh0PI3c', 'assets/art/pick-cosmos.webp'),
  Pick('Sintel', 'Adventure', 15, 'eRsGyueVLvQ', 'assets/art/pick-sintel.webp'),
];

/// A picture that lifts a little and offers to play when pointed at.
class Still extends StatefulWidget {
  const Still({
    required this.url,
    required this.title,
    required this.detail,
    required this.onTap,
    this.poster,
    this.width = 220,
    this.busy = false,
    super.key,
  });

  final String? url;

  /// The words for a poster made when there is no picture.
  final String? poster;
  final String title;
  final String detail;
  final VoidCallback? onTap;
  final double width;
  final bool busy;

  @override
  State<Still> createState() => _StillState();
}

class _StillState extends State<Still> {
  bool _on = false;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: '${widget.title}, ${widget.detail}',
        excludeSemantics: true,
        onTap: widget.onTap,
        child: FocusableActionDetector(
          enabled: widget.onTap != null,
          mouseCursor: SystemMouseCursors.click,
          onShowHoverHighlight: (on) => setState(() => _on = on),
          onShowFocusHighlight: (on) => setState(() => _on = on),
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) => widget.onTap?.call(),
            ),
          },
          child: GestureDetector(
            onTap: widget.onTap,
            child: SizedBox(
              width: widget.width,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AnimatedContainer(
                    duration: Motion.settle,
                    curve: Motion.curve,
                    transform: Matrix4.translationValues(0, _on ? -4 : 0, 0),
                    decoration: BoxDecoration(
                      borderRadius: const BorderRadius.all(Radius.circular(14)),
                      boxShadow: _on ? Shape.lifted : const [],
                    ),
                    foregroundDecoration: BoxDecoration(
                      borderRadius: const BorderRadius.all(Radius.circular(14)),
                      border: Border.all(
                        width: 2.5,
                        strokeAlign: BorderSide.strokeAlignOutside,
                        color: _on ? Palette.butter : const Color(0x00FFD25A),
                      ),
                    ),
                    child: Stack(
                      children: [
                        Cover(
                          url: widget.url,
                          title: widget.poster ?? widget.title,
                          width: widget.width,
                          radius: const BorderRadius.all(Radius.circular(14)),
                        ),
                        if (_on || widget.busy)
                          Positioned(
                            right: 10,
                            bottom: 10,
                            child: Container(
                              width: 38,
                              height: 38,
                              alignment: Alignment.center,
                              decoration: const BoxDecoration(
                                color: Palette.butter,
                                shape: BoxShape.circle,
                              ),
                              child: widget.busy
                                  ? const Spinner(color: Palette.onButter)
                                  : const Icon(Ic.play, size: 18, color: Palette.onButter),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Type.heading,
                  ),
                  Text(
                    widget.detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Type.small.copyWith(color: Palette.soft),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
