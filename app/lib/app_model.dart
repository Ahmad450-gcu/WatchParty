import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import 'room/api.dart';
import 'room/models.dart';
import 'ui/platform.dart';

/// Who is using the app. Lives as long as the app does.
class AppModel extends ChangeNotifier {
  AppModel(this.api, {String profileKey = 'profile'}) : _key = profileKey;

  static const _storage = FlutterSecureStorage();

  final String _key;
  final Api api;
  Profile? profile;
  Set<String> blocked = {};
  bool ready = false;

  /// An invitation opened before the person had a profile.
  String? pendingInvite;

  Map<String, bool> _flags = {};
  bool get streamingEnabled => _flags['streaming'] ?? true;
  bool get websitesEnabled => _flags['websites'] ?? true;

  /// Whether items from this source can be used at the moment.
  bool allows(MediaProvider provider) => switch (provider) {
        MediaProvider.streaming => streamingEnabled,
        MediaProvider.web => websitesEnabled,
        _ => true,
      };

  /// A newer version of the app than this one, and where to get it.
  ({String version, String address})? update;

  /// Hides the news until the app is opened again.
  void ignoreUpdate() {
    _ignored = update?.version;
    notifyListeners();
  }

  String? _ignored;
  bool get showsUpdate => update != null && update!.version != _ignored;

  static const _noticeKey = 'streaming-notice';

  /// Whether this person has accepted how streaming services work here.
  Future<bool> streamingNoticeAccepted() async {
    try {
      return await _storage.read(key: _noticeKey) == 'yes';
    } on Object {
      return false;
    }
  }

  Future<void> acceptStreamingNotice() async {
    try {
      await _storage.write(key: _noticeKey, value: 'yes');
    } on Object {
      // They will simply be asked again.
    }
  }

  /// Websites this person has agreed to open. A friend's link never opens a new
  /// site by itself.
  Set<String> _sites = {};
  static const _sitesKey = 'websites';

  bool trustsSite(MediaItem item) => _sites.contains(item.site);

  Future<void> trustSite(MediaItem item) async {
    final site = item.site;
    if (site == null || !_sites.add(site)) return;
    try {
      await _storage.write(key: _sitesKey, value: jsonEncode([..._sites]));
    } on Object {
      // They will simply be asked again next time.
    }
  }

  Future<void> forgetSites() async {
    _sites = {};
    await _storage.delete(key: _sitesKey);
  }

  Future<void> _refreshFlags() async {
    try {
      final next = await api.config();
      final version = next.version;
      final found = version != null && next.download != null && isNewer(version)
          ? (version: version, address: next.download!)
          : null;
      if (mapEquals(next.flags, _flags) && found == update) return;
      _flags = next.flags;
      update = found;
      notifyListeners();
    } on Object {
      // Offline: keep the last known settings.
    }
  }

  Future<void> start() async {
    unawaited(_refreshFlags());
    Timer.periodic(const Duration(minutes: 4), (_) => _refreshFlags());
    await _loadLook();
    try {
      final sites = await _storage.read(key: _sitesKey);
      if (sites != null) _sites = {...(jsonDecode(sites) as List).cast<String>()};
    } on Object {
      _sites = {};
    }
    try {
      final saved = await _storage.read(key: _key);
      if (saved != null) {
        final json = jsonDecode(saved) as Map<String, dynamic>;
        profile = Profile(
          id: json['id'] as String,
          name: json['name'] as String,
          token: json['token'] as String,
          picture: json['picture'] as String?,
        );
        api.token = profile!.token;
      }
    } on Object {
      // Unreadable storage is treated as a first run rather than a crash.
      profile = null;
    }
    ready = true;
    notifyListeners();
    await refreshBlocked();
  }

  Future<void> refreshBlocked() async {
    if (profile == null) return;
    try {
      blocked = await api.blocked();
    } on ApiException catch (error) {
      // The account was deleted elsewhere or the server was reset.
      if (error.code == 'signed_out') await _forget();
    }
    notifyListeners();
  }

  Future<void> createProfile(String name) async {
    profile = await api.createProfile(name);
    await _save();
    notifyListeners();
  }

  Future<void> rename(String name) async {
    profile = profile!.renamed(await api.rename(name));
    await _save();
    notifyListeners();
  }

  String? get pictureUrl => api.pictureUrl(profile?.picture);

  Future<void> setPicture(Uint8List jpeg) async {
    profile = profile!.pictured(await api.setPicture(jpeg));
    await _save();
    notifyListeners();
  }

  Future<void> removePicture() async {
    await api.removePicture();
    profile = profile!.pictured(null);
    await _save();
    notifyListeners();
  }

  // ---- What the chat looks like, on this device only ----

  static const _lookKey = 'chat-look';
  String? chatLook;

  /// The person's own background, if they added one.
  String? chatPicture;

  Future<void> setChatLook(String look) async {
    chatLook = look;
    notifyListeners();
    await _saveLook();
  }

  Future<void> useChatPicture(Uint8List jpeg) async {
    final folder = await getApplicationSupportDirectory();
    final old = chatPicture;
    // A new name each time, so the old picture is not shown from memory.
    final file = File(
      '${folder.path}${Platform.pathSeparator}chat-${DateTime.now().millisecondsSinceEpoch}.jpg',
    );
    await file.writeAsBytes(jpeg, flush: true);
    chatPicture = file.path;
    await setChatLook('own');
    if (old != null) await File(old).delete().catchError((_) => File(old));
  }

  Future<void> _saveLook() async {
    try {
      await _storage.write(
        key: _lookKey,
        value: jsonEncode({'look': chatLook, 'picture': chatPicture}),
      );
    } on Object {
      // It stays until the app is closed.
    }
  }

  Future<void> _loadLook() async {
    try {
      final saved = await _storage.read(key: _lookKey);
      if (saved == null) return;
      final json = jsonDecode(saved) as Map<String, dynamic>;
      chatLook = json['look'] as String?;
      final picture = json['picture'] as String?;
      if (picture != null && File(picture).existsSync()) chatPicture = picture;
      if (chatLook == 'own' && chatPicture == null) chatLook = null;
    } on Object {
      chatLook = null;
    }
  }

  Future<void> deleteAccount() async {
    await api.deleteAccount();
    await _forget();
    notifyListeners();
  }

  Future<void> _forget() async {
    profile = null;
    blocked = {};
    api.token = null;
    await _storage.delete(key: _key);
  }

  Future<void> _save() => _storage.write(
        key: _key,
        value: jsonEncode({
          'id': profile!.id,
          'name': profile!.name,
          'token': profile!.token,
          'picture': ?profile!.picture,
        }),
      );

  void openInvite(String invite) {
    pendingInvite = invite;
    notifyListeners();
  }

  /// Something shared from another app, waiting for a room to play it in.
  MediaItem? pendingMedia;

  void openMedia(MediaItem item) {
    pendingMedia = item;
    notifyListeners();
  }

  MediaItem? takeMedia() {
    final item = pendingMedia;
    pendingMedia = null;
    return item;
  }

  String? takeInvite() {
    final invite = pendingInvite;
    pendingInvite = null;
    return invite;
  }
}
