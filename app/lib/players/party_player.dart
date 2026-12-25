import 'dart:async';

import 'package:flutter/widgets.dart';

import '../room/models.dart';
import '../sync/sync_engine.dart';

/// Why a video cannot play, in terms a person can act on.
enum PlayerProblem {
  notFound('This video is unavailable.'),
  notAllowed('The owner does not allow this video outside their own site.'),
  offline('Could not reach the video. Check your connection.'),
  unsupported('This device cannot play this video.'),
  needsComputer(
    'Netflix does not let other apps play it on phones. Watch on a Windows '
    'computer, and chat and talk from here.',
  ),
  other('This video could not be played.');

  const PlayerProblem(this.message);
  final String message;
}

/// Another title on a streaming service: picked by the person, or the next
/// episode starting by itself.
typedef MovedOn = ({Uri address, bool chosen});

/// One way of playing one kind of source.
///
/// The interface reads these capabilities instead of asking which source it is,
/// so a source's rules are followed everywhere automatically.
abstract class PartyPlayer implements PlayerControls {
  final _snapshots = StreamController<PlayerSnapshot>.broadcast();
  final _ended = StreamController<void>.broadcast();
  final problem = ValueNotifier<PlayerProblem?>(null);
  final durationMs = ValueNotifier<double>(0);

  /// Set while a streaming service needs the person to do something,
  /// such as signing in.
  final needsAttention = ValueNotifier<String?>(null);

  /// What the page says is playing, when it says so.
  final name = ValueNotifier<String?>(null);

  /// Set when the page shows another title than the room's.
  final movedOn = ValueNotifier<MovedOn?>(null);

  /// Whether the person asked for the service's own controls, for example to
  /// choose subtitles. Null when the source has none worth showing.
  final siteControls = ValueNotifier<bool?>(null);

  /// Whether the controls and the cursor are hidden. The page then gets no
  /// clicks, so that the first movement brings everything back.
  final resting = ValueNotifier<bool>(false);

  /// Called when someone presses on a page that takes its own clicks.
  VoidCallback? onPressed;

  Stream<PlayerSnapshot> get snapshots => _snapshots.stream;
  Stream<void> get ended => _ended.stream;

  SyncTuning get tuning;

  /// Whether anything may be drawn on top of the picture.
  bool get allowsOverlay;

  /// Whether playback may go on while the picture cannot be seen.
  bool get allowsBackground;

  /// Whether clicks and keys go to the player's own page. Otherwise the room's
  /// controls are the only ones.
  bool get interactive;

  Future<void> load(MediaItem item, {double startMs = 0});

  /// Goes back to the title, when a service has wandered off to another page.
  VoidCallback? get openTitle => null;

  /// From 0 to 1.
  void setVolume(double volume);

  Widget buildView(BuildContext context);

  @protected
  void report(PlayerSnapshot snapshot) {
    if (!_snapshots.isClosed) _snapshots.add(snapshot);
  }

  @protected
  void reportEnded() {
    if (!_ended.isClosed) _ended.add(null);
  }

  @mustCallSuper
  void dispose() {
    _snapshots.close();
    _ended.close();
    problem.dispose();
    durationMs.dispose();
    needsAttention.dispose();
    name.dispose();
    movedOn.dispose();
    siteControls.dispose();
    resting.dispose();
  }
}
