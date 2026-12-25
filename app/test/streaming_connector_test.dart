import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:watchparty/players/streaming_connector.dart';

void main() {
  test('the Android connector matches the streaming script', () {
    expect(
      File(connectorPath).readAsStringSync(),
      streamingConnector(),
      reason: 'Run: dart run tool/write_connector.dart',
    );
  });
}
