import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_inappwebview_windows/flutter_inappwebview_windows.dart'
    show NativeSurface;

import '../room/models.dart';
import '../sync/sync_engine.dart';
import 'gecko_site.dart';
import 'party_player.dart';
import 'site_script.dart';
import 'streaming_script.dart';

/// Browser storage for the embedded sites, so people stay signed in.
class WebProfile {
  WebProfile._();

  static WebViewEnvironment? environment;
  static Future<void> _ready = Future.value();

  /// Starts loading the browser engine. Web views wait for it by themselves,
  /// so the app can show its first screen straight away.
  static void prepare(String directory) {
    if (Platform.isWindows) _ready = _create(directory);
    if (Platform.isAndroid) _ready = _readAgent();
  }

  /// How Android asks a site for its desktop version. Null means the default.
  static String? desktopAgent;

  static Future<void> _readAgent() async {
    try {
      desktopAgent = desktopAgentFor(
        await InAppWebViewController.getDefaultUserAgent(),
      );
    } on Object {
      // The site may show its phone version instead.
    }
  }

  static Future<void> _create(String directory) async {
    try {
      environment = await WebViewEnvironment.create(
        settings: WebViewEnvironmentSettings(
          userDataFolder: directory,
          additionalBrowserArguments:
              '--autoplay-policy=no-user-gesture-required',
        ),
      );
    } on Object {
      // Without the browser runtime, files and direct links still work.
    }
  }

  static Future<void> signOutEverywhere() async {
    await _ready;
    await CookieManager.instance(webViewEnvironment: environment)
        .deleteAllCookies();
    if (GeckoSite.supported) await GeckoSite.signOutEverywhere();
  }
}

/// The identity Chrome on Android uses for "Desktop site", at the version of
/// the engine that is really installed.
@visibleForTesting
String? desktopAgentFor(String phoneAgent) {
  final version = RegExp(r'Chrome/(\d+)').firstMatch(phoneAgent)?.group(1);
  return version == null
      ? null
      : 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) '
            'Chrome/$version.0.0.0 Safari/537.36';
}

class _WhenBrowserReady extends StatefulWidget {
  const _WhenBrowserReady({required this.builder});
  final WidgetBuilder builder;

  @override
  State<_WhenBrowserReady> createState() => _WhenBrowserReadyState();
}

class _WhenBrowserReadyState extends State<_WhenBrowserReady> {
  final _ready = WebProfile._ready;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _ready,
    builder: (context, snapshot) =>
        snapshot.connectionState == ConnectionState.done
        ? widget.builder(context)
        : const ColoredBox(color: Color(0xFF000000)),
  );
}

abstract class _WebPlayer extends PartyPlayer {
  InAppWebViewController? _controller;
  bool _disposed = false;

  @override
  SyncTuning get tuning => SyncTuning.web;

  /// Runs one of the page's `window.party` functions.
  void _call(String function, [List<Object?> arguments = const []]) {
    final controller = _controller;
    if (controller == null || _disposed) return;
    final list = arguments.map(jsonEncode).join(',');
    unawaited(
      controller
          .evaluateJavascript(source: 'window.party&&party.$function($list);')
          .then<void>((_) {}, onError: (_) {}),
    );
  }

  @override
  void play() => _call('play');
  @override
  void pause() => _call('pause');
  @override
  void seek(double positionMs) => _call('seek', [positionMs / 1000]);
  @override
  void setRate(double rate) => _call('rate', [rate]);

  void _onEvent(Map<String, dynamic> event);

  /// The page is outside our control, so anything unexpected is dropped.
  void _receive(List<dynamic> arguments) {
    final event = arguments.firstOrNull;
    if (_disposed || event is! Map) return;
    try {
      _onEvent(event.cast<String, dynamic>());
    } on TypeError {
      return;
    }
  }

  static double _number(Object? value) =>
      value is num && value.isFinite && value >= 0 ? value.toDouble() : 0;

  @override
  void dispose() {
    _disposed = true;
    _controller = null;
    super.dispose();
  }
}

/// YouTube's official embedded player, served from our own address so YouTube
/// can identify the app. Never covered, and never played out of sight.
class YoutubePlayer extends _WebPlayer {
  YoutubePlayer(this.page) {
    siteControls.value = false;
    siteControls.addListener(
      () => _call('controls', [siteControls.value == true]),
    );
  }

