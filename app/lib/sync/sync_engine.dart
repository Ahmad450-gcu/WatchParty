import 'clock.dart';
import 'timeline.dart';

/// The controls the engine needs from any kind of player.
abstract interface class PlayerControls {
  void play();
  void pause();
  void seek(double positionMs);
  void setRate(double rate);
}

/// What a player reported about itself at one moment.
class PlayerSnapshot {
  const PlayerSnapshot({
    required this.loaded,
    required this.playing,
    required this.buffering,
    required this.positionMs,
  });

  /// Loaded far enough that playback can begin straight away.
  final bool loaded;
  final bool playing;
  final bool buffering;
  final double positionMs;
}

class SyncTuning {
  const SyncTuning({
    required this.ignoreMs,
    required this.seekMs,
    required this.seekCooldownMs,
    required this.freshSeekMs,
    required this.quickJumps,
    this.smooth = false,
    this.rateStep = 0.01,
    this.reloads = true,
  });

  /// Local files and direct links: small speed changes nobody can hear.
  static const precise = SyncTuning(
    ignoreMs: 60,
    seekMs: 2000,
    seekCooldownMs: 3000,
    freshSeekMs: 150,
    quickJumps: 2,
    reloads: false,
  );

  /// Web players: YouTube takes speeds in steps of 5%, and every seek costs a
  /// reload that can leave a phone as far behind as it was. So small gaps are
  /// closed by speed, and only large ones by a jump.
  static const web = SyncTuning(
    ignoreMs: 200,
    seekMs: 2500,
    seekCooldownMs: 10000,
    freshSeekMs: 2500,
    quickJumps: 1,
    rateStep: 0.05,
  );

  /// Streaming services: they accept small speed changes, and people notice a
  /// jump far more than being a second apart for a while.
  static const streaming = SyncTuning(
    ignoreMs: 150,
    seekMs: 3000,
    seekCooldownMs: 10000,
    freshSeekMs: 3000,
    quickJumps: 1,
    smooth: true,
  );

  /// The smallest change of speed the player accepts.
  final double rateStep;

  /// Whether to close gaps by speed alone unless they are large.
  final bool smooth;

  /// Whether every pause or jump makes the player load again.
  final bool reloads;
  final double ignoreMs;
  final double seekMs;
  final double seekCooldownMs;

  /// The gap worth jumping over just after a start or a seek.
  final double freshSeekMs;
  final int quickJumps;
}

enum SyncHealth { idle, preparing, synced, correcting, stalled }

enum IntentKind { play, pause, seek }

/// Someone used the player's own controls instead of ours.
class PlayerIntent {
  const PlayerIntent(this.kind, this.positionMs);
  final IntentKind kind;
  final double positionMs;
}

/// Keeps one player on the room's timeline.
///
/// Contains no timers and reads no clock: the caller passes local monotonic
/// time to every method, which makes every timing case testable.
class SyncEngine {
  SyncEngine({
    required this.userId,
    required this.clock,
    required this.player,
    required this.tuning,
    required this.onStatus,
    required this.onIntent,
    this.takesIntents = _always,
    this.isAlone = _never,
    this.onAnchor,
    double? seekLagMs,
  })  : _seekLagMs = seekLagMs ?? 0,
        _lagKnown = seekLagMs != null;

  static const _stallAfterMs = 1500.0;
  static const _startupGraceMs = 3000.0;
  static const _settleMs = 1200.0;
  static const _obeyMs = 400.0;
  static const _frozenMs = 15.0;
  static const _freshMs = 6000.0;

  /// How long a requested change may take before it counts as falling behind.
  static const _changeMs = 4000.0;

  /// How long to trust a press before the room has confirmed it.
  static const _confirmMs = 2000.0;

  /// A gap that does not matter to someone watching alone.
  static const _aloneMs = 1500.0;

  /// The furthest a service lands from where a skip asked it to go.
  static const _landingMs = 3000.0;

  final String userId;
  final ServerClock clock;
  final PlayerControls player;
  final SyncTuning tuning;

