import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

import '../room/api.dart';
import 'device_switch.dart';

enum CallState { off, connecting, on, reconnecting }

class CallMember {
  const CallMember({
    required this.userId,
    required this.muted,
    required this.speaking,
    this.video,
  });
  final String userId;
  final bool muted;
  final bool speaking;
  final lk.VideoTrack? video;
}

/// Voice and camera for one room. Entirely separate from playback: if this
/// fails, the film and the chat carry on.
class CallController extends ChangeNotifier {
  CallController({required this.api, required this.roomId});

  final Api api;
  final String roomId;

  lk.Room? _room;
  lk.EventsListener<lk.RoomEvent>? _events;
  CallState state = CallState.off;
  bool micOn = false;
  late final mic = DeviceSwitch(
    (on) async => _room?.localParticipant?.setMicrophoneEnabled(on),
    onChanged: _changed,
    onFailed: () {
      micOn = false;
      _tell(
        "Couldn't use the microphone. Check that it's connected and allowed.",
      );
    },
  );
  late final camera = DeviceSwitch(
    (on) async => _room?.localParticipant?.setCameraEnabled(on),
    onChanged: _changed,
    onFailed: () => _tell(
      "Couldn't use the camera. Check that it's connected and allowed.",
    ),
  );
  bool pushToTalk = false;
  bool _talkHeld = false;
  bool _disposed = false;

  /// Counts joins and departures, so an outdated join can tell it is one.
  int _attempt = 0;
  Set<String> _blocked = {};

  final _problems = StreamController<String>.broadcast();
  Stream<String> get problems => _problems.stream;

  /// True while anyone else is talking, so the film can be turned down.
  final othersSpeaking = ValueNotifier<bool>(false);

  bool get joined => state == CallState.on || state == CallState.reconnecting;

  /// Whether sound from this microphone is actually being sent.
  bool get live => joined && micOn && (!pushToTalk || _talkHeld);

  List<CallMember> get members {
    final room = _room;
    if (room == null || !joined) return const [];
    return [
      if (room.localParticipant case final me?) _member(me),
      for (final p in room.remoteParticipants.values)
        if (!_blocked.contains(p.identity)) _member(p),
    ];
  }

  CallMember _member(lk.Participant participant) {
    lk.VideoTrack? video;
    for (final publication in participant.videoTrackPublications) {
      final track = publication.track;
      if (track is lk.VideoTrack && !publication.muted) video = track;
    }
    return CallMember(
      userId: participant.identity,
      muted: !participant.isMicrophoneEnabled(),
      speaking: participant.isSpeaking,
      video: video,
    );
  }

  /// Joins with the microphone off, so nobody is heard by surprise.
  Future<void> join() async {
    if (state != CallState.off) return;
    state = CallState.connecting;
    notifyListeners();
    final attempt = ++_attempt;
    try {
      final access = await api.callAccess(roomId);
      if (attempt != _attempt) return;
      final room = lk.Room(
        roomOptions: const lk.RoomOptions(
          adaptiveStream: true,
          dynacast: true,
          defaultAudioCaptureOptions: lk.AudioCaptureOptions(
            echoCancellation: true,
            noiseSuppression: true,
            autoGainControl: true,
          ),
          defaultCameraCaptureOptions: lk.CameraCaptureOptions(
            params: lk.VideoParametersPresets.h360_169,
          ),
        ),
      );
      _room = room;
      room.addListener(_changed);
      _events = room.createListener()
        ..on<lk.RoomReconnectingEvent>((_) => _set(CallState.reconnecting))
        ..on<lk.RoomReconnectedEvent>((_) => _set(CallState.on))
        ..on<lk.TrackSubscribedEvent>((_) => _applyBlocked())
        ..on<lk.RoomDisconnectedEvent>((_) => _cutOff());
      await room
          .connect(access.url, access.token)
          .timeout(const Duration(seconds: 15));
      // Left again while it was still connecting.
      if (attempt != _attempt) return;
      _set(CallState.on);
    } on ApiException catch (error) {
      if (attempt != _attempt) return;
      await _end();
      _tell(
        error.code == 'disabled'
            ? "Voice isn't available right now."
            : "Couldn't join voice. Try again.",
      );
    } on Object catch (error) {
      debugPrint('Voice failed: $error');
      if (attempt != _attempt) return;
      await _end();
      _tell("Couldn't join voice. Try again.");
    }
  }

  Future<void> leave() => _end();

  /// The connection was lost for good, rather than left.
  void _cutOff() {
    if (!joined) return;
    unawaited(_end());
    _tell('Voice was disconnected. Join again when you like.');
  }

  Future<void> setMic(bool on) async {
    micOn = on;
    await _applyMic();
  }

  Future<void> setPushToTalk(bool on) async {
    pushToTalk = on;
    _talkHeld = false;
    if (on) micOn = true;
    await _applyMic();
  }

  Future<void> holdToTalk(bool held) async {
    if (!pushToTalk || _talkHeld == held) return;
    _talkHeld = held;
    await _applyMic();
  }

  Future<void> _applyMic() => mic.set(live);

  void setBlocked(Set<String> userIds) {
    _blocked = userIds;
    _applyBlocked();
    _changed();
  }

  /// Blocked people are not merely hidden: their sound is never received.
  void _applyBlocked() {
    for (final p
        in _room?.remoteParticipants.values ?? const <lk.RemoteParticipant>[]) {
      final block = _blocked.contains(p.identity);
      for (final publication in p.trackPublications.values) {
        if (block && publication.subscribed) {
          unawaited(publication.unsubscribe());
        } else if (!block && !publication.subscribed) {
          unawaited(publication.subscribe());
        }
      }
    }
  }

  void _changed() {
    if (_disposed) return;
    othersSpeaking.value =
        _room?.remoteParticipants.values.any(
          (p) => p.isSpeaking && !_blocked.contains(p.identity),
        ) ??
        false;
    notifyListeners();
  }

  void _set(CallState next) {
    if (_disposed) return;
    state = next;
    _changed();
  }

  void _tell(String problem) {
    if (!_disposed) _problems.add(problem);
  }

  Future<void> _end() async {
    _attempt++;
    final room = _room;
    _room = null;
    micOn = false;
    mic.reset();
    camera.reset();
    _talkHeld = false;
    _set(CallState.off);
    room?.removeListener(_changed);
    await _events?.dispose();
    _events = null;
    try {
      await room?.disconnect();
      await room?.dispose();
    } on Object {
      // Already gone.
    }
  }

  @override
  void dispose() {
    unawaited(_end());
    _disposed = true;
    othersSpeaking.dispose();
    unawaited(_problems.close());
    super.dispose();
  }
}
