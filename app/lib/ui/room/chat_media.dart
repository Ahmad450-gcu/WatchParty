import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../room/models.dart';
import '../../room/room_controller.dart';
import '../icons.dart';
import '../kit.dart';
import '../platform.dart';
import '../theme.dart';

/// Where voice messages are kept while they are recorded or played.
Future<File> _voiceFile(String name) async {
  final folder = Directory('${(await getTemporaryDirectory()).path}/watchparty-voice');
  await folder.create(recursive: true);
  return File('${folder.path}/$name.m4a');
}

Future<void> _discard(File? file) async {
  try {
    await file?.delete();
  } on FileSystemException {
    // Already gone, or still being closed. The system clears this folder.
  }
}

typedef VoiceClip = ({Uint8List bytes, int durationMs, List<int> levels});

/// Shortens a list of loudness readings to a few bars, keeping the peaks.
List<int> barsFrom(List<int> readings, [int most = 36]) {
  if (readings.length <= most) return [...readings];
  return [
    for (var i = 0; i < most; i++)
      readings
          .sublist(
            i * readings.length ~/ most,
            max(i * readings.length ~/ most + 1, (i + 1) * readings.length ~/ most),
          )
          .reduce(max),
  ];
}

/// Records one voice message at a time.
class VoiceRecorder extends ChangeNotifier {
  static const longest = Duration(minutes: 2);

  AudioRecorder? _recorder;
  StreamSubscription<Amplitude>? _listening;
  Timer? _clock;
  final _length = Stopwatch();
  File? _file;
  bool _disposed = false;

  /// From the press on the microphone until the message is sent or thrown away.
  bool active = false;
  final List<int> readings = [];
  Duration get elapsed => _length.elapsed < longest ? _length.elapsed : longest;

  /// Gives back why it could not start, or null when it did.
  Future<String?> start() async {
    if (active) return null;
    active = true;
    readings.clear();
    _length.reset();
    notifyListeners();
    final recorder = _recorder ??= AudioRecorder();
    try {
      if (!await recorder.hasPermission()) {
        cancel();
        return 'Allow the microphone for WatchParty in your settings to send voice messages.';
      }
      final file = await _voiceFile('recording-${DateTime.now().microsecondsSinceEpoch}');
      if (!active || _disposed) return null;
      _file = file;
      await recorder.start(
        const RecordConfig(
          bitRate: 96000,
          numChannels: 1,
          noiseSuppress: true,
          // Taking over the phone's sound would pause the film for everyone.
          audioInterruption: AudioInterruptionMode.none,
        ),
        path: file.path,
      );
      if (!active || _disposed) {
        await recorder.cancel();
        return null;
      }
    } on Object {
      cancel();
      return "The microphone couldn't be started. Another app may be using it.";
    }
    _length.start();
    _listening = recorder
        .onAmplitudeChanged(const Duration(milliseconds: 100))
        .listen((a) => readings.add(((a.current + 48) / 5).round().clamp(0, 9)));
    _clock = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (_length.elapsed >= longest) unawaited(_stop());
      notifyListeners();
    });
    return null;
  }

  Future<void> _stop() async {
    _length.stop();
    _clock?.cancel();
    await _listening?.cancel();
    _listening = null;
    try {
      if (await _recorder?.isRecording() ?? false) await _recorder?.stop();
    } on Object {
      // Whatever was written before is checked by the caller.
    }
  }

  /// Ends the recording. Null when there is nothing worth sending.
  Future<VoiceClip?> finish() async {
    final file = _file;
    await _stop();
    final length = elapsed;
    final levels = barsFrom(readings);
    Uint8List? bytes;
    if (length.inMilliseconds >= 500 && file != null && await file.exists()) {
      bytes = await file.readAsBytes();
    }
    _done();
    return bytes == null || bytes.length < 200
        ? null
        : (bytes: bytes, durationMs: length.inMilliseconds, levels: levels);
  }

  void cancel() => unawaited(_stop().whenComplete(_done));

  void _done() {
    unawaited(_discard(_file));
    _file = null;
    active = false;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _clock?.cancel();
    unawaited(_stop().whenComplete(() async {
      await _discard(_file);
      await _recorder?.dispose();
    }));
    super.dispose();
  }
}

/// Plays one voice message at a time.
class VoicePlayback extends ChangeNotifier {
  VoicePlayback(this.room);
  final RoomController room;

