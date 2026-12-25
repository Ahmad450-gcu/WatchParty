import 'dart:async';

import 'package:flutter/foundation.dart';

import '../players/party_player.dart';
import '../sync/sync_engine.dart';
import '../sync/timeline.dart';
import 'api.dart';
import 'media_link.dart';
import 'models.dart';
import 'room_connection.dart';

/// Makes a player for an item, or returns null when this device is missing
/// something, such as the person's own copy of a file.
typedef PlayerFactory = PartyPlayer? Function(MediaItem item);

/// A reaction to the film, shown for a moment.
typedef Cheer = ({String emoji, String name});

/// The reactions a room can send. The server accepts only these.
const cheerEmoji = ['😂', '❤️', '😮', '😢', '👏', '🔥'];

/// One joined room: its state, its player, and everything a person can do.
class RoomController extends ChangeNotifier {
  RoomController({
    required this.api,
    required RoomEntry entry,
    required this.createPlayer,
    this.blocked = const {},
  }) : roomName = entry.name {
    connection = RoomConnection(
      api: api,
      roomId: entry.id,
      onMessage: _onMessage,
      onState: (state) {
        link = state;
        notifyListeners();
      },
      onEnd: (reason) {
        end = reason;
        _dropPlayer();
        notifyListeners();
      },
    );
    unawaited(connection.start(entry.ticket));
    _ticker = Timer.periodic(
      const Duration(milliseconds: 100),
      (_) => _suspended ? null : _engine?.tick(monotonicMs()),
    );
  }

  static const _chatLimit = 500;

  final Api api;
  final String roomName;
  final PlayerFactory createPlayer;
  late final RoomConnection connection;
  late final Timer _ticker;

  RoomSnapshot? room;
  LinkState link = LinkState.connecting;
  RoomEnd? end;
  Set<String> blocked;
  int unread = 0;
  bool chatVisible = true;

  PartyPlayer? player;
  SyncEngine? _engine;
  String? _playerItemId;
  MediaProvider? _playerProvider;

  /// Seek delay learned per kind of player, kept from one video to the next.
  final Map<MediaProvider, double> _seekLag = {};
  final List<StreamSubscription<dynamic>> _playerSubscriptions = [];

  /// The local position, updated several times a second. Separate from this
  /// object so that a moving clock does not rebuild the whole screen.
  /// Where the film is, for showing. Changes once a second while it plays,
  /// because every redraw of our window costs the film a frame.
  final positionMs = ValueNotifier<double>(0);

  /// Where the film is, to the last report.
  double _exactMs = 0;
  final health = ValueNotifier<SyncHealth>(SyncHealth.idle);

  /// Short messages worth showing once, such as a refused command.
  final _notices = StreamController<String>.broadcast();
  Stream<String> get notices => _notices.stream;

  final _cheers = StreamController<Cheer>.broadcast();
  Stream<Cheer> get cheers => _cheers.stream;

  /// Names of friends who are writing something right now.
  Iterable<String> get typing => [
        for (final id in _typing.keys)
          if (!blocked.contains(id)) ?room?.member(id)?.name,
      ];
  final Map<String, Timer> _typing = {};
  double _saidTyping = double.negativeInfinity;

  /// Address of someone's profile picture, if they have one.
  String? pictureOf(String userId) => blocked.contains(userId)
      ? null
      : api.pictureUrl(room?.member(userId)?.picture);

  double get driftMs => _engine?.driftMs ?? 0;
  /// A website this person has not agreed to open yet.
  bool get asksToOpenSite =>
      room?.current?.provider == MediaProvider.web && player == null;
  bool get missingFile =>
      room?.current?.provider == MediaProvider.file && player == null;

  List<ChatMessage> get visibleChat {
    final messages = [
      for (final m in room?.chat ?? const <ChatMessage>[])
        if (!blocked.contains(m.userId)) m,
    ];
    for (final event in _events) {
      if (blocked.contains(event.userId)) continue;
      final after = messages.lastIndexWhere((m) => !m.at.isAfter(event.at));
      messages.insert(after + 1, event);
    }
    return messages;
  }

  /// Arrivals and departures seen since this person joined.
  final List<ChatMessage> _events = [];