  /// Tells the room whether this player is keeping up.
  final void Function({required bool stalled}) onStatus;
  final void Function(PlayerIntent intent) onIntent;

  /// Whether the player's own controls can be used right now. If not, any
  /// change it makes by itself is put right instead of passed to the room.
  final bool Function() takesIntents;
  static bool _always() => true;

  /// Whether nobody else is watching, so being exactly on time is pointless.
  final bool Function() isAlone;
  static bool _never() => false;

  /// Asks the room to continue from where this player is. Someone watching
  /// alone should never lose part of the film because it was slow to load.
  final void Function(double positionMs)? onAnchor;
  double _lastAnchorAt = double.negativeInfinity;

  Timeline _timeline = Timeline.idle;
  PlayerSnapshot? _snapshot;

  /// The last report that was not in the middle of loading. Players pass
  /// through loading when someone presses play, so presses show up against this.
  PlayerSnapshot? _steady;
  double _snapshotAt = 0;

  /// When the position last moved forward on its own.
  double _lastAdvanceAt = 0;
  double _lastCommandAt = double.negativeInfinity;
  double _lastSeekAt = double.negativeInfinity;
  double _startedAt = double.negativeInfinity;
  double _rate = 1;
  bool? _wantPlaying;

  /// Whether the player has done what [_wantPlaying] asked.
  bool _obeyed = false;
  double _aheadUntil = double.negativeInfinity;
  double? _aheadSeek;
  bool _stalled = false;
  bool _measureSeek = false;
  int _readySentFor = -1;
  bool _announced = false;

  /// How far behind this player usually lands after a seek.
  double _seekLagMs;
  bool _lagKnown;

  /// Lets the next video start with what this one learned.
  double? get seekLagMs => _lagKnown ? _seekLagMs : null;

  /// Quick jumps still allowed after a change. The first seek is what teaches
  /// us how late seeks land, so there must be room for a second.
  late int _jumpsLeft = tuning.quickJumps;
  int _alignedFor = -1;
  int _landedFor = -1;

  double driftMs = 0;
  SyncHealth health = SyncHealth.idle;

  void onTimeline(Timeline next, double nowMs) {
    if (next.revision <= _timeline.revision) return;
    final moved = next.cause == 'seek' || next.cause == 'load';
    final starting = next.state == TimelineState.playing &&
        _timeline.state != TimelineState.playing;
    _timeline = next;
    _aheadUntil = double.negativeInfinity;
    final ahead = _aheadSeek;
    _aheadSeek = null;
    // This player already went there when the person pressed.
    final there = ahead != null &&
        next.cause == 'seek' &&
        (ahead - next.positionMs).abs() < 50 &&
        (tuning.reloads || next.state == TimelineState.paused);
    if (there) _alignedFor = next.revision;
    if (moved || starting) {
      _startedAt = nowMs;
      // A change someone asked for must not wait for the correction cooldown.
      if (!there) _lastSeekAt = double.negativeInfinity;
      _measureSeek = false;
      _jumpsLeft = tuning.quickJumps;
    }
    if (next.state != TimelineState.playing) _stalled = false;
    tick(nowMs);
  }

  /// Does what this person just pressed straight away, before the room answers.
  /// If no answer comes, the player returns to where the room is.
  void anticipate({bool? playing, double? seekMs, required double nowMs}) {
    final snapshot = _snapshot;
    final state = _timeline.state;
    if (snapshot == null ||
        !snapshot.loaded ||
        (state != TimelineState.playing && state != TimelineState.paused)) {
      return;
    }
    // Starting early would only be undone in players that start on the dot.
    if (playing == true && !tuning.reloads) return;
    _aheadUntil = nowMs + _confirmMs;
    if (seekMs != null) {
      _aheadSeek = seekMs;
      _seekTo(seekMs, nowMs, compensate: false);
    }
    if (playing != null) _setPlaying(playing, snapshot, nowMs);
  }

  /// Call when the room refused what was anticipated.
  void giveUp() => _aheadUntil = double.negativeInfinity;