  Player? _player;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  final Map<String, File> _files = {};
  bool _disposed = false;

  /// The message being played, or paused half way.
  String? current;
  bool playing = false;
  bool loading = false;
  double progress = 0;

  Player _ready() {
    if (_player case final player?) return player;
    final player = Player(configuration: const PlayerConfiguration(title: 'WatchParty voice'));
    _subscriptions
      ..add(player.stream.playing.listen((on) {
        playing = on;
        _changed();
      }))
      ..add(player.stream.position.listen((at) {
        final length = player.state.duration.inMilliseconds;
        progress = length > 0 ? (at.inMilliseconds / length).clamp(0, 1) : 0;
        _changed();
      }))
      ..add(player.stream.completed.listen((done) {
        if (!done) return;
        current = null;
        playing = false;
        progress = 0;
        _changed();
      }));
    return _player = player;
  }

  void _changed() {
    if (_disposed) return;
    notifyListeners();
  }

  /// Gives back false when the message could not be fetched.
  Future<bool> toggle(ChatMedia media) async {
    if (current == media.id) {
      if (!loading) await _player?.playOrPause();
      return true;
    }
    current = media.id;
    loading = true;
    playing = false;
    progress = 0;
    _changed();
    try {
      await _player?.stop();
      // Played from a file, because a player has to jump around in it.
      final file = _files[media.id] ??= await _fetch(media.id);
      if (_disposed || current != media.id) return true;
      await _ready().open(Media(file.path));
      return true;
    } on Object {
      if (current == media.id) current = null;
      return false;
    } finally {
      if (current == media.id || current == null) loading = false;
      _changed();
    }
  }

  Future<File> _fetch(String id) async {
    final bytes = await room.api.media(room.room!.roomId, id);
    return (await _voiceFile(id)).writeAsBytes(bytes);
  }

  Future<void> stop() async {
    current = null;
    await _player?.stop();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final s in _subscriptions) {
      s.cancel();
    }
    final files = _files.values.toList();
    unawaited((_player?.dispose() ?? Future.value()).whenComplete(() {
      files.forEach(_discard);
    }));
    super.dispose();
  }
}

/// The shape of a voice message. The part already heard is brighter.
class VoiceBars extends StatelessWidget {
  const VoiceBars({required this.levels, this.progress = 0, this.color = Palette.butter, super.key});
  final List<int> levels;
  final double progress;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: const Size(double.infinity, 24),
        painter: _BarsPainter(levels, progress, color),
      );
}

