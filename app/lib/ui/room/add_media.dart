import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../app_model.dart';
import '../../players/file_fingerprint.dart';
import '../../players/player_factory.dart';
import '../../players/gecko_site.dart';
import '../../players/streaming_script.dart';
import '../../players/web_players.dart';
import '../../room/media_link.dart';
import '../../room/models.dart';
import '../icons.dart';
import '../kit.dart';
import '../theme.dart';
import 'site_browser.dart';

Future<MediaItem?> showAddMedia(
  BuildContext context,
  LocalFiles files,
  AppModel model, {
  required bool playNow,
}) => showPanel<MediaItem>(
  context,
  (_) => _AddMedia(files: files, model: model, playNow: playNow),
);

class _AddMedia extends StatefulWidget {
  const _AddMedia({
    required this.files,
    required this.model,
    required this.playNow,
  });
  final bool playNow;
  final LocalFiles files;
  final AppModel model;

  @override
  State<_AddMedia> createState() => _AddMediaState();
}

class _AddMediaState extends State<_AddMedia> {
  final _link = TextEditingController();
  String? _error;
  bool _reading = false;

  /// What the pasted link turned out to be, shown before it is used.
  MediaItem? _found;

  void _typed(String text) => setState(() {
        _error = null;
        _found = parseMediaLink(text);
      });

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  bool _usable(MediaItem? item) =>
      item != null && (item.provider != MediaProvider.web || widget.model.websitesEnabled);

  /// A website is opened first, to find the video on it.
  Future<void> _openSite(MediaItem start) async {
    final item = await Navigator.of(context).push<MediaItem>(
      MaterialPageRoute(
        builder: (_) => SiteBrowser(start: start, playNow: widget.playNow),
      ),
    );
    if (item == null || !mounted) return;
    if (item.provider == MediaProvider.web) await widget.model.trustSite(item);
    if (mounted) Navigator.pop(context, item);
  }

  Future<void> _useLink() async {
    if (_link.text.trim().isEmpty) return;
    final item = parseMediaLink(_link.text);
    if (item == null || !_usable(item)) {
      setState(
        () => _error = "That can't be opened. Copy the address of the page the video is on.",
      );
      return;
    }
    if (_reading) return;
    if (item.provider == MediaProvider.web) return _openSite(item);
    setState(() => _reading = true);
    final named = await withTitle(item);
    if (mounted) Navigator.pop(context, named);
  }

  Future<void> _useFile() async {
    final path = await pickVideo();
    if (path == null || !mounted) return;
    setState(() {
      _reading = true;
      _error = null;
    });
    try {
      final print = await fingerprintFile(path);
      widget.files.remember(print.hash, path);
      if (!mounted) return;
      Navigator.pop(
        context,
        MediaItem(
          provider: MediaProvider.file,
          ref: print.hash,
          sizeBytes: print.size,
          title: titleFromFileName(path.split(RegExp(r'[\\/]')).last),
        ),
      );
    } on Object {
      if (mounted) {
        setState(() {
          _reading = false;
          _error = "Couldn't read that file. Try another one.";
        });
      }
    }
  }

