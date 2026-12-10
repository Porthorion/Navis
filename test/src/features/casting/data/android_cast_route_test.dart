import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/android_cast_route.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  Object? Function(MethodCall call) reply = (_) => null;
  late AndroidCastRoute route;

  setUp(() {
    calls.clear();
    reply = (_) => null;
    messenger.setMockMethodCallHandler(AndroidCastRoute.channel, (call) async {
      calls.add(call);
      return reply(call);
    });
    route = AndroidCastRoute();
    addTearDown(() {
      route.dispose();
      messenger.setMockMethodCallHandler(AndroidCastRoute.channel, null);
    });
  });

  Future<Object?> fromNative(String method, [Object? args]) async {
    Object? result;
    await messenger.handlePlatformMessage(
      AndroidCastRoute.channel.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
      (data) => result = data,
    );
    return result;
  }

  test('update sends the name and volume, clear sends clear', () async {
    route.update((name: 'Living Room', volume: 40));
    route.update(null);
    await route.settled;
    expect(calls.map((c) => c.method), ['update', 'clear']);
    expect(calls.first.arguments, {'name': 'Living Room', 'volume': 40});
    expect(calls.last.arguments, isNull);
  });

  test('duplicates are dropped, a clear with nothing shown is too', () async {
    route.update(null);
    route.update((name: 'A', volume: 10));
    route.update((name: 'A', volume: 10));
    route.update((name: 'A', volume: 11));
    route.update((name: 'B', volume: 11));
    route.update(null);
    route.update(null);
    await route.settled;
    expect(calls.map((c) => '${c.method}:${c.arguments}'), [
      'update:{name: A, volume: 10}',
      'update:{name: A, volume: 11}',
      'update:{name: B, volume: 11}',
      'clear:null',
    ]);
  });

  test('a platform error does not break later calls', () async {
    reply = (_) => throw PlatformException(code: 'boom');
    route.update((name: 'A', volume: 1));
    await route.settled;
    reply = (_) => null;
    route.update((name: 'A', volume: 2));
    await route.settled;
    expect(calls.length, 2);
  });

  test('a failed call is retried by the next identical update', () async {
    reply = (_) => throw PlatformException(code: 'boom');
    route.update((name: 'A', volume: 1));
    await route.settled;
    reply = (_) => throw MissingPluginException('gone');
    route.update((name: 'A', volume: 1));
    await route.settled;
    reply = (_) => null;
    route.update((name: 'A', volume: 1));
    route.update((name: 'A', volume: 1));
    await route.settled;
    expect(calls.map((c) => c.method), ['update', 'update', 'update']);
  });

  test('a failure of an older state does not forget a newer one', () async {
    reply = (c) =>
        c.arguments['volume'] == 1 ? throw PlatformException(code: 'x') : null;
    route.update((name: 'A', volume: 1));
    route.update((name: 'A', volume: 2));
    await route.settled;
    route.update((name: 'A', volume: 2));
    await route.settled;
    expect(calls.length, 2);
  });

  test('no native handler (MissingPluginException) is swallowed', () async {
    messenger.setMockMethodCallHandler(AndroidCastRoute.channel, null);
    route.update((name: 'A', volume: 1));
    route.update(null);
    await route.settled;
  });

  test('setVolume from the system goes to onSet', () async {
    final set = <int>[];
    route.onSet = set.add;
    await fromNative('setVolume', 40);
    expect(set, [40]);
  });

  test('released goes to onReleased and the next update shows again', () async {
    var released = 0;
    route.onReleased = () => released++;
    route.update((name: 'A', volume: 10));
    await fromNative('released');
    expect(released, 1);
    route.update((name: 'A', volume: 10));
    await route.settled;
    expect(calls.map((c) => c.method), ['update', 'update']);
  });

  test(
    'a clear after a release is still sent, ending with native cleared',
    () async {
      route.onReleased = () => route.update(null);
      route.update((name: 'A', volume: 10));
      route.update((name: 'A', volume: 11));
      await fromNative('released');
      await route.settled;
      expect(calls.map((c) => c.method), ['update', 'update', 'clear']);
    },
  );

  test('an unknown method is not implemented', () async {
    expect(await fromNative('nope'), isNull);
  });
}
