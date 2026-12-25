import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:image/image.dart' as img;

import 'kit.dart';
import 'theme.dart';

Future<String?> pickImage() async =>
    (await FilePicker.pickFile(type: FileType.image))?.path;

/// Lets a person frame a picture of themselves. Gives back a small square JPEG,
/// drawn afresh so that nothing hidden in the photo, such as where it was
/// taken, comes along. Null when they change their mind.
Future<Uint8List?> framePicture(BuildContext context, String path) async {
  final photo = await _open(await File(path).readAsBytes(), 1200);
  if (!context.mounted) {
    photo.dispose();
    return null;
  }
  final framed = await showPanel<Uint8List>(
    context,
    (_) => PictureEditor(photo: photo),
  );
  photo.dispose();
  return framed;
}

/// Something ready to send in chat.
typedef ChatPicture = ({Uint8List bytes, int width, int height, bool gif});

const maxGifBytes = 8000000;

/// Gets a picture ready for chat: small enough to load quickly, and drawn
/// afresh so that nothing hidden in it is sent. GIFs go as they are, or they
/// would stop moving. Throws when it is not a picture, or gives null for a GIF
/// that is too big.
Future<ChatPicture?> pictureForChat(Uint8List bytes) async {
  final gif = bytes.length > 6 && String.fromCharCodes(bytes, 0, 4) == 'GIF8';
  if (gif && bytes.length > maxGifBytes) return null;
  final photo = await _open(bytes, gif ? 4000 : 1600);
  try {
    final (width, height) = (photo.width, photo.height);
    if (gif) return (bytes: bytes, width: width, height: height, gif: true);
    // Stickers have see-through edges, which a JPEG would turn black.
    final pixels = (await photo.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
    var clear = false;
    for (var i = 3; i < pixels.lengthInBytes && !clear; i += 4 * 7) {
      clear = pixels.getUint8(i) < 250;
    }
    if (clear) {
      final png = (await photo.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      if (png.length < 3000000) return (bytes: png, width: width, height: height, gif: false);
    }
    return (
      bytes: await _jpeg(photo, quality: 82),
      width: width,
      height: height,
      gif: false,
    );
  } finally {
    photo.dispose();
  }
}

/// Makes a copy of a photo at a size fit for a background.
Future<Uint8List> backgroundFrom(String path) async {
  final photo = await _open(await File(path).readAsBytes(), 1400);
  try {
    return await _jpeg(photo, quality: 84);
  } finally {
    photo.dispose();
  }
}

Future<ui.Image> _open(Uint8List bytes, int longest) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (width, height) {
      final scale = min(1.0, longest / max(width, height));
      return ui.TargetImageSize(
        width: max(1, (width * scale).round()),
        height: max(1, (height * scale).round()),
      );
    },
  );
  final frame = await codec.getNextFrame();
  codec.dispose();
  return frame.image;
}

Future<Uint8List> _jpeg(ui.Image image, {required int quality}) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  return compute(_encode, (
    bytes: data!.buffer.asUint8List(),
    width: image.width,
    height: image.height,
    quality: quality,
  ));
}

Uint8List _encode(({Uint8List bytes, int width, int height, int quality}) p) =>
    img.encodeJpg(
      img.Image.fromBytes(
        width: p.width,
        height: p.height,
        bytes: p.bytes.buffer,
        numChannels: 4,
      ).convert(numChannels: 3),
      quality: p.quality,
    );

class PictureEditor extends StatefulWidget {
  const PictureEditor({required this.photo, super.key});
  final ui.Image photo;

  @override
  State<PictureEditor> createState() => _PictureEditorState();
}

class _PictureEditorState extends State<PictureEditor> {
  static const _side = 260.0;
  static const _saved = 256;
  static const _most = 5.0;

  final _frame = GlobalKey();
  late final Size _fit = () {
    final scale = _side / min(widget.photo.width, widget.photo.height);
    return Size(widget.photo.width * scale, widget.photo.height * scale);
  }();
  late final _view = TransformationController(
    Matrix4.translationValues((_side - _fit.width) / 2, (_side - _fit.height) / 2, 0),
  );
  bool _saving = false;

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  /// Zooms around the middle of the circle, never showing past an edge.
  void _zoom(double to) {
    final now = _view.value;
    final from = now.getMaxScaleOnAxis();
    final at = now.getTranslation();
    double shift(double t, double length) =>
        (_side / 2 - (_side / 2 - t) * to / from).clamp(_side - length * to, 0.0);
    _view.value = Matrix4.identity()
      ..translateByDouble(shift(at.x, _fit.width), shift(at.y, _fit.height), 0, 1)
      ..scaleByDouble(to, to, to, 1);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final area = _frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await area.toImage(pixelRatio: _saved / _side);
    final bytes = await _jpeg(image, quality: 86);
    image.dispose();
    if (mounted) Navigator.pop(context, bytes);
  }

  @override
  Widget build(BuildContext context) => Panel(
        title: 'Your picture',
        width: 360,
        actions: [
          OutlinedButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: _saving ? const Spinner(size: 14) : const Text('Use this picture'),
          ),
        ],
        child: Column(
          children: [
            SizedBox.square(
              dimension: _side,
              child: Stack(
                children: [
                  RepaintBoundary(
                    key: _frame,
                    child: ColoredBox(
                      color: Palette.velvet,
                      child: InteractiveViewer(
                        transformationController: _view,
                        constrained: false,
                        minScale: 1,
                        maxScale: _most,
                        child: SizedBox.fromSize(
                          size: _fit,
                          child: RawImage(
                            image: widget.photo,
                            fit: BoxFit.fill,
                            filterQuality: FilterQuality.medium,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const Positioned.fill(
                    child: IgnorePointer(child: CustomPaint(painter: _Circle())),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: _side,
              child: ListenableBuilder(
                listenable: _view,
                builder: (context, _) => Slider(
                  value: _view.value.getMaxScaleOnAxis().clamp(1, _most),
                  min: 1,
                  max: _most,
                  semanticFormatterCallback: (v) => 'Zoom ${v.toStringAsFixed(1)} times',
                  onChanged: _zoom,
                ),
              ),
            ),
            const Text('Drag to move, and slide to zoom.', style: Type.small),
          ],
        ),
      );
}

/// Dims what the round picture will leave out.
class _Circle extends CustomPainter {
  const _Circle();

  @override
  void paint(Canvas canvas, Size size) {
    final circle = Rect.fromCircle(center: size.center(Offset.zero), radius: size.width / 2);
    canvas
      ..drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(Offset.zero & size)
          ..addOval(circle),
        Paint()..color = Palette.panel.withValues(alpha: 0.8),
      )
      ..drawOval(
        circle.deflate(1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Palette.butter,
      );
  }

  @override
  bool shouldRepaint(_Circle old) => false;
}