  Future<bool> _acceptNotice() async {
    if (await widget.model.streamingNoticeAccepted()) return true;
    if (!mounted) return false;
    final accepted = await showPanel<bool>(
      context,
      (context) => Panel(
        title: 'Before you use a streaming service',
        width: 440,
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('I understand'),
          ),
        ],
        child: Column(
          children: [
            for (final (icon, text) in const [
              (
                Ic.user,
                "You sign in on the service's own website, inside this app. "
                    'Everyone here needs their own account and access to the same title.',
              ),
              (Ic.shield, 'We never see your password.'),
              (
                Ic.warning,
                "We aren't connected to or approved by these services. A title may "
                    'sometimes not work, and their terms apply to you.',
              ),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(icon, size: 18, color: Palette.soft),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Text(text, style: Type.body)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
    if (accepted != true) return false;
    await widget.model.acceptStreamingNotice();
    return true;
  }

  Future<void> _browse(StreamingService service) async {
    if (GeckoSite.refused(service)) {
      await _explainRefusal(service);
      return;
    }
    if (!await _acceptNotice() || !mounted) return;
    final item = await Navigator.of(context).push<MediaItem>(
      MaterialPageRoute(builder: (_) => StreamingBrowser(service: service)),
    );
    if (item != null && mounted) Navigator.pop(context, item);
  }

  /// Said before anyone signs in for nothing.
  Future<void> _explainRefusal(StreamingService service) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('${service.label} needs a computer'),
      content: Text(
        '${service.label} does not let other apps play it on phones. Someone '
        'on Windows can start it in this room. You can chat and talk from here.',
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('OK'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final found = _found;
    return Panel(
      title: widget.playNow ? 'What are we watching?' : 'Add to queue',
      width: 480,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _link,
            // On a phone the keyboard would cover the services below.
            autofocus: !isNarrow(context),
            keyboardType: TextInputType.url,
            onChanged: _typed,
            onSubmitted: (_) => _useLink(),
            decoration: InputDecoration(
              hintText: 'Paste a link from any website',
              errorText: _error,
              prefixIcon: const Padding(
                padding: EdgeInsets.only(left: 12, right: 9),
                child: Icon(Ic.link, size: 18),
              ),
              prefixIconConstraints: const BoxConstraints(),
            ),
          ),
          if (found != null && _usable(found)) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
              decoration: BoxDecoration(
                color: Palette.raised,
                borderRadius: Shape.control,
                border: Border.all(color: Palette.hairline),
              ),
              child: Row(
                children: [
                  Cover.of(found, width: 64),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          found.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Type.label,
                        ),
                        Text(
                          found.provider == MediaProvider.web
                              ? "We'll look for the video on this page"
                              : found.sourceLabel,
                          style: Type.small,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: slim,
                    onPressed: _reading ? null : _useLink,
                    child: _reading
                        ? const Spinner(size: 14)
                        : Text(
                            found.provider == MediaProvider.web
                                ? 'Open'
                                : widget.playNow
                                    ? 'Play'
                                    : 'Add',
                          ),
                  ),
                ],
              ),
            ),
          ],
          if (widget.model.streamingEnabled) ...[
            const SizedBox(height: 22),
            const Text('Streaming services', style: Type.heading),
            const Text('Everyone signs in to their own account.', style: Type.small),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, box) {
                final columns = box.maxWidth >= 400 ? 3 : 2;
                final width = (box.maxWidth - 8 * (columns - 1)) / columns;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final service in StreamingService.values)
                      SizedBox(
                        width: width,
                        child: _ServiceButton(
                          service: service,
                          onTap: () => _browse(service),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
          const SizedBox(height: 22),
          const Text('Your own video', style: Type.heading),
          const Text(
            'Each friend needs the same file. Nothing is uploaded.',
            style: Type.small,
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _reading ? null : _useFile,
            icon: _reading && found == null
                ? const Spinner(size: 14)
                : const Icon(Ic.folder),
            label: const Text('Choose a file'),
          ),
        ],
      ),
    );
  }
}

class _ServiceButton extends StatelessWidget {
  const _ServiceButton({required this.service, required this.onTap});
  final StreamingService service;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (paper, ink) = switch (service) {
      StreamingService.netflix => (const Color(0xFFD90A14), Colors.white),
      StreamingService.prime => (const Color(0xFF1467D8), Colors.white),
      StreamingService.disney => (const Color(0xFF14296B), const Color(0xFFCFE4FF)),
      StreamingService.max => (const Color(0xFFEDE6E0), Palette.onButter),
      StreamingService.hulu => (const Color(0xFF1CE783), const Color(0xFF04240F)),
      StreamingService.crunchyroll => (const Color(0xFFFF7A22), const Color(0xFF2E0E00)),
    };
    const corner = RoundedRectangleBorder(borderRadius: Shape.control);
    return FilledButton(
      onPressed: onTap,
      style: ButtonStyle(
        alignment: Alignment.bottomLeft,
        shape: const WidgetStatePropertyAll(corner),
        minimumSize: const WidgetStatePropertyAll(Size(0, 64)),
        padding: const WidgetStatePropertyAll(EdgeInsets.fromLTRB(13, 10, 10, 11)),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.hovered)
              ? Color.lerp(paper, Colors.white, 0.14)!
              : paper,
        ),
        foregroundColor: WidgetStatePropertyAll(ink),
        textStyle: WidgetStatePropertyAll(Type.title.copyWith(fontSize: 16)),
      ),
      child: Text(service.label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }
}

/// Lets someone sign in to a service and open the title they want to share.
class StreamingBrowser extends StatefulWidget {
  const StreamingBrowser({required this.service, super.key});
  final StreamingService service;