  final Uri page;
  (String, double)? _wanted;
  bool _pageReady = false;
  double _volume = 1;

  static const _playing = 1;
  static const _buffering = 3;

  @override
  bool get allowsOverlay => false;
  @override
  bool get allowsBackground => false;
  @override
  bool get interactive => true;

  @override
  Future<void> load(MediaItem item, {double startMs = 0}) async {
    _wanted = (item.ref, startMs / 1000);
    problem.value = null;
    if (_pageReady) _start();
  }

  void _start() {
    final (id, start) = _wanted!;
    _call('volume', [(_volume * 100).round()]);
    _call('load', [id, start]);
  }

  @override
  void setVolume(double volume) {
    _volume = volume;
    _call('volume', [(volume * 100).round()]);
  }

  @override
  void _onEvent(Map<String, dynamic> event) {
    switch (event['event']) {
      case 'ready':
        _pageReady = true;
        if (_wanted != null) _start();
      case 'ended':
        reportEnded();
      case 'error':
        problem.value = switch (event['code']) {
          2 || 100 => PlayerProblem.notFound,
          101 || 150 || 152 || 153 => PlayerProblem.notAllowed,
          'offline' => PlayerProblem.offline,
          5 => PlayerProblem.unsupported,
          _ => PlayerProblem.other,
        };
      case 'position':
        final duration = _WebPlayer._number(event['duration']) * 1000;
        if (duration > 0) durationMs.value = duration;
        report(
          PlayerSnapshot(
            loaded: event['loaded'] == true,
            playing: event['state'] == _playing || event['state'] == _buffering,
            buffering: event['state'] == _buffering,
            positionMs: _WebPlayer._number(event['position']) * 1000,
          ),
        );
    }
  }

  // A real window on Windows: copying the page into ours loses frames.
  @override
  Widget buildView(BuildContext context) => !Platform.isWindows
      ? _page()
      : ValueListenableBuilder(
          valueListenable: resting,
          child: _page(),
          builder: (_, resting, child) => NativeSurface(
            interactive: !resting,
            onPressed: () => onPressed?.call(),
            child: child!,
          ),
        );

  Widget _page() => _WhenBrowserReady(
    builder: (context) => InAppWebView(
      webViewEnvironment: WebProfile.environment,
      initialUrlRequest: URLRequest(url: WebUri.uri(page)),
      initialSettings: InAppWebViewSettings(
        mediaPlaybackRequiresUserGesture: false,
        allowsInlineMediaPlayback: true,
        useShouldOverrideUrlLoading: true,
        disableContextMenu: true,
        supportZoom: false,
      ),
      onWebViewCreated: (controller) {
        _controller = controller;
        _pageReady = false;
        controller.addJavaScriptHandler(
          handlerName: 'player',
          callback: _receive,
        );
      },
      shouldOverrideUrlLoading: (_, action) async =>
          !action.isForMainFrame || action.request.url?.origin == page.origin
          ? NavigationActionPolicy.ALLOW
          : NavigationActionPolicy.CANCEL,
      onReceivedError: (_, request, _) {
        if (request.isForMainFrame ?? false) {
          problem.value = PlayerProblem.offline;
        }
      },
    ),
  );
}

/// Netflix and similar services on their own websites, where each person is
/// signed in to their own account. We only press play, pause and seek; the
/// service's copy protection, adverts and regional rules are left alone.
class StreamingPlayer extends _WebPlayer {
  StreamingPlayer() {
    siteControls.value = false;
    siteControls.addListener(_showControls);
    needsAttention.addListener(_showControls);
  }

  void _showControls() => _call('controls', [interactive]);

  /// The page on Android, where Firefox's engine shows it.
  GeckoPage? _gecko;

  @override
  void _call(String function, [List<Object?> arguments = const []]) {
    final page = _gecko;
    if (page == null) return super._call(function, arguments);
    if (!_disposed) unawaited(page.call(function, arguments));
  }

  @override
  void dispose() {
    _gecko = null;
    super.dispose();
  }

  @override
  SyncTuning get tuning => SyncTuning.streaming;

  /// How long a page may refuse to play before its own buttons are needed.
  static const _refusal = Duration(seconds: 5);

  /// How long a page may take to show its video before it needs someone.
  static const _loading = Duration(seconds: 8);
  static const _loadingTitle = Duration(seconds: 20);
  final _sinceLoad = Stopwatch()..start();

