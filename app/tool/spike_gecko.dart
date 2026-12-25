// Shows the streaming engine alone, for trying a service on a phone.
import 'package:flutter/material.dart';
import 'package:watchparty/players/gecko_site.dart';

void main() => runApp(const MaterialApp(home: _Spike()));

class _Spike extends StatefulWidget {
  const _Spike();
  @override
  State<_Spike> createState() => _SpikeState();
}

class _SpikeState extends State<_Spike> {
  static const _pages = {
    'DRM':
        'https://shaka-player-demo.appspot.com/demo/#audiolang=en-US;asset='
        'https://storage.googleapis.com/shaka-demo-assets/angel-one-widevine/dash.mpd;play',
    'NETFLIX': 'https://www.netflix.com/browse',
    'PRIME': 'https://www.primevideo.com/',
  };
  GeckoPage? _page;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          Row(
            children: [
              for (final e in _pages.entries)
                TextButton(
                  onPressed: () => _page?.load(e.value),
                  child: Text(e.key),
                ),
            ],
          ),
          Expanded(
            child: GeckoSite(
              initialUrl: _pages['DRM']!,
              watching: true,
              onCreated: (page) => _page = page,
              // ignore: avoid_print
              onAddress: (a, t) => print('AT ${a.host}${a.path} · $t'),
              // ignore: avoid_print
              onEvent: (e) => print('EVENT $e'),
            ),
          ),
        ],
      ),
    ),
  );
}
