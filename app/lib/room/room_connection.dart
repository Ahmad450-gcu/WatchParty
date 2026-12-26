import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../sync/clock.dart';
import 'api.dart';

enum LinkState { connecting, online, reconnecting, ended }

/// Why a room can no longer be used.
enum RoomEnd { left, replaced, removed, closed, notFound, signedOut }

final _stopwatch = Stopwatch()..start();

/// Local time that never jumps, for everything related to playback.
double monotonicMs() => _stopwatch.elapsedMicroseconds / 1000;

/// A room socket that keeps itself alive and in step with the server's clock.
class RoomConnection {
  RoomConnection({
    required this.api,
    required this.roomId,
    required this.onMessage,
    required this.onState,
    required this.onEnd,
  });

  static const _keepAlive = Duration(seconds: 20);
  static const _silenceLimitMs = 45000;

  final Api api;
  final String roomId;
  final void Function(Map<String, dynamic> message) onMessage;
  final void Function(LinkState state) onState;
  final void Function(RoomEnd reason) onEnd;
  final ServerClock clock = ServerClock();
  final _random = Random();

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _retry;
  Timer? _ping;
  Timer? _clockTimer;
  Timer? _wakeCheck;
  int _attempts = 0;
  int _nextId = 0;

  /// The server ignores a command id it has already seen from this person, so
  /// ids must never repeat, even after the app is closed and opened again.
  late final _session = List.generate(
    12,
    (_) => Random.secure().nextInt(36).toRadixString(36),
  ).join();
  double _lastHeard = 0;
  bool _finished = false;

  /// Bumped on every connection attempt so late results of old ones are ignored.
  int _generation = 0;

  Future<void> start(String ticket) => _open(ticket);

  Future<void> _open(String? ticket) async {
    if (_finished) return;
    final generation = ++_generation;
    onState(_attempts == 0 ? LinkState.connecting : LinkState.reconnecting);
    try {
      final pass = ticket ?? (await api.rejoin(roomId)).ticket;
      if (_finished || generation != _generation) return;
      final channel = WebSocketChannel.connect(api.socketUri(roomId, pass));
      _channel = channel;
      await channel.ready.timeout(const Duration(seconds: 12));
      if (_finished || generation != _generation) {
        unawaited(channel.sink.close());
        return;
      }
      _lastHeard = monotonicMs();
      clock.renew();
      _subscription = channel.stream.listen(
        _receive,
        onDone: () => _dropped(generation, channel.closeCode),
        onError: (_) => _dropped(generation, channel.closeCode),
        cancelOnError: true,
      );
      _ping = Timer.periodic(_keepAlive, (_) => _checkAlive(generation));
      _clockTimer =
          Timer.periodic(const Duration(minutes: 5), (_) => _measureClock(3));
      _measureClock(5);
    } on ApiException catch (error) {
      final end = switch (error.code) {
        'removed' => RoomEnd.removed,
        'not_found' => RoomEnd.notFound,
        'signed_out' || 'suspended' => RoomEnd.signedOut,
        _ => null,
      };
      end == null ? _dropped(generation, null) : _finish(end);
    } on Object {
      _dropped(generation, null);
    }
  }

  void _checkAlive(int generation) {
    if (monotonicMs() - _lastHeard > _silenceLimitMs) {
      _dropped(generation, null);
    } else {
      _channel?.sink.add('ping');
    }
  }

  Future<void> _measureClock(int samples) async {
    final generation = _generation;
    for (var i = 0; i < samples; i++) {
      if (generation != _generation || _finished) return;
      _write({'t': 'clock', 'c': monotonicMs()});
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
  }

  void _receive(dynamic raw) {
    final now = monotonicMs();
    _lastHeard = now;
    if (raw is! String || raw == 'pong') return;
    final message = jsonDecode(raw) as Map<String, dynamic>;
    switch (message['t']) {
      case 'clock':
        clock.addSample(
          sentMs: (message['c'] as num).toDouble(),
          serverMs: (message['s'] as num).toDouble(),
          receivedMs: now,
        );
        return;
      case 'welcome':
        _attempts = 0;
        onMessage(message);
        onState(LinkState.online);
        return;
    }
    onMessage(message);
  }

  void _dropped(int generation, int? closeCode) {
    if (_finished || generation != _generation) return;
    switch (closeCode) {
      case 4001:
        return _finish(RoomEnd.replaced);
      case 4003:
        return _finish(RoomEnd.removed);
      case 4004:
        return _finish(RoomEnd.closed);
    }
    _tearDown();
    _attempts++;
    onState(LinkState.reconnecting);
    // Quick first retry, then back off. Random spread avoids a stampede
    // when a server restart drops everyone at once.
    final base = min(10000, 300 * pow(2, min(_attempts, 6) - 1)).toInt();
    _retry = Timer(
      Duration(milliseconds: base + _random.nextInt(base ~/ 2 + 1)),
      () => _open(null),
    );
  }

  /// Skips the wait, for when the device reports it is back online.
  void retryNow() {
    if (_retry?.isActive ?? false) {
      _retry!.cancel();
      _open(null);
    }
  }

  /// For when the app is looked at again. The connection may have died, and the
  /// clock may have stood still, without anything having said so.
  void wake() {
    if (_retry?.isActive ?? false) return retryNow();
    if (_finished || _subscription == null) return;
    final generation = _generation;
    final asked = monotonicMs();
    clock.renew();
    _channel?.sink.add('ping');
    unawaited(_measureClock(5));
    _wakeCheck?.cancel();
    _wakeCheck = Timer(const Duration(seconds: 5), () {
      if (_lastHeard < asked) _dropped(generation, null);
    });
  }

  /// For when the room stopped answering although the link looks fine.
  void restart() => _dropped(_generation, null);

  void _tearDown() {
    _retry?.cancel();
    _ping?.cancel();
    _clockTimer?.cancel();
    _wakeCheck?.cancel();
    _subscription?.cancel();
    _subscription = null;
    unawaited(_channel?.sink.close().catchError((_) {}));
    _channel = null;
  }

  void _finish(RoomEnd reason) {
    if (_finished) return;
    _finished = true;
    _tearDown();
    onState(LinkState.ended);
    onEnd(reason);
  }

  void _write(Map<String, dynamic> message) =>
      _channel?.sink.add(jsonEncode(message));

  /// Sends a command and returns its id, which a rejection will quote.
  String send(String type, [Map<String, dynamic> fields = const {}]) {
    final id = newId();
    repeat(id, type, fields);
    return id;
  }

  String newId() => '$_session-${_nextId++}';

  /// Sends a command again under the same id. The room carries it out once.
  void repeat(String id, String type, Map<String, dynamic> fields) =>
      _write({'t': type, 'id': id, ...fields});

  void leave() {
    _write({'t': 'leave'});
    _finish(RoomEnd.left);
  }
}
