// Writes the streaming script into the Android app, for the Firefox engine.
// Run after changing lib/players/streaming_script.dart: dart run tool/write_connector.dart
import 'dart:io';

import 'package:watchparty/players/streaming_connector.dart';

void main() => File(connectorPath).writeAsStringSync(streamingConnector());