  /// People who just disappeared. A phone that changes network comes back
  /// within moments, and nobody needs to read about that.
  final Map<String, Timer> _away = {};
  static const _awayFor = Duration(seconds: 6);
  static const _backWithin = Duration(minutes: 2);

  void _noteComings(RoomSnapshot before, RoomSnapshot now) {
    for (final member in now.members) {
      if (member.userId == now.me || before.member(member.userId) != null) continue;
      final away = _away.remove(member.userId)?..cancel();
      if (away != null) continue;
      // A phone that was locked for a minute: take back "left" rather than
      // filling the chat with comings and goings.
      final left = _events.lastIndexWhere((e) => e.userId == member.userId);
      if (left >= 0 &&
          _events[left].text.endsWith(' left') &&
          _events[left].at.add(_backWithin).isAfter(_now())) {
        _events.removeAt(left);
      } else {
        _note('${member.name} joined', member.userId);
      }
    }
    for (final member in before.members) {
      if (member.userId == now.me || now.member(member.userId) != null) continue;
      _away[member.userId]?.cancel();
      _away[member.userId] = Timer(_awayFor, () {
        _away.remove(member.userId);
        _note('${member.name} left', member.userId);
        notifyListeners();
      });
    }
  }

  /// The server's clock, so that events fall in the right place among messages.
  DateTime _now() {
    final clock = connection.clock;
    return clock.isReady
        ? DateTime.fromMillisecondsSinceEpoch(clock.serverNow(monotonicMs()).round())
        : DateTime.now();
  }

  void _note(String text, String userId) {
    if (blocked.contains(userId)) return;
    _events.add(ChatMessage.event(text, userId: userId, at: _now()));
    if (_events.length > 50) _events.removeAt(0);
    if (!chatVisible) _notices.add(text);
  }

  // ---- Messages from the server ----

  void _onMessage(Map<String, dynamic> message) {
    if (const {'timeline', 'ack', 'reject', 'welcome'}.contains(message['t'])) {
      _answered();
    }
    final current = room;
    if (message['t'] == 'welcome') {
      room = RoomSnapshot.fromWelcome(message);
      if (current != null) _noteComings(current, room!);
      // Revisions restart from the server's view after a reconnection.
      _engine?.reset();
      _syncPlayer();
      _sendWaiting();
      notifyListeners();
      return;
    }
    if (message['t'] == 'ack') {
      if (_waiting.remove(message['id']) != null) {
        _sendWaiting();
        notifyListeners();
      }
      return;
    }
    if (message['t'] == 'reject' && _waiting.containsKey(message['id'])) {
      if (message['code'] == 'rate_limited') {
        // Many were written during a break. The rest follow.
        _sendLater ??= Timer(const Duration(seconds: 2), _sendWaiting);
        return;
      }
      _waiting.remove(message['id']);
      _sendWaiting();
    }
    if (current == null) return;

    switch (message['t']) {
      case 'timeline':
        _askedPlaying = null;
        final timeline =
            Timeline.fromJson(message['timeline'] as Map<String, dynamic>);
        room = current.copyWith(
          timeline: timeline,
          current: message.containsKey('current')
              ? () => RoomSnapshot.parseItem(message['current'])
              : null,
        );
        _syncPlayer();
      case 'members':
        room = current.copyWith(
          members: RoomSnapshot.parseMembers(message['members']),
          hostId: message['hostId'] as String,
          crowned: RoomSnapshot.parseCrowned(message),
        );
        _announceCrown(current, room!);
        _noteComings(current, room!);
      case 'queue':
        room = current.copyWith(queue: RoomSnapshot.parseItems(message['queue']));
      case 'settings':
        room = current.copyWith(
          settings: RoomSettings.fromJson(
            message['settings'] as Map<String, dynamic>,
          ),
        );
      case 'invite':
        room = current.copyWith(
          invite: Invite.fromJson(message['invite'] as Map<String, dynamic>),
        );
      case 'chat':
        final chat =
            ChatMessage.fromJson(message['message'] as Map<String, dynamic>);
        final all = [...current.chat, chat];
        room = current.copyWith(
          chat: all.length > _chatLimit
              ? all.sublist(all.length - _chatLimit)
              : all,
        );
        _typing.remove(chat.userId)?.cancel();
        if (!chatVisible &&
            chat.userId != current.me &&
            !blocked.contains(chat.userId)) {
          unread++;
        }
      case 'typing':
        final who = message['userId'] as String;
        _typing.remove(who)?.cancel();
        _typing[who] = Timer(const Duration(seconds: 5), () {
          _typing.remove(who);
          notifyListeners();
        });
      case 'cheer':
        final from = current.member(message['userId'] as String);
        if (from == null || blocked.contains(from.userId)) return;
        _cheers.add((emoji: message['emoji'] as String, name: from.name));
        return;
      case 'chat.deleted':
        room = current.copyWith(chat: [
          for (final m in current.chat)
            if (m.id != message['messageId']) m,
        ]);
      case 'chat.reactions':
        room = current.copyWith(chat: [
          for (final m in current.chat)
            m.id == message['messageId']
                ? m.withReactions(ChatMessage.parseReactions(message['reactions']))
                : m,
        ]);
      case 'reject':
        _askedPlaying = null;
        _engine?.giveUp();
        final text = _explain(message['code'] as String);
        if (text != null) _notices.add(text);
      default:
        return;
    }
    notifyListeners();
  }

