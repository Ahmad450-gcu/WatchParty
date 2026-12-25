import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// A failure the person can be told about. [code] matches the server's codes,
/// plus `offline` when the server could not be reached.
class ApiException implements Exception {
  const ApiException(this.code);
  final String code;

  @override
  String toString() => 'ApiException($code)';
}

class Profile {
  const Profile({
    required this.id,
    required this.name,
    required this.token,
    this.picture,
  });
  final String id;
  final String name;
  final String token;

  /// Id of the profile picture.
  final String? picture;

  Profile renamed(String next) =>
      Profile(id: id, name: next, token: token, picture: picture);
  Profile pictured(String? next) =>
      Profile(id: id, name: name, token: token, picture: next);
}

class RoomEntry {
  const RoomEntry({required this.id, required this.name, required this.ticket});
  final String id;
  final String name;
  final String ticket;
}

class RecentRoom {
  const RecentRoom({
    required this.id,
    required this.name,
    required this.lastSeen,
    this.lastTitle,
    this.lastThumbnail,
  });
  final String id;
  final String name;
  final DateTime lastSeen;

  /// What the room last played.
  final String? lastTitle;
  final String? lastThumbnail;
}

class Api {
  Api(this.base, {http.Client? client}) : _client = client ?? http.Client();

  final Uri base;
  final http.Client _client;
  String? token;

  Future<Map<String, dynamic>> _send(
    String method,
    String path, [
    Map<String, dynamic>? body,
    Uint8List? bytes,
    Duration patience = const Duration(seconds: 12),
  ]) async {
    final request = http.Request(method, base.resolve(path));
    if (token != null) request.headers['authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    if (bytes != null) request.bodyBytes = bytes;
    final http.Response response;
    try {
      // The whole answer, because a weak connection can also stop half way.
      response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(patience);
    } on Exception {
      throw const ApiException('offline');
    }
    Map<String, dynamic> json = const {};
    if (response.body.isNotEmpty) {
      try {
        json = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      } on Object {
        throw const ApiException('internal');
      }
    }
    if (response.statusCode >= 400) {
      throw ApiException(json['error'] as String? ?? 'internal');
    }
    return json;
  }

  Future<Profile> createProfile(String name) async {
    final json = await _send('POST', '/v1/session', {
      'name': name,
      'acceptedTerms': true,
      'oldEnough': true,
    });
    final user = json['user'] as Map<String, dynamic>;
    token = json['token'] as String;
    return Profile(
      id: user['id'] as String,
      name: user['name'] as String,
      token: token!,
    );
  }

  Future<String> rename(String name) async {
    final json = await _send('PATCH', '/v1/me', {'name': name});
    return (json['user'] as Map<String, dynamic>)['name'] as String;
  }

  /// Stores a small JPEG and gives back its id.
  Future<String> setPicture(Uint8List jpeg) async =>
      (await _send('PUT', '/v1/me/picture', null, jpeg))['picture'] as String;
  Future<void> removePicture() => _send('DELETE', '/v1/me/picture');
  String? pictureUrl(String? id) => id == null ? null : '${base.resolve('/v1/pictures/$id')}';

  Future<void> deleteAccount() => _send('DELETE', '/v1/me');

  Future<List<RecentRoom>> recentRooms() async {
    final json = await _send('GET', '/v1/rooms');
    return [
      for (final r in (json['rooms'] as List).cast<Map<String, dynamic>>())
        RecentRoom(
          id: r['id'] as String,
          name: r['name'] as String,
          lastSeen: DateTime.fromMillisecondsSinceEpoch(r['lastSeen'] as int),
          lastTitle: r['lastTitle'] as String?,
          lastThumbnail: r['lastThumbnail'] as String?,
        ),
    ];
  }

  RoomEntry _entry(Map<String, dynamic> json) {
    final room = json['room'] as Map<String, dynamic>;
    return RoomEntry(
      id: room['id'] as String,
      name: room['name'] as String,
      ticket: json['ticket'] as String,
    );
  }

  Future<RoomEntry> createRoom(String name) async =>
      _entry(await _send('POST', '/v1/rooms', {'name': name}));

  Future<RoomEntry> joinInvite(String invite) async =>
      _entry(await _send('POST', '/v1/join', {'invite': invite}));

  Future<RoomEntry> joinCode(String code) async =>
      _entry(await _send('POST', '/v1/join', {'code': code}));

  Future<RoomEntry> rejoin(String roomId) async =>
      _entry(await _send('POST', '/v1/join', {'roomId': roomId}));

  Future<({String url, String token})> callAccess(String roomId) async {
    final json = await _send('POST', '/v1/rooms/$roomId/call');
    return (url: json['url'] as String, token: json['token'] as String);
  }

  /// Puts a picture, GIF or voice message in the room and gives back its id.
  Future<String> sendMedia(String roomId, Uint8List bytes) async =>
      (await _send(
        'POST',
        '/v1/rooms/$roomId/media',
        null,
        bytes,
        const Duration(minutes: 2),
      ))['id'] as String;

  String mediaUrl(String roomId, String id) =>
      '${base.resolve('/v1/rooms/$roomId/media/$id')}';

  /// Pictures and voice messages open only for people in the room.
  Map<String, String> get mediaHeaders => {
        if (token != null) 'authorization': 'Bearer $token',
      };

  Future<Uint8List> media(String roomId, String id) async {
    final http.Response response;
    try {
      response = await _client
          .get(Uri.parse(mediaUrl(roomId, id)), headers: mediaHeaders)
          .timeout(const Duration(seconds: 30));
    } on Exception {
      throw const ApiException('offline');
    }
    if (response.statusCode != 200) throw const ApiException('not_found');
    return response.bodyBytes;
  }

  Future<void> report({
    required String roomId,
    required String userId,
    required String category,
    String? messageId,
    String detail = '',
  }) =>
      _send('POST', '/v1/reports', {
        'roomId': roomId,
        'userId': userId,
        'category': category,
        'detail': detail,
        'messageId': ?messageId,
      });

  /// Features the operators can switch off remotely, where missing means on,
  /// and the newest version of the app with the place to get it.
  Future<({Map<String, bool> flags, String? version, String? download})> config() async {
    final json = await _send('GET', '/v1/config');
    return (
      flags: (json['flags'] as Map).cast<String, bool>(),
      version: json['version'] as String?,
      download: json['download'] as String?,
    );
  }

  Future<Set<String>> blocked() async {
    final json = await _send('GET', '/v1/blocks');
    return (json['blocked'] as List).cast<String>().toSet();
  }

  Future<void> setBlocked(String userId, {required bool blocked}) =>
      _send(blocked ? 'PUT' : 'DELETE', '/v1/blocks/$userId');

  Uri socketUri(String roomId, String ticket) => base.replace(
        scheme: base.scheme == 'https' ? 'wss' : 'ws',
        path: '/v1/rooms/$roomId/socket',
        queryParameters: {'ticket': ticket},
      );

  String inviteLink(String roomId, String secret) =>
      '${base.resolve('/j/$roomId.$secret')}';

  /// Accepts an invite link, an app link, or just the token itself.
  static String? inviteFrom(String input) =>
      RegExp(r'(?:^|/)([\w-]{22}\.[\w-]{22})(?:$|[/?#\s])')
          .firstMatch(input.trim())
          ?.group(1);
}
