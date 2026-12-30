import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

final listenBrainzFeedbackDispatchControllerProvider =
    NotifierProvider.autoDispose<ListenBrainzFeedbackDispatchController, int>(
      ListenBrainzFeedbackDispatchController.new,
    );

class ListenBrainzFeedbackDispatchController extends Notifier<int> {
  ServerReachabilityStatus? _lastReachabilityStatus;

  @override
  int build() {
    _lastReachabilityStatus = ref
        .read(serverReachabilityControllerProvider)
        .status;

    ref.listen<ServerReachabilityState>(serverReachabilityControllerProvider, (
      _,
      next,
    ) {
      final previous = _lastReachabilityStatus;
      _lastReachabilityStatus = next.status;
      if (next.status == ServerReachabilityStatus.online &&
          previous != ServerReachabilityStatus.online) {
        unawaited(ref.read(listenBrainzFeedbackServiceProvider).flush());
      }
    });

    // A short network drop can pass without the server ever counting as away,
    // and a retry that fell due during it armed no new one.
    ref.listen(
      networkTypeProvider.select((type) => type != NetworkType.offline),
      (_, connected) {
        if (connected) {
          unawaited(ref.read(listenBrainzFeedbackServiceProvider).flush());
        }
      },
    );

    // Likes held for a rejected token go once a new one is validated. Watching
    // the policy, not the save, so the flush sees the new settings.
    ref.listen(
      integrationPolicyProvider.select(
        (policy) => policy.allows(IntegrationFeature.listenBrainzFeedback),
      ),
      (_, allowed) {
        if (allowed) {
          unawaited(ref.read(listenBrainzFeedbackServiceProvider).flush());
        }
      },
    );

    unawaited(
      Future<void>.microtask(
        () => ref.read(listenBrainzFeedbackServiceProvider).flush(),
      ),
    );
    return 0;
  }
}
