import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/library/data/annotation_sync_dispatcher.dart';
import 'package:navis/src/features/library/presentation/star_sync_dispatch_provider.dart';
import 'package:navis/src/providers/app_providers.dart';

class _Dispatcher extends Fake implements AnnotationSyncDispatcher {
  int reachable = 0;

  @override
  Future<void> serverReachable() async => reachable++;
}

class _Reachability extends ServerReachabilityController {
  new(this._initial);

  final ServerReachabilityStatus _initial;

  @override
  ServerReachabilityState build() => ServerReachabilityState(status: _initial);

  void emit(ServerReachabilityStatus status) =>
      state = ServerReachabilityState(status: status);
}

void main() {
  for (final initial in [
    ServerReachabilityStatus.checking,
    ServerReachabilityStatus.online,
  ]) {
    test('tells the dispatcher each time the server comes online, starting '
        '${initial.name}', () {
      final dispatcher = _Dispatcher();
      final reachability = _Reachability(initial);
      final container = ProviderContainer(
        overrides: [
          annotationSyncDispatcherProvider.overrideWithValue(dispatcher),
          serverReachabilityControllerProvider.overrideWith(() => reachability),
          serverConfigStateProvider.overrideWithValue(
            const AsyncValue.data(null),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(starSyncDispatchControllerProvider, (_, _) {});
      var expected = initial == ServerReachabilityStatus.online ? 1 : 0;
      expect(dispatcher.reachable, expected);

      reachability.emit(ServerReachabilityStatus.offline);
      reachability.emit(ServerReachabilityStatus.online);
      reachability.emit(ServerReachabilityStatus.online);

      expect(dispatcher.reachable, ++expected);
    });
  }
}