  void _announceCrown(RoomSnapshot before, RoomSnapshot now) {
    if (now.isHost && !before.isHost) {
      _notices.add("You're the host now.");
    } else if (now.canControl && !before.canControl) {
      _notices.add('${now.hostName} gave you a crown. You can control the film now.');
    } else if (!now.canControl && before.canControl) {
      _notices.add('${now.hostName} has the controls now.');
    }
  }

  /// Says why nothing happened when someone without a crown presses play.
  void explainNoControl() {
    final state = room;
    if (state == null || state.canControl) return;
    _notices.add('You need a crown to control the film. ${_whoToAsk(state)}');
  }

  static String _whoToAsk(RoomSnapshot state) => state.member(state.hostId) == null
      ? 'The host is away right now.'
      : 'Ask ${state.hostName} for one.';

  /// Null when the situation resolves itself and needs no words.
  static String? _explain(String code) => switch (code) {
        'not_allowed' => 'You need a crown to do that in this room.',
        'queue_full' => 'The queue is full.',
        'rate_limited' => 'Too fast. Wait a moment and try again.',
        'invalid' => "That can't be used here.",
        _ => null,
      };

  // ---- The player ----

  void _syncPlayer() {
    final now = monotonicMs();
    final item = room!.current;
    if (item?.id != _playerItemId) {
      _dropPlayer();
      _playerItemId = item?.id;
      if (item != null) _attach(item);
    }
    _engine?.onTimeline(room!.timeline, now);
  }

  void _attach(MediaItem item) {
    final next = createPlayer(item);
    player = next;
    if (next == null) return;
    next.onPressed = () => onFilmPressed?.call();
    _playerProvider = item.provider;
    health.value = SyncHealth.preparing;

    final engine = _engine = SyncEngine(
      userId: room!.me,
      clock: connection.clock,
      player: next,
      tuning: next.tuning,
      onStatus: ({required stalled}) => _status(stalled ? 'stalled' : 'ready'),
      onIntent: _onIntent,
      takesIntents: () => next.interactive,
      isAlone: () => (room?.members.length ?? 1) < 2,
      onAnchor: (position) => connection.send('anchor', {
        'itemId': item.id,
        'positionMs': position < 0 ? 0 : position,
      }),
      seekLagMs: _seekLag[item.provider],
    );
    _playerSubscriptions
      ..add(next.snapshots.listen((snapshot) {
        if (_suspended) return;
        engine.onSnapshot(snapshot, monotonicMs());
        if (snapshot.loaded) _showPosition(snapshot.positionMs);
        health.value = engine.health;
      }))
      ..add(next.ended.listen(
        (_) => connection.send('ended', {'itemId': item.id}),
      ));
    next.problem.addListener(() {
      final problem = next.problem.value;
      if (problem != null) _status('failed', reason: problem.message);
      notifyListeners();
    });
    next.needsAttention.addListener(notifyListeners);
    next.siteControls.addListener(notifyListeners);
    next.name.addListener(notifyListeners);
    next.movedOn.addListener(() => _onMovedOn(next.movedOn.value));
    final start =
        room!.timeline.positionAt(connection.clock.serverNow(monotonicMs()));
    unawaited(
      next.load(item, startMs: connection.clock.isReady ? start : 0).then(
        (_) {},
        onError: (_) => next.problem.value ??= PlayerProblem.other,
      ),
    );
  }

