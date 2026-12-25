import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';

final _videoId = RegExp(r'^[\w-]{11}$');

/// Works out what a pasted or shared piece of text points to.
/// Returns null when it is not something a room can play.
MediaItem? parseMediaLink(String input) {
  final match = RegExp(r'https?://\S+', caseSensitive: false).firstMatch(input);
  final text = (match?.group(0) ?? input).trim();
  if (text.contains(RegExp(r'\s'))) return null;
  final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
  if (uri == null || !uri.host.contains('.')) return null;

  final youtube = _youtubeId(uri);
  if (youtube != null) {
    return MediaItem(
      provider: MediaProvider.youtube,
      ref: youtube,
      title: 'YouTube video',
      thumbnail: 'https://i.ytimg.com/vi/$youtube/mqdefault.jpg',
    );
  }
  if (_isYoutube(uri)) return null;

  final secure = uri.scheme == 'http' ? uri.replace(scheme: 'https') : uri;
  if (secure.scheme != 'https' || secure.userInfo.isNotEmpty) return null;

  final service = StreamingService.forUri(secure);
  if (service != null) {
    return MediaItem(
      provider: MediaProvider.streaming,
      service: service,
      ref: '$secure',
      title: '${service.label} title',
    );
  }

  final file = secure.pathSegments.lastWhere((s) => s.isNotEmpty, orElse: () => '');
  if (!RegExp(r'\.(mp4|m4v|webm|mkv|mov|m3u8|mpd)$', caseSensitive: false)
      .hasMatch(file)) {
    return websiteItem(secure);
  }
  return MediaItem(
    provider: MediaProvider.direct,
    ref: '$secure',
    title: titleFromFileName(file),
  );
}

final _privateNames =
    RegExp(r'\.(local|localhost|internal|lan|home|arpa|test|invalid)$');
final _publicName = RegExp(r'\.[a-z][a-z0-9-]*$');

/// A page on any public website. Whether it has a video is only known once it
/// has been opened. Null for addresses inside someone's own network.
MediaItem? websiteItem(Uri page) {
  if (page.scheme != 'https' ||
      page.userInfo.isNotEmpty ||
      page.hasPort && page.port != 443 ||
      !_publicName.hasMatch(page.host) ||
      _privateNames.hasMatch(page.host)) {
    return null;
  }
  final item = MediaItem(
    provider: MediaProvider.web,
    ref: '${_withoutSecrets(page)}',
    title: '',
  );
  return item.ref.length > 2048 ? null : item.named(item.site!);
}

/// Leaves out the parts of an address that follow a person around or could sign
/// a friend in as them. Everything else may be needed to find the video.
Uri _withoutSecrets(Uri page) {
  final private = RegExp(
    r'^(utm_.*|fbclid|gclid|igshid|mc_eid|.*token|.*session(_?id)?|sid|sso|auth|jwt|password)$',
    caseSensitive: false,
  );
  final kept = {
    for (final MapEntry(:key, :value) in page.queryParametersAll.entries)
      if (!private.hasMatch(key)) key: value,
  };
  final hidden = page.fragment.contains('=') || page.fragment.isEmpty;
  return Uri(
    scheme: page.scheme,
    host: page.host,
    path: page.path,
    // Untouched addresses keep their exact spelling.
    query: kept.length == page.queryParametersAll.length
        ? (page.hasQuery ? page.query : null)
        : kept.isEmpty
            ? null
            : Uri(queryParameters: kept).query,
    fragment: hidden ? null : page.fragment,
  );
}

/// Looks up the real name of a YouTube video. Never fails: without an answer
/// the item keeps its plain title.
Future<MediaItem> withTitle(MediaItem item, {http.Client? client}) async {
  if (item.provider != MediaProvider.youtube) return item;
  final address = Uri.https('www.youtube.com', '/oembed', {
    'url': 'https://www.youtube.com/watch?v=${item.ref}',
    'format': 'json',
  });
  try {
    final response = await (client?.get(address) ?? http.get(address))
        .timeout(const Duration(seconds: 3));
    final json = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
    final title = (json['title'] as String).trim();
    if (response.statusCode != 200 || title.isEmpty) return item;
    return MediaItem(
      provider: item.provider,
      ref: item.ref,
      thumbnail: item.thumbnail,
      title: title.length > 200 ? title.substring(0, 200) : title,
    );
  } on Object {
    return item;
  }
}

String titleFromFileName(String name) {
  final title = name
      .replaceFirst(RegExp(r'\.[A-Za-z0-9]{2,4}$'), '')
      .replaceAll(RegExp(r'[._]+'), ' ')
      .trim();
  if (title.isEmpty) return 'Video';
  return title.length > 200 ? title.substring(0, 200) : title;
}

bool _isYoutube(Uri uri) =>
    uri.host == 'youtu.be' ||
    uri.host == 'youtube.com' ||
    uri.host.endsWith('.youtube.com');

String? _youtubeId(Uri uri) {
  if (!_isYoutube(uri)) return null;
  final path = uri.pathSegments;
  final candidate = uri.host == 'youtu.be'
      ? path.firstOrNull
      : const {'shorts', 'live', 'embed'}.contains(path.firstOrNull)
          ? path.elementAtOrNull(1)
          : uri.queryParameters['v'];
  return candidate != null && _videoId.hasMatch(candidate) ? candidate : null;
}