  /// Runs while the title's page is up but its video has not arrived.
  Stopwatch? _opening;
  static const _slow = Duration(seconds: 30);

  MediaItem? _item;
  double _volume = 1;
  bool _ready = false;
  bool _wandered = false;
  Stopwatch? _refusing;

  @override
  bool get allowsOverlay => false;
  @override
  bool get allowsBackground => false;
  @override
  bool get interactive =>
      needsAttention.value != null || siteControls.value == true;

  @override
  void play() {
    _refusing ??= Stopwatch()..start();
    super.play();
  }

  @override
  void pause() {
    _refusing = null;
    super.pause();
  }

  @override
  Future<void> load(MediaItem item, {double startMs = 0}) async {
    _item = item;
    _ready = false;
    _wandered = false;
    movedOn.value = null;
    name.value = null;
    _opening = null;
    needsAttention.value = null;
    _sinceLoad.reset();
    final service = item.service;
    if (service != null && GeckoSite.refused(service)) {
      problem.value = PlayerProblem.needsComputer;
      return;
    }
    problem.value = null;
    await _gecko?.load(item.ref);
    await _controller?.loadUrl(urlRequest: URLRequest(url: WebUri(item.ref)));
  }

  @override
  VoidCallback? get openTitle =>
      _item == null ? null : () => unawaited(load(_item!));

  @override
  void setVolume(double volume) {
    _volume = volume;
    _call('volume', [volume]);
  }

  @override
  void _onEvent(Map<String, dynamic> event) {
    final service = _item?.service;
    if (service == null) return;
    switch (event['event']) {
      case 'ended':
        reportEnded();
      case 'next':
        final address = Uri.tryParse('${event['address']}');
        if (address != null) movedOn.value = (address: address, chosen: false);
      case 'browsing':
        _ready = false;
        // Services may rewrite a title's address while opening it, so only a
        // title reached from another page counts as the person's choice.
        if (event['onTitle'] != true) _wandered = true;
        final patience = event['onTitle'] == true ? _loadingTitle : _loading;
        if (event['opening'] != true) {
          _opening = null;
        } else {
          _opening ??= Stopwatch()..start();
        }
        final opening = _opening?.elapsed;
        final refused = '${event['refused'] ?? ''}';
        needsAttention.value = refused.isNotEmpty
            ? '${service.label} would not play this here (code $refused).'
            : opening != null
            ? opening < _slow
                  ? null
                  : '${service.label} is slow to load. Check your connection, '
                        'or press Open title to try again.'
            : _sinceLoad.elapsed < patience
            ? null
            : 'Sign in to ${service.label} or choose your profile, '
                  'then press Open title.';
        report(
          const PlayerSnapshot(
            loaded: false,
            playing: false,
            buffering: false,
            positionMs: 0,
          ),
        );
      case 'position':
        final address = Uri.tryParse('${event['address']}');
        if (_wandered &&
            service == StreamingService.netflix &&
            address != null &&
            address.path != Uri.parse(_item!.ref).path) {
          if (movedOn.value?.address != address) {
            movedOn.value = (address: address, chosen: true);
          }
          return;
        }
        _opening = null;
        if (!_ready) {
          _ready = true;
          _call('volume', [_volume]);
          _showControls();
        }
        if (event['playing'] == true) _refusing = null;
        // For example "Are you still watching?", which only a person can answer.
        needsAttention.value = (_refusing?.elapsed ?? Duration.zero) > _refusal
            ? '${service.label} needs you to press something below to carry on.'
            : null;
        if (event['name'] case final String said when said.isNotEmpty) {
          name.value = said;
        }
        final duration = _WebPlayer._number(event['duration']) * 1000;
        if (duration > 0) durationMs.value = duration;
        report(
          PlayerSnapshot(
            loaded: true,
            playing: event['playing'] == true,
            buffering: event['buffering'] == true,
            positionMs: _WebPlayer._number(event['position']) * 1000,
          ),
        );
    }
  }

  @override
  Widget buildView(BuildContext context) =>
      GeckoSite.supported ? _geckoView() : _siteView();

  Widget _geckoView() => IgnorePointer(
    ignoring: !interactive,
    child: GeckoSite(
      key: ValueKey(_item?.id),
      initialUrl: _item!.ref,
      watching: true,
      onCreated: (page) => _gecko = page,
      onEvent: (event) => _receive([event]),
    ),
  );

