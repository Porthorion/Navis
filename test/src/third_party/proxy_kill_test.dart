import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<bool> accepts(int port) async {
    try {
      final s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(seconds: 2),
      );
      s.destroy();
      return true;
    } on Object {
      return false;
    }
  }

  test('silent kill closes the socket but keeps running == true', () async {
    final player = AudioPlayer(activateAudioSession: (_) async => true);
    addTearDown(player.dispose);
    expect(player.debugProxyState.running, isFalse);
    await player.debugEnsureProxyRunning();
    final port = player.debugProxyState.port!;
    expect(await accepts(port), isTrue);
    await player.debugKillProxy();
    expect(await accepts(port), isFalse);
    expect(player.debugProxyState.running, isTrue);
    // ensureRunning is a no-op while the flag lies: the #527 hypothesis.
    await player.debugEnsureProxyRunning();
    expect(await accepts(port), isFalse);
  });

  test('notified kill clears running and the next ensure rebinds', () async {
    final player = AudioPlayer(activateAudioSession: (_) async => true);
    addTearDown(player.dispose);
    await player.debugEnsureProxyRunning();
    final port = player.debugProxyState.port!;
    await player.debugKillProxy(notified: true);
    expect(player.debugProxyState.running, isFalse);
    await player.debugEnsureProxyRunning();
    expect(player.debugProxyState.running, isTrue);
    expect(await accepts(player.debugProxyState.port!), isTrue);
    expect(port, isNonZero);
  });
}
