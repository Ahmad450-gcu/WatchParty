import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../room/models.dart';
import '../sync/sync_engine.dart';
import 'party_player.dart';

/// Plays direct links and local files.
class MediaFilePlayer extends PartyPlayer {
  MediaFilePlayer({this.localPath}) {
    _subscriptions = [
      _player.stream.duration.listen((d) {
        durationMs.value = d.inMilliseconds.toDouble();
        _publish();
      }),
      _player.stream.playing.listen((_) => _publish()),
      _player.stream.buffering.listen((_) => _publish()),
      _player.stream.completed.listen((done) {
        if (done) reportEnded();
      }),
      _player.stream.error.listen((_) {
        // The library also reports recoverable decoding noise here, so only
        // treat it as fatal when nothing could be opened.
        if (_player.state.duration == Duration.zero) {
          problem.value =
              localPath == null ? PlayerProblem.offline : PlayerProblem.unsupported;
        }
      }),
    ];
    _timer = Timer.periodic(const Duration(milliseconds: 200), (_) => _publish());
  }

  /// Where this person's own copy is, for file items.
  final String? localPath;

  final _player = Player(
    configuration: const PlayerConfiguration(title: 'WatchParty'),
  );
  late final _video = VideoController(_player);
  late final List<StreamSubscription<dynamic>> _subscriptions;
  late final Timer _timer;

  /// Chooses audio and subtitle tracks.
  Player get tracks => _player;

  @override
  SyncTuning get tuning => SyncTuning.precise;
  @override
  bool get allowsOverlay => true;
  @override
  bool get allowsBackground => true;
  @override
  bool get interactive => false;

  @override
  Future<void> load(MediaItem item, {double startMs = 0}) => _player.open(
        Media(
          localPath ?? item.ref,
          start: startMs > 0 ? Duration(milliseconds: startMs.round()) : null,
        ),
        play: false,
      );

  void _publish() {
    final state = _player.state;
    report(PlayerSnapshot(
      loaded: state.duration > Duration.zero,
      playing: state.playing,
      buffering: state.buffering,
      positionMs: state.position.inMicroseconds / 1000,
    ));
  }

  @override
  void play() => unawaited(_player.play());
  @override
  void pause() => unawaited(_player.pause());
  @override
  void seek(double positionMs) =>
      unawaited(_player.seek(Duration(milliseconds: positionMs.round())));
  @override
  void setRate(double rate) => unawaited(_player.setRate(rate));
  @override
  void setVolume(double volume) => unawaited(_player.setVolume(volume * 100));

  @override
  Widget buildView(BuildContext context) =>
      Video(controller: _video, controls: NoVideoControls);

  @override
  void dispose() {
    _timer.cancel();
    for (final s in _subscriptions) {
      s.cancel();
    }
    unawaited(_player.dispose());
    super.dispose();
  }
}
