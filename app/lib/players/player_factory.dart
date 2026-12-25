import 'package:file_picker/file_picker.dart';

import '../room/models.dart';
import 'media_file_player.dart';
import 'party_player.dart';
import 'web_players.dart';

/// Where this person keeps the files a room is watching. Paths never leave the
/// device; friends only ever see the fingerprint.
class LocalFiles {
  final Map<String, String> _paths = {};

  String? pathFor(String fingerprint) => _paths[fingerprint];
  void remember(String fingerprint, String path) => _paths[fingerprint] = path;
}

Future<String?> pickVideo() async =>
    (await FilePicker.pickFile(type: FileType.video))?.path;

class PlayerMaker {
  PlayerMaker(this.server, this.files);

  final Uri server;
  final LocalFiles files;

  PartyPlayer? create(MediaItem item) {
    switch (item.provider) {
      case MediaProvider.youtube:
        return YoutubePlayer(server.resolve('/player/youtube'));
      case MediaProvider.streaming:
        return StreamingPlayer();
      case MediaProvider.web:
        return SitePlayer();
      case MediaProvider.direct:
        return MediaFilePlayer();
      case MediaProvider.file:
        final path = files.pathFor(item.ref);
        return path == null ? null : MediaFilePlayer(localPath: path);
    }
  }
}
