/// Turns a microphone or camera on and off, one step at a time.
///
/// Starting a device can take seconds. Presses made meanwhile are remembered,
/// and the last one always wins, so nobody stays live after pressing "off".
class DeviceSwitch {
  DeviceSwitch(this._apply, {required this.onChanged, required this.onFailed});

  final Future<void> Function(bool on) _apply;
  final void Function() onChanged;
  final void Function() onFailed;

  bool _wanted = false;
  bool _active = false;
  bool _busy = false;
  int _use = 0;

  /// Whether the device is on, or about to be.
  bool get on => _wanted || _active;
  bool get busy => _busy;

  Future<void> set(bool on) async {
    _wanted = on;
    onChanged();
    if (_busy) return;
    _busy = true;
    final use = _use;
    try {
      while (_wanted != _active) {
        final next = _wanted;
        await _apply(next);
        if (use != _use) return;
        _active = next;
      }
    } on Object {
      if (use != _use) return;
      _wanted = _active;
      onFailed();
    } finally {
      if (use == _use) {
        _busy = false;
        onChanged();
      }
    }
  }

  /// The call has ended, which switches the device off by itself.
  void reset() {
    _use++;
    _wanted = _active = _busy = false;
  }
}