  /// Call when a different video is loaded or the connection was rebuilt.
  void reset() {
    _timeline = Timeline.idle;
    _snapshot = null;
    _steady = null;
    _wantPlaying = null;
    _aheadUntil = double.negativeInfinity;
    _aheadSeek = null;
    _rate = 1;
    _stalled = false;
    _measureSeek = false;
    _readySentFor = -1;
    _announced = false;
    _alignedFor = -1;
    _landedFor = -1;
    _jumpsLeft = tuning.quickJumps;
    _lastSeekAt = double.negativeInfinity;
    _lastCommandAt = double.negativeInfinity;
    health = SyncHealth.idle;
  }

  void forceResync(double nowMs) {
    _lastSeekAt = double.negativeInfinity;
    if (!_timeline.hasStarted(clock.serverNow(nowMs))) return;
    _seekTo(_target(nowMs), nowMs);
  }

  void onSnapshot(PlayerSnapshot next, double nowMs) {
    final previous = _snapshot;
    final previousAt = _snapshotAt;
    _snapshot = next;
    _snapshotAt = nowMs;
    if (previous != null && !previous.loaded && next.loaded) {
      // Made again, for example to show its own controls: whatever it does
      // first is not the viewer's choice, so it is told again what to do.
      _wantPlaying = null;
      _steady = null;
      _lastCommandAt = nowMs;
    }
    if (previous == null || next.positionMs - previous.positionMs > _frozenMs) {
      _lastAdvanceAt = nowMs;
    }
    if (!next.buffering) {
      final steady = _steady;
      _steady = next.loaded ? next : null;
      if (steady != null && next.loaded && takesIntents()) {
        _detectIntent(previous!, previousAt, steady, next, nowMs);
      }
      if (next.playing == _wantPlaying) _obeyed = true;
    }
    tick(nowMs);
  }

  void _detectIntent(
    PlayerSnapshot previous,
    double previousAt,
    PlayerSnapshot steady,
    PlayerSnapshot next,
    double nowMs,
  ) {
    final settled = nowMs - _lastCommandAt >= _settleMs;
    // Changes shortly after our own commands are their effects. Once a player
    // has obeyed, though, a quick press the other way is the person's.
    final pressed = _obeyed &&
        nowMs - _lastSeekAt >= _settleMs &&
        nowMs - _lastCommandAt >= _obeyMs;
    if (!settled && !pressed) return;
    final state = _timeline.state;
    if (state != TimelineState.playing && state != TimelineState.paused) return;

    final expected = previous.positionMs +
        (previous.playing ? (nowMs - previousAt) * _rate : 0);
    // Landing where the room already is, is our own seek arriving late.
    final jumped = !previous.buffering &&
        (next.positionMs - expected).abs() > 2500 &&
        (next.positionMs - _target(nowMs)).abs() > 2500;
    if (settled && jumped) {
      _lastCommandAt = nowMs;
      onIntent(PlayerIntent(IntentKind.seek, next.positionMs));
    } else if (steady.playing != next.playing && next.playing != _wantPlaying) {
      _lastCommandAt = nowMs;
      _wantPlaying = next.playing;
      onIntent(PlayerIntent(
        next.playing ? IntentKind.play : IntentKind.pause,
        next.positionMs,
      ));
    }
  }

  double _target(double nowMs) => _timeline.positionAt(clock.serverNow(nowMs));

  void tick(double nowMs) {
    final snapshot = _snapshot;
    if (_timeline.state == TimelineState.idle || !clock.isReady) {
      health = SyncHealth.idle;
      return;
    }
    if (snapshot == null || !snapshot.loaded) {
      health = SyncHealth.preparing;
      return;
    }
    if (nowMs < _aheadUntil) {
      final waiting = snapshot.buffering ||
          (_wantPlaying == true && !snapshot.playing);
      health = waiting ? SyncHealth.preparing : SyncHealth.synced;
      return;
    }
    if (_timeline.hasStarted(clock.serverNow(nowMs))) {
      _follow(snapshot, nowMs);
    } else {
      _hold(snapshot, nowMs);
    }
    _announce();
  }

