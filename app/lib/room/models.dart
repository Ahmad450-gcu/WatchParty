import '../sync/timeline.dart';

/// [web] is a page on any other website that has a video on it.
enum MediaProvider { youtube, direct, file, streaming, web }

enum StreamingService {
  netflix('Netflix', 'https://www.netflix.com/browse', ['netflix.com']),
  prime('Prime Video', 'https://www.primevideo.com/', [
    'primevideo.com',
    'amazon.com',
  ]),
  disney('Disney+', 'https://www.disneyplus.com/', ['disneyplus.com']),
  max('Max', 'https://play.max.com/', ['max.com', 'hbomax.com']),
  hulu('Hulu', 'https://www.hulu.com/hub/home', ['hulu.com']),
  crunchyroll('Crunchyroll', 'https://www.crunchyroll.com/', [
    'crunchyroll.com',
  ]);

  const StreamingService(this.label, this.home, this.hosts);

  final String label;
  final String home;
  final List<String> hosts;

  bool owns(Uri uri) =>
      uri.scheme == 'https' &&
      uri.userInfo.isEmpty &&
      hosts.any((h) => uri.host == h || uri.host.endsWith('.$h'));

  static StreamingService? forUri(Uri uri) {
    for (final service in values) {
      if (service.owns(uri)) return service;
    }
    return null;
  }
}

/// Something the room can watch. [id] is empty until the server accepts it.
class MediaItem {
  const MediaItem({
    required this.provider,
    required this.ref,
    required this.title,
    this.id = '',
    this.thumbnail,
    this.durationMs,
    this.service,
    this.sizeBytes,
    this.addedBy,
  });

  factory MediaItem.fromJson(Map<String, dynamic> json) => MediaItem(
        id: json['id'] as String,
        provider: MediaProvider.values.byName(json['provider'] as String),
        ref: json['ref'] as String,
        title: _named(json['title'] as String, json['service'] as String?),
        thumbnail: json['thumbnail'] as String?,
        durationMs: (json['durationMs'] as num?)?.toDouble(),
        service: json['service'] == null
            ? null
            : StreamingService.values.byName(json['service'] as String),
        sizeBytes: json['sizeBytes'] as int?,
        addedBy: json['addedBy'] as String?,
      );

  /// A page that had not finished opening gave its address as its title.
  static String _named(String title, String? service) =>
      service != null && title.startsWith(RegExp('https?://|www\\.'))
          ? '${StreamingService.values.byName(service).label} title'
          : title;

  final String id;
  final MediaProvider provider;

  /// Video id, link or file fingerprint, depending on [provider].
  final String ref;
  final String title;
  final String? thumbnail;
  final double? durationMs;
  final StreamingService? service;
  final int? sizeBytes;
  final String? addedBy;

  String get sourceLabel => switch (provider) {
        MediaProvider.youtube => 'YouTube',
        MediaProvider.direct || MediaProvider.web => site ?? 'Link',
        MediaProvider.file => 'Your own copy',
        MediaProvider.streaming => service?.label ?? 'Streaming',
      };

  /// The website a link or page is on, as people know it.
  String? get site => Uri.tryParse(ref)?.host.replaceFirst(RegExp(r'^www\.'), '');

  /// The same item under another name.
  MediaItem named(String title) => MediaItem(
        id: id,
        provider: provider,
        ref: ref,
        title: title.length > 200 ? title.substring(0, 200) : title,
        thumbnail: thumbnail,
        durationMs: durationMs,
        service: service,
        sizeBytes: sizeBytes,
        addedBy: addedBy,
      );

  Map<String, dynamic> toInput() => {
        'provider': provider.name,
        'ref': ref,
        'title': title,
        if (thumbnail != null) 'thumbnail': thumbnail,
        if (durationMs != null && durationMs! >= 1)
          'durationMs': durationMs!.round(),
        if (service != null) 'service': service!.name,
        if (sizeBytes != null) 'sizeBytes': sizeBytes,
      };
}

