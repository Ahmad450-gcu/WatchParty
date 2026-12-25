import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:watchparty/players/party_player.dart';
import 'package:watchparty/players/web_players.dart';
import 'package:watchparty/room/models.dart';

void main() {
  Future<PlayerProblem?> problemOn(
    TargetPlatform platform,
    StreamingService service,
  ) async {
    debugDefaultTargetPlatformOverride = platform;
    final player = StreamingPlayer();
    try {
      await player.load(
        MediaItem(
          provider: MediaProvider.streaming,
          ref: 'https://${service.hosts.first}/watch/1',
          title: 'A film',
          service: service,
        ),
      );
      return player.problem.value;
    } finally {
      player.dispose();
      debugDefaultTargetPlatformOverride = null;
    }
  }

  test('a phone says at once that Netflix needs a computer', () async {
    expect(
      await problemOn(TargetPlatform.android, StreamingService.netflix),
      PlayerProblem.needsComputer,
    );
  });

  test('other services, and Netflix on Windows, are opened', () async {
    expect(await problemOn(TargetPlatform.android, StreamingService.prime), null);
    expect(await problemOn(TargetPlatform.windows, StreamingService.netflix), null);
  });
}
