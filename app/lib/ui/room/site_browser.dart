import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../players/site_script.dart';
import '../../players/web_players.dart';
import '../../room/media_link.dart';
import '../../room/models.dart';
import '../icons.dart';
import '../kit.dart';
import '../theme.dart';

/// Opens any website and looks for a video on it. The person can sign in, move
/// around the site or press play here before sharing what they found.
class SiteBrowser extends StatefulWidget {
  const SiteBrowser({required this.start, required this.playNow, super.key});
  final MediaItem start;
  final bool playNow;

  @override
  State<SiteBrowser> createState() => _SiteBrowserState();
}

class _SiteBrowserState extends State<SiteBrowser> {
  InAppWebViewController? _page;
  late String _site = widget.start.site!;
  MediaItem? _found;
  bool _live = false;
  bool _looking = true;
  Timer? _patience;

  @override
  void initState() {
    super.initState();
    _lookAgain();
  }

  @override
  void dispose() {
    _patience?.cancel();
    super.dispose();
  }

  void _lookAgain() {
    _patience?.cancel();
    _patience = Timer(const Duration(seconds: 7), () {
      if (mounted) setState(() => _looking = false);
    });
    _looking = true;
  }

  void _onAddress(Uri address, String? _) {
    if (!mounted) return;
    setState(() {
      _site = address.host.replaceFirst(RegExp(r'^www\.'), '');
      _found = null;
      _lookAgain();
    });
  }

  /// What the page's own script says. A page can say anything, so only the
  /// address and a tidy title are used.
  void _onEvent(List<dynamic> arguments) {
    final event = arguments.firstOrNull;
    if (!mounted || event is! Map) return;
    final address = Uri.tryParse('${event['address']}');
    final length = event['duration'];
    final found = event['event'] == 'position' && address != null && length is num
        ? _item(address, '${event['name'] ?? ''}', length.toDouble())
        : null;
    final live = event['live'] == true;
    if (found?.ref == _found?.ref &&
        found?.title == _found?.title &&
        found?.durationMs == _found?.durationMs &&
        live == _live) {
      return;
    }
    setState(() {
      _found = found;
      _live = live;
    });
  }

  static MediaItem? _item(Uri address, String title, double seconds) {
    // YouTube and the streaming services have better players of their own.
    final item = parseMediaLink('$address');
    if (item == null || !seconds.isFinite || seconds < 1 || seconds > 86400) return null;
    final name = tidyTitle(title, item.site ?? '');
    if (item.provider != MediaProvider.web) return name.isEmpty ? item : item.named(name);
    return MediaItem(
      provider: item.provider,
      ref: item.ref,
      title: name.isEmpty ? item.title : name,
      durationMs: seconds * 1000,
    );
  }

  String get _status {
    if (_found case final found?) {
      final length = found.durationMs;
      return length == null ? found.title : '${found.title} · ${_clock(length)}';
    }
    if (_live) return "This video is live, and live videos can't be kept in step yet.";
    return _looking
        ? 'Looking for a video…'
        : 'No video yet. Open the page it is on, sign in if you need to, or press play.';
  }

  static String _clock(double ms) {
    final t = Duration(milliseconds: ms.round());
    String two(int n) => n.toString().padLeft(2, '0');
    final rest = '${two(t.inMinutes % 60)}:${two(t.inSeconds % 60)}';
    return t.inHours > 0 ? '${t.inHours}:$rest' : rest;
  }

  Future<void> _back() async {
    final page = _page;
    if (page != null && await page.canGoBack()) return page.goBack();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            WindowBar(
              leading: [
                IconButton(
                  tooltip: 'Close website',
                  icon: const Icon(Ic.close),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                IconButton(
                  tooltip: 'Previous page',
                  icon: const Icon(Ic.back),
                  onPressed: _back,
                ),
                const SizedBox(width: 6),
              ],
              title: Row(
                children: [
                  const Icon(Ic.lock, size: 14, color: Palette.muted),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      _site,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Type.heading,
                    ),
                  ),
                ],
              ),
              trailing: [
                FilledButton(
                  style: slim,
                  onPressed: found == null ? null : () => Navigator.pop(context, found),
                  child: Text(widget.playNow ? 'Watch this together' : 'Add to queue'),
                ),
                const SizedBox(width: 6),
              ],
            ),
            Semantics(
              liveRegion: true,
              child: Container(
                width: double.infinity,
                constraints: const BoxConstraints(minHeight: 40),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                decoration: const BoxDecoration(
                  color: Palette.raised,
                  border: Border.symmetric(horizontal: BorderSide(color: Palette.hairline)),
                ),
                child: Row(
                  children: [
                    SizedBox.square(
                      dimension: 18,
                      child: found != null
                          ? const Icon(Ic.check, size: 18, color: Palette.good)
                          : _looking && !_live
                              ? const Center(child: Spinner(size: 14))
                              : const Icon(Ic.film, size: 17, color: Palette.butter),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _status,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Type.label,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: SiteView(
                initialUrl: widget.start.ref,
                script: siteScript(),
                everyFrame: true,
                onCreated: (page) => _page = page,
                onAddress: _onAddress,
                onPlayerEvent: _onEvent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Drops the site's own name from the end of a page title.
@visibleForTesting
String tidyTitle(String title, String site) {
  final clean = title.replaceAll(RegExp(r'\s+'), ' ').trim();
  final match = RegExp(r'^(.{3,}?)\s+[|\-–—·]\s+([^|–—·]{2,40})$').firstMatch(clean);
  if (match == null) return clean;
  String plain(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  final last = plain(match[2]!);
  final name = plain(site.split('.').reversed.skip(1).firstOrNull ?? '');
  return name.isNotEmpty && (last.contains(name) || last.length > 3 && name.contains(last))
      ? match[1]!
      : clean;
}