  Widget _siteView() => SiteView(
    key: ValueKey(_item?.id),
    initialUrl: _item!.ref,
    script: streamingScript(_item!.service!),
    desktopSite: true,
    interactive: interactive,
    onCreated: (controller) => _controller = controller,
    onPlayerEvent: _receive,
  );
}

/// A video on any other website. The page's own player is used, enlarged to
/// fill the picture, so each person sees the site as themselves.
class SitePlayer extends _WebPlayer {
  SitePlayer() {
    siteControls.value = false;
    siteControls.addListener(_showControls);
    needsAttention.addListener(_showControls);
  }

  static const _refusal = Duration(seconds: 6);
  static const _loading = Duration(seconds: 15);
  final _sinceSeen = Stopwatch()..start();

  MediaItem? _item;
  double _volume = 1;
  bool _ready = false;
  Stopwatch? _refusing;

  /// The page and video the room is watching, once found.
  Uri? _page;
  double _length = 0;
  double _reached = 0;

  void _showControls() => _call('controls', [interactive]);

  @override
  SyncTuning get tuning => SyncTuning.streaming;
  @override
  bool get allowsOverlay => false;
  @override
  bool get allowsBackground => false;
  @override
  bool get interactive =>
      needsAttention.value != null || siteControls.value == true;

  @override
  void play() {
    _refusing ??= Stopwatch()..start();
    super.play();
  }

  @override
  void pause() {
    _refusing = null;
    super.pause();
  }

  @override
  Future<void> load(MediaItem item, {double startMs = 0}) async {
    _item = item;
    _ready = false;
    _page = null;
    _length = _reached = 0;
    movedOn.value = null;
    needsAttention.value = null;
    problem.value = null;
    _sinceSeen.reset();
    await _controller?.loadUrl(urlRequest: URLRequest(url: WebUri(item.ref)));
  }

  @override
  VoidCallback? get openTitle =>
      _item == null ? null : () => unawaited(load(_item!));

  @override
  void setVolume(double volume) {
    _volume = volume;
    _call('volume', [volume]);
  }

  void _notYet([String? asks]) {
    _ready = false;
    needsAttention.value = asks;
    report(
      const PlayerSnapshot(
        loaded: false,
        playing: false,
        buffering: false,
        positionMs: 0,
      ),
    );
  }

  @override
  void _onEvent(Map<String, dynamic> event) {
    final site = _item?.site;
    if (site == null) return;
    switch (event['event']) {
      case 'ended':
        reportEnded();
      case 'intro':
        // Adverts play for each person by themselves.
        _sinceSeen.reset();
        _notYet();
      case 'none':
        _notYet(
          event['live'] == true
              ? "This is live, and live videos can't be kept in step yet."
              : _sinceSeen.elapsed < _loading
              ? null
              : 'No video yet. Sign in to $site if it asks, or press play on the page.',
        );
      case 'position':
        final address = Uri.tryParse('${event['address']}');
        final length = _WebPlayer._number(event['duration']);
        final position = _WebPlayer._number(event['position']);
        if (address == null) return;
        _sinceSeen.reset();
        _page ??= address;
        if (_length == 0) _length = length;
        // Sites tidy up their own addresses, so another address only counts
        // when it comes with another video.
        if (address != _page && (length - _length).abs() > 1) {
          if (_reached > _length * 0.8) {
            super.pause();
            movedOn.value ??= (address: address, chosen: false);
            return _notYet();
          }
          return _notYet('This is another video. Press Open title to go back.');
        }
        _page = address;
        _length = length;
        _reached = position;
        if (!_ready) {
          _ready = true;
          _call('volume', [_volume]);
          _showControls();
        }
        if (event['playing'] == true) _refusing = null;
        needsAttention.value = (_refusing?.elapsed ?? Duration.zero) > _refusal
            ? '$site needs you to press something below to carry on.'
            : null;
        durationMs.value = length * 1000;
        report(
          PlayerSnapshot(
            loaded: true,
            playing: event['playing'] == true,
            buffering: event['buffering'] == true,
            positionMs: position * 1000,
          ),
        );
    }
  }

  @override
  Widget buildView(BuildContext context) => SiteView(
    key: ValueKey(_item?.id),
    initialUrl: _item!.ref,
    script: siteScript(watch: true, expectedMs: _item!.durationMs),
    everyFrame: true,
    interactive: interactive,
    // While the film is on, a page may not wander off to another site.
    mayLeave: () => !_ready || interactive,
    onCreated: (controller) => _controller = controller,
    onPlayerEvent: _receive,
  );
}