enum PlaybackStatus { loading, ready, stalled, failed }

class Member {
  const Member({
    required this.userId,
    required this.name,
    required this.playback,
    this.picture,
    this.reason,
  });

  factory Member.fromJson(Map<String, dynamic> json) => Member(
        userId: json['userId'] as String,
        name: json['name'] as String,
        playback: PlaybackStatus.values.byName(json['playback'] as String),
        reason: json['reason'] as String?,
        picture: json['picture'] as String?,
      );

  final String userId;
  final String name;
  final PlaybackStatus playback;

  /// Id of their profile picture.
  final String? picture;
  final String? reason;
}

enum ChatMediaKind {
  image('Photo'),
  gif('GIF'),
  voice('Voice message');

  const ChatMediaKind(this.label);
  final String label;
}

/// A picture, GIF or voice message sent in chat. The file is in the room.
class ChatMedia {
  const ChatMedia({
    required this.id,
    required this.kind,
    this.width,
    this.height,
    this.durationMs,
    this.levels = const [],
  });

  /// Null for kinds that only a later version of the app knows.
  static ChatMedia? parse(Object? json) {
    if (json is! Map) return null;
    final kind = ChatMediaKind.values.asNameMap()[json['kind']];
    if (kind == null) return null;
    return ChatMedia(
      id: json['id'] as String,
      kind: kind,
      width: json['width'] as int?,
      height: json['height'] as int?,
      durationMs: json['durationMs'] as int?,
      levels: (json['levels'] as List? ?? const []).cast<int>(),
    );
  }

  final String id;
  final ChatMediaKind kind;
  final int? width;
  final int? height;
  final int? durationMs;

  /// Loudness over time, from 0 to 9.
  final List<int> levels;
}

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.userId,
    required this.name,
    required this.text,
    required this.at,
    this.replyTo,
    this.media,
    this.isEvent = false,
    this.reactions = const {},
  });

  /// Something that happened in the room, such as a friend arriving.
  ChatMessage.event(this.text, {required this.userId, required this.at})
      : id = 'event-${at.microsecondsSinceEpoch}-$userId',
        name = '',
        replyTo = null,
        media = null,
        isEvent = true,
        reactions = const {};

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        id: json['id'] as String,
        userId: json['userId'] as String,
        name: json['name'] as String,
        text: json['text'] as String,
        replyTo: json['replyTo'] as String?,
        media: ChatMedia.parse(json['media']),
        at: DateTime.fromMillisecondsSinceEpoch((json['at'] as num).toInt()),
        reactions: parseReactions(json['reactions']),
      );

  static Map<String, List<String>> parseReactions(Object? json) => {
        for (final MapEntry(:key, :value) in (json as Map? ?? {}).entries)
          key as String: (value as List).cast<String>(),
      };

  final String id;
  final String userId;
  final String name;
  final String text;
  final DateTime at;
  final String? replyTo;
  final ChatMedia? media;
  final bool isEvent;

  /// The message in a few words, for replies and notices.
  String get summary => text.isNotEmpty ? text : media?.kind.label ?? '';

  /// Emoji to the ids of people who used it.
  final Map<String, List<String>> reactions;

  ChatMessage withReactions(Map<String, List<String>> next) => ChatMessage(
        id: id,
        userId: userId,
        name: name,
        text: text,
        at: at,
        replyTo: replyTo,
        media: media,
        reactions: next,
      );
}

class RoomSettings {
  const RoomSettings({
    this.hostOnly = true,
    this.waitForAll = true,
    this.locked = false,
  });

  factory RoomSettings.fromJson(Map<String, dynamic> json) => RoomSettings(
        hostOnly: json['control'] == 'host',
        waitForAll: json['waitForAll'] as bool,
        locked: json['locked'] as bool,
      );

