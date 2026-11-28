import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/cover_art_cache_manager.dart';
import 'package:navis/src/common_widgets/external_artwork_image.dart';
import 'package:navis/src/features/integrations/data/integration_call_recorder.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/providers/app_providers.dart';

/// Fails every load, which is enough to show which path the widget took.
class _FailingCacheManager extends Fake implements CacheManager {
  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) => Stream<FileResponse>.error(StateError('no network in tests'));
}

class _UntouchableCacheManager extends Fake implements CacheManager;

const _fallbackKey = ValueKey<String>('fallback');

Widget _harness({
  required IntegrationPolicy policy,
  required String url,
  required CacheManager manager,
  IntegrationFeature? feature,
  IntegrationCallRecorder? recorder,
  String? serverHost = 'music.example.org',
}) {
  return ProviderScope(
    overrides: [
      if (recorder != null)
        integrationCallRecorderProvider.overrideWithValue(recorder),
      integrationPolicyProvider.overrideWithValue(policy),
      serverHostsProvider.overrideWithValue({?serverHost}),
      coverArtCacheManagerProvider.overrideWithValue(manager),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: ExternalArtworkImage(
          url: url,
          width: 64,
          height: 64,
          feature: feature,
          fallbackBuilder: (_) => const SizedBox.square(
            key: _fallbackKey,
            dimension: 64,
            child: Icon(Icons.person),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('a widget policy refusal records blocked artwork', (
    tester,
  ) async {
    final recorder = IntegrationCallRecorder(logCalls: false);
    await tester.pumpWidget(
      _harness(
        policy: const IntegrationPolicy.denyAll(),
        url: 'https://fixture-user:fixture-password@images.example.com/users/private/a.jpg?token=fixture-secret',
        manager: _UntouchableCacheManager(),
        recorder: recorder,
      ),
    );
    expect(
      recorder.recentCalls().single.outcome,
      IntegrationCallOutcome.blocked,
    );
    expect(recorder.recentCalls().single.path, '/users/*/a.jpg');
    expect(
      recorder.countersFor(IntegrationService.serverLinkedArtwork).requests,
      0,
    );
  });

  testWidgets(
    '50 refused rebuilds record once and policy changes start a new epoch',
    (tester) async {
      final recorder = IntegrationCallRecorder(logCalls: false);
      final container = ProviderContainer(
        overrides: [
          integrationCallRecorderProvider.overrideWithValue(recorder),
          serverHostsProvider.overrideWithValue(const {}),
          coverArtCacheManagerProvider.overrideWithValue(
            _UntouchableCacheManager(),
          ),
          integrationPolicyProvider.overrideWith(
            (ref) => ref.watch(_policyState),
          ),
        ],
      );
      addTearDown(container.dispose);
      container
          .read(_policyState.notifier)
          .replace(const IntegrationPolicy.denyAll());
      Widget harness() => UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: ExternalArtworkImage(
            url: 'https://images.example.com/a.jpg',
            fallbackBuilder: (_) => const SizedBox(key: _fallbackKey),
          ),
        ),
      );
      for (var i = 0; i < 50; i++) {
        await tester.pumpWidget(harness());
      }
      expect(recorder.recentCalls(), hasLength(1));
      expect(
        recorder.countersFor(IntegrationService.serverLinkedArtwork).blocked,
        1,
      );
      container
          .read(_policyState.notifier)
          .replace(
            const IntegrationPolicy(
              masterEnabled: false,
              disabledKeys: {'artwork'},
            ),
          );
      await tester.pump();
      expect(recorder.recentCalls(), hasLength(2));
      expect(
        recorder.countersFor(IntegrationService.serverLinkedArtwork).blocked,
        2,
      );
    },
  );

  test('the shared recorder retains history when the policy changes', () {
    final container = ProviderContainer(
      overrides: [
        integrationPolicyProvider.overrideWith(
          (ref) => ref.watch(_policyState),
        ),
      ],
    );
    addTearDown(container.dispose);
    final recorder = container.read(integrationCallRecorderProvider);
    void refuse() => recorder.recordCall(
      service: IntegrationService.serverLinkedArtwork,
      method: 'GET',
      uri: Uri.parse('https://images.example.com/a.jpg'),
      duration: Duration.zero,
      outcome: IntegrationCallOutcome.blocked,
    );
    refuse();
    refuse();
    expect(recorder.recentCalls(), hasLength(1));
    container
        .read(_policyState.notifier)
        .replace(const IntegrationPolicy.denyAll());
    expect(container.read(integrationCallRecorderProvider), same(recorder));
    refuse();
    expect(recorder.recentCalls(), hasLength(2));
  });

  testWidgets('loads an allowed URL through the cover art cache manager', (
    tester,
  ) async {
    final manager = _FailingCacheManager();
    await tester.pumpWidget(
      _harness(
        policy: const IntegrationPolicy(),
        url: 'https://images.example.com/a.jpg',
        manager: manager,
      ),
    );

    final image =
        (tester.widget<Image>(find.byType(Image)).image as ResizeImage)
                .imageProvider
            as CachedNetworkImageProvider;
    expect(image.cacheManager, same(manager));
    expect(image.url, 'https://images.example.com/a.jpg');
  });

  testWidgets('a radio image names its feature on the request', (tester) async {
    await tester.pumpWidget(
      _harness(
        policy: const IntegrationPolicy(),
        url: 'https://images.example.com/a.jpg',
        manager: _FailingCacheManager(),
        feature: IntegrationFeature.radioNowPlaying,
      ),
    );
    final image =
        (tester.widget<Image>(find.byType(Image)).image as ResizeImage)
                .imageProvider
            as CachedNetworkImageProvider;
    expect(image.headers, {coverArtFeatureHeader: 'radio.nowPlaying'});
    // Tagged loads never share a cache entry or download with untagged ones.
    expect(
      image.cacheKey,
      coverArtFeatureCacheKey(
        'radio.nowPlaying',
        'https://images.example.com/a.jpg',
      ),
    );
  });

  testWidgets('shows the fallback when loading fails', (tester) async {
    await tester.pumpWidget(
      _harness(
        policy: const IntegrationPolicy(),
        url: 'https://images.example.com/a.jpg',
        manager: _FailingCacheManager(),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byKey(_fallbackKey), findsOneWidget);
  });

  for (final entry in <String, IntegrationPolicy>{
    'the master switch is off': const IntegrationPolicy(masterEnabled: false),
    'server-linked artwork is off': const IntegrationPolicy(
      disabledKeys: {'artwork.serverLinked'},
    ),
    'settings are still loading': const IntegrationPolicy.denyAll(),
  }.entries) {
    testWidgets('shows the fallback and never touches the cache when '
        '${entry.key}', (tester) async {
      await tester.pumpWidget(
        _harness(
          policy: entry.value,
          url: 'https://images.example.com/a.jpg',
          manager: _UntouchableCacheManager(),
        ),
      );

      expect(find.byKey(_fallbackKey), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });
  }

  testWidgets('server artwork loads even when every integration is off', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(
        policy: const IntegrationPolicy.denyAll(),
        url: 'https://music.example.org/rest/getCoverArt.view?id=1',
        manager: _FailingCacheManager(),
      ),
    );

    expect(find.byType(Image), findsOneWidget);
    expect(find.byKey(_fallbackKey), findsNothing);
  });

  testWidgets('Deezer artwork follows the Deezer artist images switch', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(
        policy: const IntegrationPolicy(disabledKeys: {'deezer.artistImages'}),
        url: 'https://e-cdns-images.dzcdn.net/images/artist/a/500x500.jpg',
        manager: _UntouchableCacheManager(),
      ),
    );
    expect(find.byKey(_fallbackKey), findsOneWidget);
  });

  testWidgets('radio art follows the radio switch, not artwork', (
    tester,
  ) async {
    const url = 'https://radio.example.com/art.jpg';
    await tester.pumpWidget(
      _harness(
        policy: const IntegrationPolicy(disabledKeys: {'radio.nowPlaying'}),
        url: url,
        feature: IntegrationFeature.radioNowPlaying,
        manager: _UntouchableCacheManager(),
      ),
    );
    expect(find.byKey(_fallbackKey), findsOneWidget);

    await tester.pumpWidget(
      _harness(
        policy: const IntegrationPolicy(disabledKeys: {'artwork.serverLinked'}),
        url: url,
        feature: IntegrationFeature.radioNowPlaying,
        manager: _FailingCacheManager(),
      ),
    );
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('a URL that cannot be parsed shows the fallback', (tester) async {
    await tester.pumpWidget(
      _harness(
        policy: const IntegrationPolicy(),
        url: 'not a url',
        manager: _UntouchableCacheManager(),
      ),
    );
    expect(find.byKey(_fallbackKey), findsOneWidget);
  });

  testWidgets('turning the integration off swaps the image for the fallback', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        serverHostsProvider.overrideWithValue(const {}),
        coverArtCacheManagerProvider.overrideWithValue(_FailingCacheManager()),
        integrationPolicyProvider.overrideWith(
          (ref) => ref.watch(_policyState),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: ExternalArtworkImage(
            url: 'https://images.example.com/a.jpg',
            fallbackBuilder: (_) => const SizedBox(key: _fallbackKey),
          ),
        ),
      ),
    );
    expect(find.byType(Image), findsOneWidget);

    container
        .read(_policyState.notifier)
        .replace(const IntegrationPolicy(masterEnabled: false));
    await tester.pump();

    expect(find.byType(Image), findsNothing);
    expect(find.byKey(_fallbackKey), findsOneWidget);
  });
}

class _PolicyController extends Notifier<IntegrationPolicy> {
  @override
  IntegrationPolicy build() => const IntegrationPolicy();

  // A named method reads better than a setter at the call site.
  // ignore: use_setters_to_change_properties
  void replace(IntegrationPolicy policy) => state = policy;
}

final _policyState = NotifierProvider<_PolicyController, IntegrationPolicy>(
  _PolicyController.new,
);