  void _dropPlayer() {
    _seekSoon?.cancel();
    _aim = null;
    for (final s in _playerSubscriptions) {
      s.cancel();
    }
    _playerSubscriptions.clear();
    final learned = _engine?.seekLagMs;
    if (learned != null && _playerProvider != null) {
      _seekLag[_playerProvider!] = learned;
    }
    player?.dispose();
    player = null;
    _engine = null;
    _playerItemId = null;
    positionMs.value = _exactMs = 0;
    health.value = SyncHealth.idle;
  }

  /// Called when someone presses on a film that takes its own clicks.
  VoidCallback? onFilmPressed;

  bool _suspended = false;

  /// Stops this device's player while the app is out of sight, without touching
  /// the room. Afterwards it catches up with wherever everyone else is.
  void setSuspended(bool suspended) {
    if (_suspended == suspended) return;
    _suspended = suspended;
    if (suspended) {
      player?.pause();
    } else {
      _engine?.reset();
      if (room != null) _syncPlayer();
    }
  }

  /// Tries again after a failure, or once a missing file has been chosen.
  void reloadPlayer() {
    if (room?.current == null) return;
    _dropPlayer();
    _syncPlayer();
    notifyListeners();
  }

  void _status(String state, {String? reason}) {
    final item = room?.current;
    if (item == null) return;
    final duration = player?.durationMs.value ?? 0;
    connection.send('status', {
      'itemId': item.id,
      'state': state,
      'reason': ?reason,
      if (duration > 0) 'durationMs': duration,
    });
  }

  /// The page went to another title. When the service did so by itself, only
  /// the host takes the room along, so that everyone changes once.
  void _onMovedOn(MovedOn? event) {
    final state = room;
    if (event == null || state == null) return;
    if (event.chosen ? !state.canControl : !state.isHost) {
      if (event.chosen) {
        explainNoControl();
        player?.openTitle?.call();
      }
      return;
    }
    if (!event.chosen && state.queue.isNotEmpty) return skip();
    final next = parseMediaLink('${event.address}');
    if (next != null && next.provider == state.current?.provider) watchNow(next);
  }

  // ---- Where the film is, as shown ----

  /// Where the person asked to go, shown until the player gets there.
  double? _aim;
  double _aimAt = double.negativeInfinity;
  Timer? _seekSoon;

  void _showPosition(double reported) {
    final aim = _aim;
    if (aim != null &&
        (_seekSoon?.isActive ?? false ||
            monotonicMs() - _aimAt < 3000 && (reported - aim).abs() > 1500)) {
      return;
    }
    _aim = null;
    _exactMs = reported;
    final shown = positionMs.value;
    if (reported ~/ 1000 != shown ~/ 1000 || !playing) positionMs.value = reported;
  }

  void _onIntent(PlayerIntent intent) {
    if (!(room?.canControl ?? false)) {
      // Put the picture back where the room is.
      explainNoControl();
      _engine?.forceResync(monotonicMs());
      return;
    }
    switch (intent.kind) {
      case IntentKind.play:
        play();
      case IntentKind.pause:
        pause();
      case IntentKind.seek:
        // Moving a finished film means watching it again: the player's own
        // replay button shows up here as a jump to the start.
        final replay = room!.timeline.cause == 'ended';
        if (!replay || intent.positionMs > 2000) seek(intent.positionMs);
        if (replay) play();
    }
  }

  // ---- Things a person can do ----

  void _onItem(String type, [Map<String, dynamic> fields = const {}]) {
    final item = room?.current;
    if (item != null) connection.send(type, {'itemId': item.id, ...fields});
  }

  /// What the person last asked for, until the room confirms it.
  bool? _askedPlaying;
  Timer? _answer;

  /// Whether the film is playing, as shown on the button.
  bool get playing =>
      _askedPlaying ?? room?.timeline.state == TimelineState.playing;