  /// Only the host and people with a crown control the film.
  final bool hostOnly;
  final bool waitForAll;
  final bool locked;
}

class Invite {
  const Invite({required this.secret, required this.code});

  factory Invite.fromJson(Map<String, dynamic> json) => Invite(
        secret: json['secret'] as String,
        code: json['code'] as String,
      );

  final String secret;
  final String code;

  /// Split in two so it can be read out loud.
  String get spokenCode => code.length == 8
      ? '${code.substring(0, 4)} ${code.substring(4)}'
      : code;
}

/// Everything the server says about a room.
class RoomSnapshot {
  const RoomSnapshot({
    required this.roomId,
    required this.name,
    required this.me,
    required this.hostId,
    this.crowned = const {},
    required this.settings,
    required this.timeline,
    required this.current,
    required this.queue,
    required this.members,
    required this.chat,
    required this.invite,
  });

  factory RoomSnapshot.fromWelcome(Map<String, dynamic> json) {
    final room = json['room'] as Map<String, dynamic>;
    return RoomSnapshot(
      roomId: room['id'] as String,
      name: room['name'] as String,
      me: json['you'] as String,
      hostId: json['hostId'] as String,
      crowned: parseCrowned(json),
      settings: RoomSettings.fromJson(json['settings'] as Map<String, dynamic>),
      timeline: Timeline.fromJson(json['timeline'] as Map<String, dynamic>),
      current: parseItem(json['current']),
      queue: parseItems(json['queue']),
      members: parseMembers(json['members']),
      chat: [
        for (final m in json['chat'] as List)
          ChatMessage.fromJson(m as Map<String, dynamic>),
      ],
      invite: Invite.fromJson(json['invite'] as Map<String, dynamic>),
    );
  }

  static Set<String> parseCrowned(Map<String, dynamic> json) =>
      {...(json['crowned'] as List? ?? const []).cast<String>()};

  static MediaItem? parseItem(Object? json) =>
      json == null ? null : MediaItem.fromJson(json as Map<String, dynamic>);

  static List<MediaItem> parseItems(Object? json) => [
        for (final i in json! as List)
          MediaItem.fromJson(i as Map<String, dynamic>),
      ];

  static List<Member> parseMembers(Object? json) => [
        for (final m in json! as List)
          Member.fromJson(m as Map<String, dynamic>),
      ];

  final String roomId;
  final String name;
  final String me;
  final String hostId;

  /// People besides the host who may control the film.
  final Set<String> crowned;
  final RoomSettings settings;
  final Timeline timeline;
  final MediaItem? current;
  final List<MediaItem> queue;
  final List<Member> members;
  final List<ChatMessage> chat;
  final Invite invite;

  bool get isHost => me == hostId;
  bool get canControl => !settings.hostOnly || hasCrown(me);

  bool hasCrown(String userId) => userId == hostId || crowned.contains(userId);

  /// Who to ask for the controls, by name.
  String get hostName => member(hostId)?.name ?? 'the host';

  Member? member(String? userId) {
    for (final m in members) {
      if (m.userId == userId) return m;
    }
    return null;
  }

  RoomSnapshot copyWith({
    String? hostId,
    Set<String>? crowned,
    RoomSettings? settings,
    Timeline? timeline,
    MediaItem? Function()? current,
    List<MediaItem>? queue,
    List<Member>? members,
    List<ChatMessage>? chat,
    Invite? invite,
  }) =>
      RoomSnapshot(
        roomId: roomId,
        name: name,
        me: me,
        hostId: hostId ?? this.hostId,
        crowned: crowned ?? this.crowned,
        settings: settings ?? this.settings,
        timeline: timeline ?? this.timeline,
        current: current == null ? this.current : current(),
        queue: queue ?? this.queue,
        members: members ?? this.members,
        chat: chat ?? this.chat,
        invite: invite ?? this.invite,
      );
}
