import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import 'app_model.dart';
import 'players/web_players.dart';
import 'room/api.dart';
import 'room/media_link.dart';
import 'ui/home_screen.dart';
import 'ui/platform.dart';
import 'ui/theme.dart';
import 'ui/welcome_screen.dart';

/// Set for each environment with --dart-define=SERVER_URL=https://…
const _server = String.fromEnvironment(
  'SERVER_URL',
  defaultValue: 'http://localhost:8787',
);

Future<void> main() => runWatchParty();

/// [profile] keeps separate identities on one computer, for testing.
Future<void> runWatchParty({String profile = ''}) async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  if (isDesktop) {
    await windowManager.ensureInitialized();
    // On a small laptop screen the taskbar would cover the controls.
    final screen = await screenRetriever.getPrimaryDisplay();
    final free = screen.visibleSize ?? screen.size;
    await windowManager.waitUntilReadyToShow(
      WindowOptions(
        size: Size(min(1280, free.width), min(800, free.height)),
        minimumSize: const Size(420, 560),
        center: true,
        backgroundColor: Palette.room,
        title: 'WatchParty',
        // The app draws its own top edge.
        titleBarStyle: TitleBarStyle.hidden,
        windowButtonVisibility: false,
      ),
      () async {
        await windowManager.show();
        await windowManager.focus();
      },
    );
  }
  LicenseRegistry.addLicense(() async* {
    for (final (name, file) in const [
      ('Mona Sans', 'mona'),
      ('Phosphor Icons', 'phosphor'),
      ('Film stills', 'stills'),
    ]) {
      yield LicenseEntryWithLineBreaks(
        [name],
        await rootBundle.loadString('assets/licenses/$file.txt'),
      );
    }
  });
  final support = await getApplicationSupportDirectory();
  WebProfile.prepare('${support.path}${Platform.pathSeparator}browser$profile');

  final model = AppModel(Api(Uri.parse(_server)), profileKey: 'profile$profile');
  AppLinks().uriLinkStream.listen((uri) {
    final invite = Api.inviteFrom('$uri');
    if (invite != null) model.openInvite(invite);
  }, onError: (_) {});
  if (Platform.isAndroid) unawaited(_receiveShares(model));
  unawaited(model.start());
  await _loadPictures();
  runApp(WatchPartyApp(model: model));
}

/// Text shared from other Android apps, such as YouTube.
Future<void> _receiveShares(AppModel model) async {
  const channel = MethodChannel('watchparty/share');
  Future<void> open(String? text) async {
    final item = text == null ? null : parseMediaLink(text);
    if (item != null) model.openMedia(await withTitle(item));
  }

  channel.setMethodCallHandler((call) async {
    if (call.method == 'shared') await open(call.arguments as String?);
  });
  await open(await channel.invokeMethod<String>('take'));
}

class WatchPartyApp extends StatelessWidget {
  const WatchPartyApp({required this.model, super.key});
  final AppModel model;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'WatchParty',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        home: ListenableBuilder(
          listenable: model,
          builder: (context, _) => !model.ready
              ? const Scaffold()
              : model.profile == null
                  ? WelcomeScreen(model: model)
                  : HomeScreen(model: model),
        ),
      );
}

/// The first screens open complete, not with their pictures arriving after.
Future<void> _loadPictures() => Future.wait([
      for (final name in ['friends', 'spring']) _load(AssetImage('assets/art/$name.webp')),
    ]).timeout(const Duration(milliseconds: 600), onTimeout: () => const []);

Future<void> _load(ImageProvider image) {
  final done = Completer<void>();
  image.resolve(ImageConfiguration.empty).addListener(ImageStreamListener(
        (_, _) => done.isCompleted ? null : done.complete(),
        onError: (_, _) => done.isCompleted ? null : done.complete(),
      ));
  return done.future;
}
