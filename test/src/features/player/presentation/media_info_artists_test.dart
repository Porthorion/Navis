import 'package:audio_service/audio_service.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/media_info.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/navis_theme.dart';

import '../../../../helpers/adaptive_test_harness.dart';

PlaybackSnapshot _playing(String id) => PlaybackSnapshot(
  queueSongIds: <String>[id],
  currentSongId: id,
  currentIndex: 0,
  playing: true,
  processingState: AudioProcessingState.ready,
  position: Duration.zero,
  duration: const Duration(minutes: 3),
  bufferedPosition: Duration.zero,
  shuffleMode: AudioServiceShuffleMode.none,
  repeatMode: AudioServiceRepeatMode.none,
);

SongsTableData _song({
  String id = 's1',
  List<String> names = const <String>[],
  List<ArtistRef>? artists,
  String? artistId,
  String? artistName = 'Alpha',
}) => SongsTableData(
  id: id,
  title: 'Aurora',
  artistId: artistId,
  artistName: artistName,
  albumName: 'Isolation',
  artists:
      artists ??
      (names.isEmpty
          ? null
          : <ArtistRef>[
              for (final (i, name) in names.indexed)
                ArtistRef(id: 'a$i', name: name),
            ]),
  isProvisional: false,
  isExternal: false,
);

List<String> _names(int count) => <String>[
  for (var i = 0; i < count; i++) 'Name $i',
];