  /// Paused, waiting, or a moment before a scheduled start.
  void _hold(PlayerSnapshot snapshot, double nowMs) {
    // A moment before a scheduled start, a player that is already going is left
    // going: stopping it costs more than being a little early.
    final going = _timeline.state == TimelineState.playing &&
        tuning.reloads &&
        _wantPlaying == true;
    if (!going) _setPlaying(false, snapshot, nowMs);
    driftMs = snapshot.positionMs - _timeline.positionMs;
    // Moving a web player makes it load again, which is worth it before a start
    // but not for a small gap after someone pressed pause.
    final tolerance = !tuning.reloads
        ? 80
        : _timeline.cause != 'pause' && !going
            ? 150
            : isAlone()
                ? _aloneMs
                : 400;
    final settling = nowMs - _lastSeekAt < _settleMs;
    // Try once per change: some players can only land near a requested frame.
    if (driftMs.abs() > tolerance && !settling && _alignedFor != _timeline.revision) {
      _alignedFor = _timeline.revision;
      _seekTo(_timeline.positionMs, nowMs, compensate: false);
      health = SyncHealth.preparing;
      return;
    }
    final ready = !snapshot.buffering && !settling && driftMs.abs() < 2000;
    health = ready ? SyncHealth.synced : SyncHealth.preparing;
    if (ready &&
        _timeline.state == TimelineState.waiting &&
        _timeline.waitingFor.contains(userId) &&
        _readySentFor != _timeline.revision) {
      _readySentFor = _timeline.revision;
      _tell(stalled: false);
    }
  }

  void _follow(PlayerSnapshot snapshot, double nowMs) {
    _setPlaying(true, snapshot, nowMs);
    // Allow for the time since the player last spoke.
    final sinceReport = snapshot.playing && !snapshot.buffering
        ? (nowMs - _snapshotAt).clamp(0, 1000) * _rate
        : 0.0;
    driftMs = snapshot.positionMs + sinceReport - _target(nowMs);

    // An advert looks like a player that says it is playing while its position
    // stands still, so progress matters more than the reported state.
    final frozenFor = nowMs - _lastAdvanceAt;
    if (frozenFor > _stallAfterMs) {
      health = SyncHealth.stalled;
      final past = _startedAt + _startupGraceMs;
      if (!_stalled && nowMs > past && nowMs - _lastSeekAt > _startupGraceMs) {
        _stalled = true;
        _tell(stalled: true);
      }
      return;
    }
    if (_stalled) {
      _stalled = false;
      _tell(stalled: false);
    }
    if (snapshot.buffering || !snapshot.playing) {
      health = _busy(nowMs);
      return;
    }
    _correct(nowMs);
  }

  void _tell({required bool stalled}) {
    _announced = true;
    onStatus(stalled: stalled);
  }

  /// Someone who joins a film already going is waited for by nobody, but the
  /// others should still see that they are watching.
  void _announce() {
    if (_announced ||
        health != SyncHealth.synced ||
        _timeline.state == TimelineState.waiting) {
      return;
    }
    _tell(stalled: false);
  }