  /// Sends a playback command and notices when nobody answers.
  void _ask(String type, [Map<String, dynamic> fields = const {}]) {
    if (!_online) return;
    _onItem(type, fields);
    _answer ??= Timer(const Duration(seconds: 3), () {
      _answer = null;
      _askedPlaying = null;
      _notices.add("The room isn't answering. Reconnecting…");
      connection.restart();
      notifyListeners();
    });
  }

  void _answered() {
    _answer?.cancel();
    _answer = null;
  }

  void _setPlaying(bool value) {
    _sendSeek();
    if (link == LinkState.online) {
      _askedPlaying = value;
      _engine?.anticipate(playing: value, nowMs: monotonicMs());
      notifyListeners();
    }
    value ? _ask('play') : _ask('pause', {'positionMs': _exactMs});
  }

  void play() => _setPlaying(true);
  void pause() => _setPlaying(false);
  void togglePlay() => playing ? pause() : play();

  void seek(double toMs) {
    _aimFor(toMs);
    _sendSeek(always: true);
  }

  /// The first press acts at once. More in quick succession add up to one
  /// further jump, because every jump makes everyone's player load again.
  void seekBy(double deltaMs) {
    final recent = monotonicMs() - _aimAt < 400;
    _aimFor(_exactMs + deltaMs);
    if (recent) {
      _seekSoon?.cancel();
      _seekSoon = Timer(const Duration(milliseconds: 250), _finishSeek);
    } else {
      _finishSeek();
    }
  }

  void _aimFor(double toMs) {
    final length = player?.durationMs.value ?? 0;
    final aim = toMs.clamp(0.0, length > 0 ? length : double.infinity);
    _aim = positionMs.value = _exactMs = aim;
    _aimAt = monotonicMs();
  }

  void _sendSeek({bool always = false}) {
    if (always || (_seekSoon?.isActive ?? false)) _finishSeek();
  }

  void _finishSeek() {
    _seekSoon?.cancel();
    final aim = _aim;
    if (aim == null) return;
    final now = _aimAt = monotonicMs();
    if (link == LinkState.online) _engine?.anticipate(seekMs: aim, nowMs: now);
    _ask('seek', {'positionMs': aim});
  }

  void toggleSiteControls() {
    final shown = player?.siteControls;
    if (shown?.value case final value?) shown!.value = !value;
  }

  double get rate => room?.timeline.rate ?? 1;
  void setRate(double rate) => _online ? _onItem('rate', {'rate': rate}) : null;
  void skip() => _online ? _onItem('skip') : null;
  void resync() => _engine?.forceResync(monotonicMs());

  /// Whether the room can be reached. Says so when it can't, so that a press is
  /// never simply lost.
  bool get _online {
    if (link == LinkState.online) return true;
    if (!_disposed) _notices.add("You're offline. Try again once you're reconnected.");
    return false;
  }

  void watchNow(MediaItem item) =>
      _online ? connection.send('load', {'item': item.toInput()}) : null;
  void addToQueue(MediaItem item) =>
      _online ? connection.send('queue.add', {'item': item.toInput()}) : null;
  void removeFromQueue(String itemId) =>
      connection.send('queue.remove', {'itemId': itemId});
  void moveInQueue(String itemId, int toIndex) =>
      connection.send('queue.move', {'itemId': itemId, 'toIndex': toIndex});

