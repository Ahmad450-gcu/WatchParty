import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../room/models.dart';

/// Talks to one page shown by [GeckoSite].
class GeckoPage {
  GeckoPage._(int id) : _channel = MethodChannel('watchparty/gecko_$id');
  final MethodChannel _channel;

  Future<void> _send(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on PlatformException {
      // The page is closing.
    } on MissingPluginException {
      // The page has closed.
    }
  }

  Future<void> load(String url) => _send('load', url);

  /// Runs one of the page's `window.party` functions.
  Future<void> call(String function, List<Object?> arguments) =>
      _send('call', [function, arguments]);

  /// Asks what is playing. The answer arrives as a `name` event.
  Future<void> askName() => _send('name');
}

/// A streaming service in Firefox's engine, on Android.
class GeckoSite extends StatelessWidget {
  const GeckoSite({
    required this.initialUrl,
    required this.watching,
    this.onCreated,
    this.onEvent,
    this.onAddress,
    super.key,
  });

  final String initialUrl;

  /// Whether the page's player follows the room, rather than being browsed.
  final bool watching;
  final void Function(GeckoPage page)? onCreated;
  final void Function(Map<String, dynamic> event)? onEvent;
  final void Function(Uri address, String? title)? onAddress;

  static const _type = 'watchparty/gecko';

  static bool get supported => defaultTargetPlatform == TargetPlatform.android;

  /// Whether [service] refuses to play in any browser on this device. Netflix
  /// turns Android phones away on its phone site ("You need the Netflix app"),
  /// and refuses titles when they ask for the desktop site.
  static bool refused(StreamingService service) =>
      supported && service == StreamingService.netflix;

  static Future<void> signOutEverywhere() =>
      const MethodChannel(_type).invokeMethod<void>('clear');

  void _connect(int id) {
    final page = GeckoPage._(id);
    Uri? address;
    page._channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'event':
          final event = jsonDecode(call.arguments as String);
          if (event is Map<String, dynamic>) onEvent?.call(event);
        case 'address':
          address = Uri.tryParse(call.arguments as String);
          if (address case final to?) onAddress?.call(to, null);
        case 'title':
          if (address case final to?) {
            onAddress?.call(to, call.arguments as String?);
          }
      }
    });
    onCreated?.call(page);
  }

  // Protected video needs a real surface, which only this kind of view keeps.
  @override
  Widget build(BuildContext context) => PlatformViewLink(
    viewType: _type,
    surfaceFactory: (context, controller) => AndroidViewSurface(
      controller: controller as AndroidViewController,
      gestureRecognizers: const {
        Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
      },
      hitTestBehavior: PlatformViewHitTestBehavior.opaque,
    ),
    onCreatePlatformView: (params) =>
        PlatformViewsService.initExpensiveAndroidView(
            id: params.id,
            viewType: _type,
            layoutDirection: TextDirection.ltr,
            creationParams: {'url': initialUrl, 'watching': watching},
            creationParamsCodec: const StandardMessageCodec(),
            onFocus: () => params.onFocusChanged(true),
          )
          ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
          ..addOnPlatformViewCreatedListener(_connect)
          ..create(),
  );
}
