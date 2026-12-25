import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:watchparty/players/party_player.dart';
import 'package:watchparty/room/models.dart';
import 'package:watchparty/room/room_connection.dart';
import 'package:watchparty/sync/sync_engine.dart';

/// Plays in real time, with a delay before it starts and after each seek.
class SimulatedPlayer extends PartyPlayer {
  SimulatedPlayer(this.delayMs, this.tuning) {
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
  }

  final double delayMs;
  @override
  final SyncTuning tuning;
  late final Timer _timer;
  double _position = 0;
  double _at = monotonicMs();
  double _busyUntil = 0;
  double _rate = 1;
  bool _playing = false;
  bool _loaded = false;

  double get position {
    final now = monotonicMs();
    final from = _at > _busyUntil ? _at : _busyUntil;
    if (_playing && now > from) _position += (now - from) * _rate;
    _at = now;
    return _position;
  }

  void _tick() => report(PlayerSnapshot(
        loaded: _loaded,
        playing: _playing,
        buffering: monotonicMs() < _busyUntil,
        positionMs: position,
      ));

  void _busy() => _busyUntil = monotonicMs() + delayMs;

  @override
  Future<void> load(MediaItem item, {double startMs = 0}) async {
    await Future<void>.delayed(Duration(milliseconds: delayMs.round()));
    _position = startMs;
    _loaded = true;
  }

  @override
  void play() {
    if (_playing) return;
    position;
    _playing = true;
    _busy();
  }

  @override
  void pause() {
    position;
    _playing = false;
  }

  @override
  void seek(double positionMs) {
    position;
    _position = positionMs;
    _busy();
  }

  @override
  void setRate(double rate) {
    position;
    _rate = rate;
  }

  @override
  void setVolume(double volume) {}
  @override
  bool get allowsOverlay => false;
  @override
  bool get allowsBackground => false;
  @override
  bool get interactive => false;
  @override
  Widget buildView(BuildContext context) => const SizedBox();

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }
}