  @override
  State<StreamingBrowser> createState() => _StreamingBrowserState();
}

class _StreamingBrowserState extends State<StreamingBrowser> {
  MediaItem? _found;
  InAppWebViewController? _page;
  GeckoPage? _gecko;
  Uri? _address;
  late final _asking = Timer.periodic(const Duration(seconds: 1), (_) => _askName());

  @override
  void initState() {
    super.initState();
    _asking;
  }

  @override
  void dispose() {
    _asking.cancel();
    super.dispose();
  }

  void _onAddress(Uri address, String? pageTitle) {
    if (!mounted) return;
    _address = address;
    final found = streamingTitle(widget.service, address, pageTitle);
    // The same title again: keep a name already learned from the page.
    if (found != null && found.ref == _found?.ref) return;
    setState(() => _found = found);
  }

  /// Friends should see what was picked, not just which service it is on.
  Future<void> _askName() async {
    final address = _address;
    if (_found == null || address == null) return;
    // Its answer arrives as an event.
    if (_gecko case final page?) return page.askName();
    _onName(address, await _page?.evaluateJavascript(source: streamingName));
  }

  void _onName(Uri? address, Object? name) {
    if (!mounted || address == null || address != _address) return;
    if (name is! String || name.isEmpty) return;
    final found = streamingTitle(widget.service, address, name);
    if (found?.title != _found?.title) setState(() => _found = found);
  }

  @override
  Widget build(BuildContext context) {
    final service = widget.service;
    final found = _found;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            WindowBar(
              leading: [
                IconButton(
                  tooltip: 'Back',
                  icon: const Icon(Ic.back),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 6),
              ],
              title: Text.rich(
                TextSpan(
                  text: service.label,
                  children: [
                    if (!isNarrow(context))
                      TextSpan(
                        text: found == null
                            ? '    Open a title to share it with the room'
                            : '    ${found.title}',
                        style: Type.label.copyWith(
                          color: Palette.muted,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Type.heading,
              ),
              trailing: [
                FilledButton(
                  style: slim,
                  onPressed: found == null ? null : () => Navigator.pop(context, found),
                  child: Text(found == null ? 'Open a title' : 'Watch this together'),
                ),
                const SizedBox(width: 6),
              ],
            ),
            const Divider(),
            Expanded(
              child: GeckoSite.supported
                  ? GeckoSite(
                      initialUrl: service.home,
                      watching: false,
                      onCreated: (page) => _gecko = page,
                      onAddress: _onAddress,
                      onEvent: (event) {
                        if (event['event'] == 'name') _onName(_address, event['name']);
                      },
                    )
                  : SiteView(
                      initialUrl: service.home,
                      desktopSite: true,
                      onCreated: (page) => _page = page,
                      onAddress: _onAddress,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Recognises the address of one playable title, as opposed to a menu page.
MediaItem? streamingTitle(
  StreamingService service,
  Uri address,
  String? pageTitle,
) {
  if (!service.owns(address)) return null;
  final path = address.path;
  final pattern = switch (service) {
    StreamingService.netflix => RegExp(r'^(?:/[a-z-]{2,5})?/watch/(\d+)'),
    StreamingService.prime => RegExp(r'/(?:detail|gp/video/detail|dp)/'),
    StreamingService.disney => RegExp(r'/play/'),
    StreamingService.max => RegExp(r'/video/watch/'),
    StreamingService.hulu => RegExp(r'^/watch/'),
    StreamingService.crunchyroll => RegExp(r'/watch/'),
  };
  final match = pattern.firstMatch(path);
  if (match == null) return null;

  // Query text can carry account and tracking details, so it is not shared.
  final ref = service == StreamingService.netflix
      ? 'https://www.netflix.com/watch/${match[1]}'
      : Uri(scheme: 'https', host: address.host, path: path).toString();
  final title = (pageTitle ?? '')
      .replaceAll(
        RegExp(
          r'\s*[|\-–]\s*(Netflix|Prime Video|Disney\+|Max|Hulu|Crunchyroll).*$',
        ),
        '',
      )
      .trim();
  return MediaItem(
    provider: MediaProvider.streaming,
    service: service,
    ref: ref,
    // Until a page has opened, its title is its address.
    title: title.isEmpty ||
            title == service.label ||
            title.startsWith(RegExp(r'https?://|www\.'))
        ? '${service.label} title'
        : title.length > 200
        ? title.substring(0, 200)
        : title,
  );
}
