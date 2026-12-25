enum TimelineState { idle, playing, paused, waiting }

/// What the room says should be on screen. Mirrors the server's `Timeline`.
class Timeline {
  const Timeline({
    required this.revision,
    required this.state,
    required this.positionMs,
    required this.rate,
    required this.atServerMs,
    this.waitingFor = const [],
    this.by,
    this.cause = 'none',
  });

  factory Timeline.fromJson(Map<String, dynamic> json) => Timeline(
        revision: json['revision'] as int,
        state: TimelineState.values.byName(json['state'] as String),
        positionMs: (json['positionMs'] as num).toDouble(),
        rate: (json['rate'] as num).toDouble(),
        atServerMs: (json['atServerMs'] as num).toDouble(),
        waitingFor: (json['waitingFor'] as List).cast<String>(),
        by: json['by'] as String?,
        cause: json['cause'] as String,
      );

  static const idle = Timeline(
    revision: -1,
    state: TimelineState.idle,
    positionMs: 0,
    rate: 1,
    atServerMs: 0,
  );

  final int revision;
  final TimelineState state;
  final double positionMs;
  final double rate;

  /// Server time at which [positionMs] is correct. May be in the near future.
  final double atServerMs;
  final List<String> waitingFor;
  final String? by;
  final String cause;

  double positionAt(double serverNowMs) {
    if (state != TimelineState.playing) return positionMs;
    final elapsed = serverNowMs - atServerMs;
    return positionMs + (elapsed > 0 ? elapsed * rate : 0);
  }

  bool hasStarted(double serverNowMs) =>
      state == TimelineState.playing && serverNowMs >= atServerMs;
}