class _BarsPainter extends CustomPainter {
  const _BarsPainter(this.levels, this.progress, this.color);
  final List<int> levels;
  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const pitch = 4.5;
    final count = max(1, size.width ~/ pitch);
    final paint = Paint()
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < count; i++) {
      final level = levels.isEmpty ? 0 : levels[i * levels.length ~/ count];
      final half = 1.0 + level / 9 * (size.height / 2 - 2.5);
      final x = i * pitch + 1.5;
      paint.color = i / count < progress ? color : Palette.muted.withValues(alpha: 0.6);
      canvas.drawLine(
        Offset(x, size.height / 2 - half),
        Offset(x, size.height / 2 + half),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.progress != progress || old.levels != levels || old.color != color;
}

/// A voice message in the chat.
class VoiceNote extends StatelessWidget {
  const VoiceNote({required this.media, required this.playback, super.key});
  final ChatMedia media;
  final VoicePlayback playback;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: playback,
        builder: (context, _) {
          final mine = playback.current == media.id;
          final playing = mine && playback.playing;
          final length = (media.durationMs ?? 0).toDouble();
          return Container(
            constraints: const BoxConstraints(maxWidth: 250),
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
            decoration: const BoxDecoration(
              color: Palette.raised,
              borderRadius: Shape.control,
            ),
            child: Row(
              children: [
                IconButton(
                  tooltip: playing ? 'Pause voice message' : 'Play voice message',
                  icon: mine && playback.loading
                      ? const Spinner()
                      : Icon(playing ? Ic.pause : Ic.play, color: Palette.butter),
                  onPressed: () async {
                    if (!await playback.toggle(media) && context.mounted) {
                      showNotice(context, 'This voice message is no longer available.');
                    }
                  },
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: ExcludeSemantics(
                    child: VoiceBars(
                      levels: media.levels,
                      progress: mine ? playback.progress : 0,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  formatTime(mine && playback.progress > 0
                      ? length * playback.progress
                      : length),
                  style: Type.digits.copyWith(color: Palette.muted),
                ),
              ],
            ),
          );
        },
      );
}

/// A photo or GIF in the chat. Opens large when pressed.
class ChatPhoto extends StatelessWidget {
  const ChatPhoto({required this.room, required this.media, required this.from, super.key});
  final RoomController room;
  final ChatMedia media;
  final String from;

  ImageProvider _picture() => NetworkImage(
        room.api.mediaUrl(room.room!.roomId, media.id),
        headers: room.api.mediaHeaders,
      );

  @override
  Widget build(BuildContext context) {
    final width = (media.width ?? 4).toDouble();
    final height = (media.height ?? 3).toDouble();
    // Fits in the panel, whatever its shape, without jumping as it loads.
    final scale = min(240 / width, 260 / height);
    final small = min(scale, max(1.0, 90 / max(width, height)));
    final shown = Size(max(48, width * small), max(48, height * small));
    final picture = _picture();
    final label = '${media.kind.label} from $from';
    return Semantics(
      button: true,
      image: true,
      label: label,
      child: GestureDetector(
        onTap: () => _open(context, picture, label),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Container(
            width: shown.width,
            height: shown.height,
            margin: const EdgeInsets.symmetric(vertical: 4),
            clipBehavior: Clip.antiAlias,
            decoration: const BoxDecoration(
              color: Palette.raised,
              borderRadius: Shape.control,
            ),
            child: Image(
              image: media.kind == ChatMediaKind.gif
                  ? picture
                  : ResizeImage(
                      picture,
                      width: (shown.width * MediaQuery.devicePixelRatioOf(context)).round(),
                    ),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              excludeFromSemantics: true,
              loadingBuilder: (_, child, progress) =>
                  progress == null ? child : const Center(child: Spinner()),
              errorBuilder: (_, _, _) => const Center(
                child: Tooltip(
                  message: 'No longer available',
                  child: Icon(Ic.image, color: Palette.muted),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static void _open(BuildContext context, ImageProvider picture, String label) {
    unawaited(showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close picture',
      barrierColor: const Color(0xE6000000),
      transitionDuration:
          MediaQuery.disableAnimationsOf(context) ? Duration.zero : Motion.settle,
      transitionBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
      pageBuilder: (context, _, _) => SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                onTap: () => Navigator.pop(context),
                child: InteractiveViewer(
                  maxScale: 5,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Image(
                      image: picture,
                      semanticLabel: label,
                      errorBuilder: (_, _, _) => const Center(
                        child: Text('No longer available', style: Type.body),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 12,
              right: 12,
              child: Material(
                color: Palette.raised,
                borderRadius: Shape.control,
                child: IconButton(
                  tooltip: 'Close',
                  icon: const Icon(Ic.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
            ),
          ],
        ),
      ),
    ));
  }
}

/// Takes the place of the message box while recording.
class RecordingBar extends StatelessWidget {
  const RecordingBar({required this.recorder, required this.onSend, super.key});
  final VoiceRecorder recorder;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: recorder,
        builder: (context, _) => Padding(
          padding: EdgeInsets.symmetric(horizontal: 4, vertical: isDesktop ? 3 : 4),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Throw away',
                icon: const Icon(Ic.trash, color: Palette.bad),
                onPressed: recorder.cancel,
              ),
              const SizedBox(width: 4),
              Semantics(
                liveRegion: true,
                label: 'Recording',
                child: const DecoratedBox(
                  decoration: BoxDecoration(color: Palette.bad, shape: BoxShape.circle),
                  child: SizedBox.square(dimension: 8),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                formatTime(recorder.elapsed.inMilliseconds.toDouble()),
                style: Type.digits,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ExcludeSemantics(
                  child: VoiceBars(
                    levels: [
                      // The latest few seconds, newest on the right.
                      ...List.filled(max(0, 40 - recorder.readings.length), 0),
                      ...recorder.readings.skip(max(0, recorder.readings.length - 40)),
                    ],
                    progress: 1,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Send voice message',
                icon: const Icon(Ic.send, color: Palette.butter),
                onPressed: onSend,
              ),
            ],
          ),
        ),
      );
}
