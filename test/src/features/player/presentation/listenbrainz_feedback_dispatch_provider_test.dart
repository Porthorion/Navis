import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/player/data/listenbrainz_feedback_service.dart';
import 'package:navis/src/features/player/presentation/listenbrainz_feedback_dispatch_provider.dart';
import 'package:navis/src/providers/app_providers.dart';

class _MockFeedbackService extends Mock implements ListenBrainzFeedbackService;

class _Reachability extends ServerReachabilityController {
  @override
  ServerReachabilityState build() =>
      const ServerReachabilityState(status: ServerReachabilityStatus.online);
}

class _Verified extends Notifier<bool> {
  @override
  bool build() => false;

  void verify() => state = true;
}

void main() {
  test('waiting likes are sent once a new token is validated', () async {
    final service = _MockFeedbackService();
    when(service.flush).thenAnswer((_) async {});
    final verified = NotifierProvider<_Verified, bool>(_Verified.new);
    final container = ProviderContainer(
      overrides: [
        listenBrainzFeedbackServiceProvider.overrideWithValue(service),
        serverReachabilityControllerProvider.overrideWith(_Reachability.new),
        integrationPolicyProvider.overrideWith(
          (ref) => IntegrationPolicy(listenBrainzVerified: ref.watch(verified)),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(listenBrainzFeedbackDispatchControllerProvider, (_, _) {});
    await container.pump();
    verify(service.flush).called(1);

    container.read(verified.notifier).verify();
    await container.pump();

    verify(service.flush).called(1);
  });
}