  void _correct(double nowMs) {
    final sinceSeek = nowMs - _lastSeekAt;
    if (sinceSeek < _settleMs) {
      health = tuning.smooth ? SyncHealth.synced : _busy(nowMs);
      return;
    }
    if (_measureSeek) {
      // Learn how late seeks land here, and aim ahead by that much next time.
      _measureSeek = false;
      _seekLagMs = (_seekLagMs - driftMs * (_lagKnown ? 0.7 : 1)).clamp(0, 3000);
      _lagKnown = true;
    }
    final size = driftMs.abs();
    final cooledDown = sinceSeek >= tuning.seekCooldownMs;
    final far = size > tuning.seekMs;
    // Services land on the nearest frame they can, up to a few seconds from the
    // one asked for. Everyone lands alike, so the room moves there instead.
    // Said once per skip: if the room disagrees, this player follows it.
    final landed = tuning.smooth &&
        _landedFor != _timeline.revision &&
        _timeline.cause == 'seek' &&
        _timeline.by == userId &&
        size > tuning.ignoreMs &&
        size < _landingMs;
    if (onAnchor != null && (landed || (isAlone() && size > _aloneMs))) {
      if (nowMs - _lastAnchorAt > _confirmMs) {
        _lastAnchorAt = nowMs;
        _landedFor = _timeline.revision;
        onAnchor!(_target(nowMs) + driftMs);
      }
      health = SyncHealth.synced;
      return;
    }
    // Nobody to be in step with, so a jump would only interrupt the film.
    if (isAlone() && size <= _aloneMs) {
      _setRate(_timeline.rate, nowMs);
      health = SyncHealth.synced;
      return;
    }
    // Players start late by up to half a second. Closing that by speed alone
    // takes too long, so jump while the picture has only just begun to move.
    final fresh = nowMs - _startedAt < _freshMs && size > tuning.freshSeekMs;
    if ((far && cooledDown) || ((far || fresh) && _jumpsLeft > 0)) {
      if (!far || !cooledDown) _jumpsLeft--;
      _seekTo(_target(nowMs), nowMs);
      health = _busy(nowMs);
      return;
    }
    final correcting = _rate != _timeline.rate;
    // Start late, finish close: avoids flicking between speeds.
    final needed = correcting ? size > tuning.ignoreMs / 3 : size > tuning.ignoreMs;
    final most = tuning.smooth && size > 600 ? 0.1 : 0.05;
    final double nudge;
    if (!needed) {
      nudge = 0;
    } else if (tuning.rateStep > 0.01) {
      final steps = size > 1000 ? 3 : size > 500 ? 2 : 1;
      nudge = steps * tuning.rateStep * (driftMs > 0 ? -1 : 1);
    } else {
      nudge = (-driftMs / 4000).clamp(-most, most);
    }
    // Whole percents, so a shrinking gap does not cause a stream of commands.
    final stepped = (nudge * 100).roundToDouble() / 100;
    final floor = needed && stepped == 0 ? (driftMs > 0 ? -0.01 : 0.01) : stepped;
    final wanted = _timeline.rate * (1 + floor);
    // At other speeds than normal, still only ask for steps the player has.
    final step = tuning.rateStep > 0.01 ? tuning.rateStep : 0.001;
    final steps = (wanted / step).round();
    _setRate((steps * step * 1000).roundToDouble() / 1000, nowMs);
    final close = tuning.smooth ? _aloneMs : tuning.reloads ? 1000 : 500;
    health = size <= close ? SyncHealth.synced : _busy(nowMs);
  }

  /// Right after someone moved or started the film, loading is expected.
  SyncHealth _busy(double nowMs) => nowMs - _startedAt < _changeMs
      ? SyncHealth.preparing
      : SyncHealth.correcting;

  void _setPlaying(bool playing, PlayerSnapshot snapshot, double nowMs) {
    final wrong = snapshot.playing != playing && !snapshot.buffering;
    // Repeat a command the player ignored, but give it time to take effect.
    if (_wantPlaying == playing && !(wrong && nowMs - _lastCommandAt > _settleMs)) {
      return;
    }
    _wantPlaying = playing;
    _obeyed = false;
    _lastCommandAt = nowMs;
    if (playing) {
      _lastAdvanceAt = nowMs;
      player.play();
    } else {
      player.pause();
    }
  }

  void _setRate(double rate, double nowMs) {
    if ((rate - _rate).abs() < 0.001) return;
    _rate = rate;
    player.setRate(rate);
  }

  void _seekTo(double positionMs, double nowMs, {bool compensate = true}) {
    _lastSeekAt = nowMs;
    _lastCommandAt = nowMs;
    _lastAdvanceAt = nowMs;
    final early = compensate && !tuning.smooth;
    _measureSeek = early;
    player.seek(positionMs + (early ? _seekLagMs : 0));
  }
}