  void sendChat(String text, {String? replyTo}) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    _saidTyping = double.negativeInfinity;
    _say({'text': trimmed, 'replyTo': ?replyTo});
  }

  /// What was being written, kept while another tab is open.
  String draft = '';

  /// Chat messages the room has not confirmed, by command id. They go one at a
  /// time, so that they arrive in order. The first is sent again after a
  /// reconnection, and the room ignores it when it already has it.
  final Map<String, Map<String, dynamic>> _waiting = {};
  Timer? _sendLater;
  Timer? _confirm;

  /// How many messages wait for the connection to come back.
  int get waitingMessages => link == LinkState.online ? 0 : _waiting.length;

  void _say(Map<String, dynamic> message) {
    _waiting[connection.newId()] = message;
    if (_waiting.length == 1) _sendWaiting();
    if (link != LinkState.online) notifyListeners();
  }

  void _sendWaiting() {
    _sendLater?.cancel();
    _sendLater = null;
    _confirm?.cancel();
    _confirm = null;
    final next = _waiting.entries.firstOrNull;
    if (next == null || _disposed) return;
    connection.repeat(next.key, 'chat.send', next.value);
    _expectAnswer();
  }

  /// A link can be dead for a while before the device notices.
  void _expectAnswer() => _confirm ??= Timer(const Duration(seconds: 8), () {
        _confirm = null;
        if (_waiting.isNotEmpty && link == LinkState.online && _sendLater == null) {
          connection.restart();
        }
      });

  /// How many pictures and voice messages are on their way.
  int sendingMedia = 0;

  /// Lowers the film while someone records or listens to a voice message.
  final quieten = ValueNotifier<bool>(false);

  /// Uploads a file and then sends it. False when that did not work.
  Future<bool> sendMedia(
    Uint8List bytes, {
    String text = '',
    String? replyTo,
    int? width,
    int? height,
    int? durationMs,
    List<int>? levels,
  }) async {
    final state = room;
    if (state == null) return false;
    sendingMedia++;
    notifyListeners();
    try {
      final id = await api.sendMedia(state.roomId, bytes);
      if (_disposed) return false;
      _say({
        'text': text.trim(),
        'replyTo': ?replyTo,
        'media': {
          'id': id,
          'width': ?width,
          'height': ?height,
          'durationMs': ?durationMs,
          'levels': ?levels,
        },
      });
      return true;
    } on ApiException catch (e) {
      if (!_disposed) {
        _notices.add(switch (e.code) {
          'offline' => "That wasn't sent. Check your connection and try again.",
          'too_large' => 'That file is too big to send.',
          'rate_limited' => 'Too many at once. Wait a moment and try again.',
          'disabled' => 'Sending files is switched off right now.',
          _ => "That couldn't be sent.",
        });
      }
      return false;
    } finally {
      if (!_disposed) {
        sendingMedia--;
        notifyListeners();
      }
    }
  }

  bool _disposed = false;
  bool get isDisposed => _disposed;

  /// Tells the others at most every few seconds.
  void sayTyping() {
    if (link != LinkState.online || monotonicMs() - _saidTyping < 3000) return;
    _saidTyping = monotonicMs();
    connection.send('typing');
  }

  void cheer(String emoji) {
    if (link == LinkState.online) connection.send('cheer', {'emoji': emoji});
  }

  void deleteMessage(String id) =>
      connection.send('chat.delete', {'messageId': id});
  void react(String id, String emoji) =>
      connection.send('chat.react', {'messageId': id, 'emoji': emoji});

  void setChatVisible(bool visible) {
    chatVisible = visible;
    if (visible && unread > 0) {
      unread = 0;
      notifyListeners();
    }
  }

  void updateSettings({bool? hostOnly, bool? waitForAll, bool? locked}) =>
      connection.send('settings', {
        if (hostOnly != null) 'control': hostOnly ? 'host' : 'everyone',
        'waitForAll': ?waitForAll,
        'locked': ?locked,
      });

  void removeMember(String userId) =>
      connection.send('member.remove', {'userId': userId});
  void makeHost(String userId) =>
      connection.send('host.transfer', {'userId': userId});
  void setCrown(String userId, {required bool on}) =>
      connection.send('crown', {'userId': userId, 'on': on});
  void renewInvite() => connection.send('invite.rotate');

  Future<void> setBlocked(String userId, {required bool blocked}) async {
    await api.setBlocked(userId, blocked: blocked);
    if (_disposed) return;
    this.blocked = blocked
        ? {...this.blocked, userId}
        : this.blocked.difference({userId});
    notifyListeners();
  }

  String? get inviteLink => room == null
      ? null
      : api.inviteLink(room!.roomId, room!.invite.secret);

  void leave() => connection.leave();

  @override
  void dispose() {
    _disposed = true;
    _ticker.cancel();
    for (final t in _away.values) {
      t.cancel();
    }
    quieten.dispose();
    _sendLater?.cancel();
    _confirm?.cancel();
    _answered();
    if (end == null) connection.leave();
    _dropPlayer();
    positionMs.dispose();
    health.dispose();
    for (final t in _typing.values) {
      t.cancel();
    }
    unawaited(_cheers.close());
    unawaited(_notices.close());
    super.dispose();
  }
}