void main() {
  setUpAll(() async {
    final inter = FontLoader(navisFontFamily)
      ..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'));
    await inter.load();
  });

  late GoRouter router;
  late Widget Function(String playing) app;

  Future<void> pump(
    WidgetTester tester,
    List<SongsTableData> songs, {
    bool desktop = false,
    bool expandArtists = false,
    bool anchored = false,
    Size size = const Size(400, 900),
    double textScale = 1,
    TextDirection direction = TextDirection.ltr,
  }) async {
    setAdaptiveTestViewport(tester, size);
    router = GoRouter(
      routes: <RouteBase>[
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showMediaInfo(
                  context,
                  anchorContext: anchored ? context : null,
                  expandArtists: expandArtists,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/library/artists/:id',
          builder: (_, state) => Text(
            'artist ${state.pathParameters['id']} ${state.uri.query}',
            textDirection: TextDirection.ltr,
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    app = (playing) => ProviderScope(
      overrides: [
        playerStateProvider.overrideWithValue(_playing(playing)),
        songByIdProvider.overrideWith(
          (ref, id) => Stream.value(songs.firstWhere((s) => s.id == id)),
        ),
        songServerDetailsProvider.overrideWith((ref, id) async => null),
        serverUserIsAdminProvider.overrideWith((ref) async => false),
        songDownloadStateProvider.overrideWith(
          (ref, id) => SongDownloadState.none,
        ),
        currentMediaItemProvider.overrideWith((ref) => Stream.value(null)),
        appSettingsProvider.overrideWithValue(
          const AsyncData(AppSettingsModel.defaults()),
        ),
        albumProvider.overrideWith((ref, id) => Stream.value(null)),
        songRatingProvider.overrideWith((ref, id) => Stream.value(null)),
        castingEnabledProvider.overrideWithValue(false),
      ],
      child: MaterialApp.router(
        theme: buildDarkTheme(const Color(0xFF81C995)),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: Directionality(
            textDirection: direction,
            child: AdaptiveContextScope(
              adaptiveContext: resolveAdaptiveContext(
                desktopRuntime: desktop,
                viewportSize: MediaQuery.sizeOf(context),
                safePadding: EdgeInsets.zero,
              ),
              child: child!,
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(app(songs.first.id));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  // The artist chips only: the shortcuts below have their own controls.
  final chips = find.descendant(
    of: find.byWidgetPredicate((w) => '${w.key}'.contains('mediaInfoArtists:')),
    matching: find.byType(ActionChip),
  );

  for (final (desktop, anchored) in <(bool, bool)>[
    (false, false),
    (true, false),
    (true, true),
  ]) {
    testWidgets('a chip closes Track Info and opens the tapped artist '
        '(desktop: $desktop, popover: $anchored)', (tester) async {
      await pump(
        tester,
        [
          _song(
            names: ['Alpha', 'Tyler, The Creator', 'Gamma'],
            artistId: 'a0',
          ),
        ],
        desktop: desktop,
        anchored: anchored,
        size: const Size(800, 600),
      );
      expect(find.text('ARTISTS'), findsOneWidget);
      expect(chips, findsNWidgets(3));
      expect(find.text('Tyler, The Creator'), findsOneWidget);
      expect(find.text('Isolation'), findsOneWidget);
      expect(tester.getSize(chips.first).height, greaterThanOrEqualTo(48));

      await tester.tap(find.text('Gamma'));
      await tester.pumpAndSettle();

      expect(find.text('artist a2 name=Gamma'), findsOneWidget);
      expect(find.byType(MediaInfoView), findsNothing);
    });
  }

  testWidgets('one id without a list is one chip titled Artist', (
    tester,
  ) async {
    await pump(tester, [_song(artistId: 'a0')]);
    expect(find.text('ARTIST'), findsOneWidget);
    expect(chips, findsOneWidget);
    expect(find.text('Isolation'), findsOneWidget);
  });

  testWidgets('no list and no id keeps the name in the subtitle', (
    tester,
  ) async {
    await pump(tester, [_song()]);
    expect(chips, findsNothing);
    expect(find.text('Alpha · Isolation'), findsOneWidget);
  });

  testWidgets('an entry without an id is a plain label', (tester) async {
    await pump(tester, [
      _song(
        artists: const [
          ArtistRef(id: 'a0', name: 'Alpha'),
          ArtistRef(id: '', name: 'Nobody'),
          ArtistRef(id: '', name: 'Nobody'),
        ],
      ),
    ]);
    expect(chips, findsOneWidget);
    expect(find.widgetWithText(Chip, 'Nobody'), findsNWidgets(2));
  });

  testWidgets('nine artists all show', (tester) async {
    await pump(tester, [_song(names: _names(9))]);
    expect(chips, findsNWidgets(9));
    expect(find.textContaining('Show'), findsNothing);
  });

  for (final count in <int>[10, 24]) {
    testWidgets('$count artists show eight, then all, then eight again', (
      tester,
    ) async {
      await pump(tester, [_song(names: _names(count))]);
      expect(chips, findsNWidgets(9));
      expect(find.text('Name 8'), findsNothing);

      await tester.tap(find.text('Show All $count'));
      await tester.pumpAndSettle();
      expect(chips, findsNWidgets(count + 1));

      await tester.ensureVisible(find.text('Show Less'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show Less'));
      await tester.pumpAndSettle();
      expect(chips, findsNWidgets(9));
    });
  }

  testWidgets('expandArtists opens all, and another song starts short', (
    tester,
  ) async {
    await pump(tester, [
      _song(names: _names(24)),
      _song(id: 's2', names: _names(12)),
    ], expandArtists: true);
    expect(chips, findsNWidgets(25));

    await tester.pumpWidget(app('s2'));
    await tester.pumpAndSettle();
    expect(find.text('Show All 12'), findsOneWidget);
    expect(chips, findsNWidgets(9));
  });

  testWidgets('RTL, 320 dp and text scale 2.0 do not overflow', (tester) async {
    await pump(
      tester,
      [
        _song(names: ['A very long artist name ' * 4, ..._names(23)]),
      ],
      size: const Size(320, 640),
      textScale: 2,
      direction: TextDirection.rtl,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a long name wraps at large text instead of being cut', (
    tester,
  ) async {
    await pump(
      tester,
      [
        _song(names: ['Kano', 'The Creator Philharmonic Ensemble']),
      ],
      size: const Size(320, 640),
      textScale: 2,
    );
    expect(
      tester.getSize(find.text('The Creator Philharmonic Ensemble')).height,
      greaterThan(1.5 * tester.getSize(find.text('Kano')).height),
    );
  });

  testWidgets(
    'the desktop dialog shows the artists without scrolling at 800x600',
    (tester) async {
      await pump(
        tester,
        [
          _song(names: ['Alpha', 'Beta', 'Gamma']).copyWith(
            suffix: const Value('flac'),
            bitRate: const Value(3000),
            sampleRate: const Value(96000),
            size: const Value(1000000),
            duration: const Value(238),
            playCount: const Value(14),
            track: const Value(5),
            discNumber: const Value(1),
            genres: const Value(<String>['Pop', 'Soul']),
            replayGainTrackGain: const Value(-9.31),
            replayGainAlbumGain: const Value(-8.7),
            recordingMbid: const Value('d1e0a99e-1111-4c2a-9d51-0f6b1a2c3d4e'),
            albumMbid: const Value('d1e0a99e-2222-4c2a-9d51-0f6b1a2c3d4e'),
            artistMbid: const Value('d1e0a99e-3333-4c2a-9d51-0f6b1a2c3d4e'),
          ),
        ],
        desktop: true,
        size: const Size(800, 600),
      );
      // The one-column dialog scrolls for a song this full; the artists are on top.
      final view = tester.getRect(find.byType(SingleChildScrollView).first);
      expect(tester.getRect(chips.last).bottom, lessThan(view.bottom));
    },
  );

  // A chip's painted box, without its touch padding.
  List<Rect> chipRows(WidgetTester tester) {
    final rows = <Rect>[];
    for (var i = 0; i < chips.evaluate().length; i++) {
      final box = tester.getRect(
        find.descendant(of: chips.at(i), matching: find.byType(Material)).first,
      );
      if (rows.isEmpty || box.top > rows.last.top + 1) rows.add(box);
    }
    return rows;
  }

  for (final (desktop, scale) in <(bool, double)>[
    (false, 1),
    (false, 2),
    (true, 1),
  ]) {
    testWidgets(
      'chip rows keep a gap (desktop $desktop, scale $scale)',
      variant: TargetPlatformVariant.only(
        desktop ? TargetPlatform.linux : TargetPlatform.android,
      ),
      (tester) async {
        await pump(
          tester,
          [_song(names: _names(9))],
          desktop: desktop,
          size: desktop ? const Size(800, 900) : const Size(360, 900),
          textScale: scale,
        );
        final rows = chipRows(tester);
        expect(rows.length, greaterThan(1));
        final gap = rows[1].top - rows[0].bottom;
        expect(gap, greaterThanOrEqualTo(4));
        // Normal phone: the touch padding already spaces the rows.
        if (!desktop && scale == 1) expect(gap, lessThanOrEqualTo(20));
      },
    );
  }
}
