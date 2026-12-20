import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/database/daos/cache_system_state_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

import 'adaptive_test_harness.dart';
import 'test_database.dart';
import 'test_theme.dart';

/// Test-controlled playback state that the Now Playing screen reads through
/// the real `playerStateProvider`.
class NowPlayingTestPlayback extends Notifier<PlaybackSnapshot> {
  @override
  PlaybackSnapshot build() => const PlaybackSnapshot.idle();
}

final nowPlayingTestPlaybackProvider =
    NotifierProvider<NowPlayingTestPlayback, PlaybackSnapshot>(
      NowPlayingTestPlayback.new,
    );

/// Builds a container backed by a test database whose player state follows
/// [nowPlayingTestPlaybackProvider]. The container and database are disposed
/// when the test ends.
ProviderContainer createNowPlayingContainer({
  List<Override> overrides = const <Override>[],
  bool stubNetwork = true,
}) {
  final database = createTestDatabase();
  // These suites predate the 1.6 Cover First + Artwork defaults (TI1-a): pin
  // the old Classic + Tinted look and set the one-time mover's marker so the
  // shell cannot undo it. Drift runs queries in order, so this lands before
  // any query a test makes.
  unawaited(_pinClassicTinted(database));
  final container = ProviderContainer(
    overrides: withTestDatabase(
      database,
      overrides: <Override>[
        playerStateProvider.overrideWith(
          (ref) => ref.watch(nowPlayingTestPlaybackProvider),
        ),
        // The seek bar's waveform gate reads the network; the plugin stream is
        // missing in tests. Cellular keeps the plain line, so the layouts and
        // goldens these suites pin stay as they were.
        if (stubNetwork) ...<Override>[
          networkTypeProvider.overrideWithValue(NetworkType.cellular),
          nativeNetworkMeteredProvider.overrideWith((ref) async => true),
        ],
        ...overrides,
      ],
    ),
  );
  addTearDown(() async {
    container.dispose();
    await database.close();
  });
  return container;
}

Future<void> _pinClassicTinted(NavisDatabase database) async {
  await database.appSettingsDao.updateNowPlayingLayout('classic');
  await database.appSettingsDao.updateNowPlayingBackground('tinted');
  await database.cacheSystemStateDao.markVersion(
    1006,
    id: CacheSystemStateDao.npDefaultsId,
  );
}

/// Publishes [snapshot] as the current playback state. Callers decide whether
/// to `pump` or `pumpAndSettle` afterwards.
void emitNowPlayingPlayback(
  ProviderContainer container,
  PlaybackSnapshot snapshot,
) {
  container.read(nowPlayingTestPlaybackProvider.notifier).state = snapshot;
}

/// Sets the 880x1200 viewport the transition tests use and mounts a plain
/// [NowPlayingScreen]. It only calls `pumpWidget`; the caller pumps frames
/// explicitly so animation assertions keep their observation points.
Future<void> pumpPlainNowPlayingScreen(
  WidgetTester tester,
  ProviderContainer container, {
  Size viewport = const Size(880, 1200),
}) async {
  setAdaptiveTestViewport(tester, viewport);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: testTheme(),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: NowPlayingScreen()),
      ),
    ),
  );
}
