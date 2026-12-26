/// Estimates server time from request/response samples.
///
/// Local times must come from a monotonic source such as [Stopwatch], so that
/// changing the device clock mid-film cannot move the video.
class ServerClock {
  static const _maxSamples = 8;

  final List<({double offset, double roundTrip})> _samples = [];
  bool _outdated = false;

  bool get isReady => _samples.isNotEmpty;

  /// The sample with the shortest round trip has the least room for error.
  double get _offset => _samples
      .reduce((a, b) => a.roundTrip <= b.roundTrip ? a : b)
      .offset;

  double? get roundTripMs => _samples.isEmpty
      ? null
      : _samples.map((s) => s.roundTrip).reduce((a, b) => a < b ? a : b);

  void addSample({
    required double sentMs,
    required double serverMs,
    required double receivedMs,
  }) {
    final roundTrip = receivedMs - sentMs;
    if (roundTrip < 0) return;
    if (_outdated) _samples.clear();
    _outdated = false;
    _samples.add((
      offset: serverMs - (sentMs + roundTrip / 2),
      roundTrip: roundTrip,
    ));
    if (_samples.length > _maxSamples) _samples.removeAt(0);
  }

  double serverNow(double localMs) => localMs + (isReady ? _offset : 0);

  /// For after a sleep, when a phone's monotonic time stands still. What is
  /// known stays in use until the first new measurement replaces it.
  void renew() => _outdated = true;

  void reset() => _samples.clear();
}
