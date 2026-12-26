import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:watchparty/call/call_controller.dart';
import 'package:watchparty/room/api.dart';
import 'package:watchparty/room/models.dart';
import 'package:watchparty/room/room_connection.dart';
import 'package:watchparty/room/room_controller.dart';
import 'package:watchparty/sync/clock.dart';
import 'package:watchparty/ui/platform.dart';

/// A room server that can lose its connections.
class FakeServer {
  FakeServer._(this._http) {
    _http.listen((request) async {
      if (refuse) {
        request.response.statusCode = 503;
        return request.response.close();
      }
      if (!WebSocketTransformer.isUpgradeRequest(request)) {
        request.response.write(jsonEncode({
          'room': {'id': 'room', 'name': 'Room'},
          'ticket': 'again',
        }));
        return request.response.close();
      }
      final socket = _socket = await WebSocketTransformer.upgrade(request);
      socket
        ..listen(_receive)
        ..add(jsonEncode(_welcome));
    });
  }

  static Future<FakeServer> start() async =>
      FakeServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _http;
  WebSocket? _socket;
  bool refuse = false;

  /// Takes messages in without ever answering, like a dead link.
  bool silent = false;
  int busyFor = 0;
  final List<String> received = [];
  final Set<String> _seen = {};

  Uri get address => Uri.parse('http://127.0.0.1:${_http.port}');

  void _receive(dynamic raw) {
    if (raw == 'ping' || silent) return;
    final message = jsonDecode(raw as String) as Map<String, dynamic>;
    if (message['t'] != 'chat.send') return;
    final id = message['id'] as String;
    if (busyFor > 0) {
      busyFor--;
      return _socket!.add(jsonEncode({'t': 'reject', 'id': id, 'code': 'rate_limited'}));
    }
    if (_seen.add(id)) received.add(message['text'] as String);
    _socket!.add(jsonEncode({'t': 'ack', 'id': id}));
  }

  Future<void> cut() async => _socket?.close();
  Future<void> stop() => _http.close(force: true);

  static const _welcome = {
    't': 'welcome',
    'you': 'ann',
    'room': {'id': 'room', 'name': 'Room'},
    'hostId': 'ann',
    'crowned': <String>[],
    'settings': {'control': 'host', 'waitForAll': true, 'locked': false},
    'current': null,
    'timeline': {
      'revision': 1,
      'state': 'paused',
      'positionMs': 0,
      'rate': 1,
      'atServerMs': 0,
      'waitingFor': <String>[],
      'by': null,
      'cause': 'load',
    },
    'queue': <Object>[],
    'members': [
      {'userId': 'ann', 'name': 'Ann', 'playback': 'ready'},
    ],
    'chat': <Object>[],
    'invite': {'secret': 'abcdefghijklmnopqrstuv', 'code': 'ABCD2345'},
  };
}

Future<void> until(bool Function() done, {int seconds = 6}) async {
  final watch = Stopwatch()..start();
  while (!done()) {
    if (watch.elapsed.inSeconds >= seconds) fail('waited too long');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  late FakeServer server;
  late RoomController room;

  setUp(() async {
    server = await FakeServer.start();
    room = RoomController(
      api: Api(server.address),
      entry: const RoomEntry(id: 'room', name: 'Room', ticket: 'first'),
      createPlayer: (_) => null,
    );
    await until(() => room.link == LinkState.online);
  });

  tearDown(() async {
    room.dispose();
    await server.stop();
  });

  test('messages written while offline arrive once, in order', () async {
    room.sendChat('before');
    await until(() => server.received.length == 1);
    server.refuse = true;
    await server.cut();
    await until(() => room.link == LinkState.reconnecting);
    room
      ..sendChat('one')
      ..sendChat('two');
    expect(room.waitingMessages, 2);
    server.refuse = false;
    await until(() => server.received.length == 3);
    expect(server.received, ['before', 'one', 'two']);
    await until(() => room.waitingMessages == 0 && room.link == LinkState.online);
    await server.cut();
    await until(() => room.link == LinkState.reconnecting);
    await until(() => room.link == LinkState.online);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(server.received, hasLength(3), reason: 'nothing is sent twice');
  });

  test('a message is tried again when the room is too busy', () async {
    server.busyFor = 1;
    room.sendChat('patient');
    await until(() => server.received.isNotEmpty);
    expect(server.received, ['patient']);
  });

  test('a press while offline says so instead of being lost', () async {
    server.refuse = true;
    await server.cut();
    await until(() => room.link == LinkState.reconnecting);
    final notice = room.notices.first;
    room.watchNow(const MediaItem(
      provider: MediaProvider.youtube,
      ref: 'M7lc1UVf-VE',
      title: 'Film',
    ));
    expect(await notice, contains('offline'));
  });

  test('a link that died while the app was away is replaced', () async {
    server.silent = true;
    room.connection.wake();
    await until(() => room.link == LinkState.reconnecting, seconds: 8);
    server.silent = false;
    await until(() => room.link == LinkState.online);
  });

  test('the clock is measured afresh after a sleep', () {
    final clock = ServerClock()
      ..addSample(sentMs: 0, serverMs: 1000, receivedMs: 2);
    expect(clock.serverNow(0), closeTo(1000, 2));
    // The phone's own time stood still for a minute.
    clock.renew();
    expect(clock.isReady, isTrue);
    clock.addSample(sentMs: 10, serverMs: 61010, receivedMs: 50);
    expect(clock.serverNow(0), closeTo(61000, 25));
  });

  test('leaving voice before it has connected is not an error', () async {
    final call = CallController(api: Api(server.address), roomId: 'room');
    final problems = <String>[];
    call.problems.listen(problems.add);
    final joining = call.join();
    expect(call.state, CallState.connecting);
    await call.leave();
    await joining;
    await Future<void>.delayed(Duration.zero);
    expect(call.state, CallState.off);
    expect(problems, isEmpty);
    call.dispose();
  });

  test('knows a newer version, and its own', () {
    expect(isNewer('0.1.3', than: '0.1.2'), isTrue);
    expect(isNewer('0.1.10', than: '0.1.9'), isTrue);
    expect(isNewer('0.1.2', than: '0.1.2'), isFalse);
    expect(isNewer('0.1.1', than: '0.2.0'), isFalse);
    expect(isNewer('soon', than: '0.1.2'), isFalse);
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains(RegExp('^version: ${RegExp.escape(appVersion)}\\+', multiLine: true)),
    );
  });
}
