import 'dart:convert';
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

  // Raw socket: the test binding stubs HttpClient with 400s.
  Future<int> probeStatus(int port) async {
    final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
    try {
      socket.write('GET /unknown HTTP/1.0\r\n\r\n');
      final head = await utf8.decoder.bind(socket).first;
      return int.parse(head.split(' ')[1]);
    } finally {
      socket.destroy();
    }
  }

  Future<AudioPlayer> startedPlayer() async {
    final player = AudioPlayer(activateAudioSession: (_) async => true);
    addTearDown(player.dispose);
    await player.debugEnsureProxyRunning();
    return player;
  }

  test(
    'silent kill closes the socket and the next ensure rebinds in place',
    () async {
      final player = await startedPlayer();
      final port = player.debugProxyState.port!;
      expect(await accepts(port), isTrue);
      await player.debugKillProxy();
      expect(await accepts(port), isFalse);
      expect(player.debugProxyState.running, isTrue);
      expect(player.debugProxyState.port, port); // no HttpException from port
      await player.debugEnsureProxyRunning();
      expect(player.debugProxyState.running, isTrue);
      expect(player.debugProxyState.port, port);
      expect(await probeStatus(port), HttpStatus.notFound);
    },
  );

  test('dispose during an in-flight rebind leaves no listener', () async {
    final player = AudioPlayer(activateAudioSession: (_) async => true);
    await player.debugEnsureProxyRunning();
    final port = player.debugProxyState.port!;
    await player.debugKillProxy();
    final ensuring = player.debugEnsureProxyRunning();
    await player.dispose();
    await ensuring.catchError((Object _) {});
    expect(await accepts(port), isFalse);
  });

  test('a taken old port falls back to a new answering port', () async {
    final player = await startedPlayer();
    final port = player.debugProxyState.port!;
    await player.debugKillProxy();
    final squatter = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      port,
    );
    addTearDown(squatter.close);
    await player.debugEnsureProxyRunning();
    final fresh = player.debugProxyState.port!;
    expect(fresh, isNot(port));
    expect(await probeStatus(fresh), HttpStatus.notFound);
  });

  test(
    'concurrent ensures after a kill all complete on a live proxy',
    () async {
      final player = await startedPlayer();
      await player.debugKillProxy();
      await Future.wait([
        for (var i = 0; i < 5; i++) player.debugEnsureProxyRunning(),
      ]);
      expect(player.debugProxyState.running, isTrue);
      expect(
        await probeStatus(player.debugProxyState.port!),
        HttpStatus.notFound,
      );
    },
  );

  test(
    'a healthy proxy keeps its port and open clients across probes',
    () async {
      final player = await startedPlayer();
      final port = player.debugProxyState.port!;
      final client = await Socket.connect(InternetAddress.loopbackIPv4, port);
      addTearDown(client.destroy);
      final reply = utf8.decoder.bind(client).first;
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      await player.debugEnsureProxyRunning(); // probes: > 1 s since the start
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      await player.debugEnsureProxyRunning();
      expect(player.debugProxyState.port, port);
      client.write('GET /unknown HTTP/1.0\r\n\r\n');
      expect(await reply, contains(' 404'));
    },
  );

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