/// The shared browser surface for other people's sites, used both for watching
/// and for choosing something to watch.
class SiteView extends StatelessWidget {
  const SiteView({
    required this.initialUrl,
    this.script,
    this.everyFrame = false,
    this.desktopSite = false,
    this.mayLeave,
    this.onCreated,
    this.onPlayerEvent,
    this.onAddress,
    this.interactive = true,
    super.key,
  });

  final String initialUrl;

  /// Connects the page's video to [onPlayerEvent].
  final String? script;

  /// Whether [script] also runs in frames the page takes from other sites.
  final bool everyFrame;

  /// Asks for the site's computer version on phones too.
  final bool desktopSite;

  /// Whether the page may go to another site right now. Null means always.
  final bool Function()? mayLeave;

  /// Whether the page gets clicks and keys.
  final bool interactive;
  final void Function(InAppWebViewController controller)? onCreated;
  final void Function(List<dynamic> arguments)? onPlayerEvent;
  final void Function(Uri address, String? title)? onAddress;

  Future<void> _announce(InAppWebViewController controller, WebUri? url) async {
    if (url == null || onAddress == null) return;
    final title = await controller.getTitle();
    onAddress!(url, title);
  }

  /// Only secure pages, never links into other apps.
  bool _allows(NavigationAction action) {
    final url = action.request.url;
    if (url == null) return false;
    if (!action.isForMainFrame) {
      return const {'https', 'about', 'data', 'blob'}.contains(url.scheme);
    }
    if ('$url' == 'about:blank') return true;
    return url.scheme == 'https' &&
        ((mayLeave?.call() ?? true) || url.host == Uri.parse(initialUrl).host);
  }

  // Copy-protected video needs a real surface on Windows.
  @override
  Widget build(BuildContext context) => Platform.isWindows
      ? NativeSurface(interactive: interactive, child: _page())
      : IgnorePointer(ignoring: !interactive, child: _page());

  Widget _page() => _WhenBrowserReady(
    builder: (context) => InAppWebView(
      webViewEnvironment: WebProfile.environment,
      initialUrlRequest: URLRequest(url: WebUri(initialUrl)),
      initialUserScripts: UnmodifiableListView([
        if (script case final source?)
          UserScript(
            source: source,
            forMainFrameOnly: !everyFrame,
            injectionTime: everyFrame
                ? UserScriptInjectionTime.AT_DOCUMENT_START
                : UserScriptInjectionTime.AT_DOCUMENT_END,
          ),
      ]),
      initialSettings: InAppWebViewSettings(
        mediaPlaybackRequiresUserGesture: false,
        allowsInlineMediaPlayback: true,
        useShouldOverrideUrlLoading: true,
        // Streaming services send phones to their own apps; the desktop site plays
        // in the page. The plugin's own desktop mode garbles the browser's
        // name on Android, so ask the way Chrome's "Desktop site" does.
        userAgent: desktopSite ? WebProfile.desktopAgent : null,
        // Lets test builds show why a site refused something. Never in release.
        isInspectable: !kReleaseMode,
        preferredContentMode: Platform.isAndroid
            ? UserPreferredContentMode.RECOMMENDED
            : UserPreferredContentMode.DESKTOP,
        useWideViewPort: true,
        loadWithOverviewMode: true,
      ),
      onWebViewCreated: (controller) {
        onCreated?.call(controller);
        if (onPlayerEvent != null) {
          controller.addJavaScriptHandler(
            handlerName: 'player',
            callback: onPlayerEvent!,
          );
        }
      },
      // Only the protected-playback permission is granted. In particular a
      // site can never use the camera or microphone.
      onPermissionRequest: (_, request) async {
        final protected = request.resources
            .where((r) => r == PermissionResourceType.PROTECTED_MEDIA_ID)
            .toList();
        return PermissionResponse(
          resources: protected,
          action: protected.isEmpty
              ? PermissionResponseAction.DENY
              : PermissionResponseAction.GRANT,
        );
      },
      shouldOverrideUrlLoading: (_, action) async => _allows(action)
          ? NavigationActionPolicy.ALLOW
          : NavigationActionPolicy.CANCEL,
      onLoadStop: _announce,
      onUpdateVisitedHistory: (controller, url, _) =>
          _announce(controller, url),
    ),
  );
}
