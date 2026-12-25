import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:watchparty/call/device_switch.dart';

void main() {
  test('pressing off while the microphone starts leaves it off', () async {
    final starting = Completer<void>();
    final applied = <bool>[];
    final mic = DeviceSwitch(
      (on) async {
        applied.add(on);
        if (on) await starting.future;
      },
      onChanged: () {},
      onFailed: () {},
    );

    final first = mic.set(true);
    expect(mic.on, true, reason: 'the button reacts at once');
    expect(mic.busy, true);
    await mic.set(false);
    expect(mic.on, false);
    starting.complete();
    await first;
    expect(applied, [true, false]);
    expect((mic.on, mic.busy), (false, false));
  });

  test('it stays shown as on until it is really off', () async {
    final stopping = Completer<void>();
    final mic = DeviceSwitch(
      (on) async {
        if (!on) await stopping.future;
      },
      onChanged: () {},
      onFailed: () {},
    );
    await mic.set(true);
    final off = mic.set(false);
    expect((mic.on, mic.busy), (true, true));
    stopping.complete();
    await off;
    expect(mic.on, false);
  });

  test('a device that fails is reported once and shown as off', () async {
    var failed = 0;
    final camera = DeviceSwitch(
      (_) async => throw StateError('none'),
      onChanged: () {},
      onFailed: () => failed++,
    );
    await camera.set(true);
    expect((camera.on, camera.busy, failed), (false, false, 1));
  });

  test('leaving while it starts forgets it', () async {
    final starting = Completer<void>();
    final mic = DeviceSwitch(
      (_) => starting.future,
      onChanged: () {},
      onFailed: () {},
    );
    final first = mic.set(true);
    mic.reset();
    starting.complete();
    await first;
    expect((mic.on, mic.busy), (false, false));
  });
}
