import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/listenbrainz_playlist.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/album_card.dart';
import 'package:navis/src/common_widgets/content_shelf.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/external_artwork_image.dart';
import 'package:navis/src/features/downloads/data/permanent_artwork_store.dart';
import 'package:navis/src/features/home/presentation/home_mix_card.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/home/presentation/listenbrainz_playlist_artwork.dart';
import 'package:navis/src/features/library/domain/artist_top_track.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/features/settings/domain/flat_areas.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/caption_tint.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:navis/src/theme/navis_tokens.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/queue_replace_spy.dart';
import '../../../../helpers/test_theme.dart';

/// Records the locations pushed; nothing else of the router is used.
class _RecordingRouter implements GoRouter {
  final pushed = <String>[];

  @override
  Future<T?> push<T extends Object?>(String location, {Object? extra}) {
    pushed.add(location);
    return Future<T?>.value();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Song _song(String id, {String? coverArt}) =>
    Song(id: id, title: 'Song $id', artist: 'Artist', coverArt: coverArt);

ListenBrainzDiscoverPlaylist _weekly({
  int playable = 2,
  int pending = 0,
  String? image,
  String sourcePatch = 'weekly-jams',
  String title = 'Weekly Jams for alice',
}) => ListenBrainzDiscoverPlaylist(
  playlist: ListenBrainzPlaylist(
    identifier: 'jams',
    title: title,
    sourcePatch: sourcePatch,
    image: image,
    tracks: const <ListenBrainzPlaylistTrack>[],
  ),
  recommendations: <ListenBrainzResolvedRecommendation>[
    for (var i = 0; i < playable; i++)
      ListenBrainzResolvedRecommendation(
        track: ListenBrainzPlaylistTrack(title: 'T$i'),
        status: ListenBrainzRecommendationMatchStatus.matched,
        song: _song('s$i', coverArt: 'c$i'),
      ),
    for (var i = 0; i < pending; i++)
      ListenBrainzResolvedRecommendation(
        track: ListenBrainzPlaylistTrack(title: 'P$i'),
        status: ListenBrainzRecommendationMatchStatus.pending,
      ),
  ],
);

Future<ProviderContainer> _pump(
  WidgetTester tester,
  Widget child, {
  ThemeData? theme,
  Size size = const Size(390, 900),
  double textScale = 1,
  TextDirection textDirection = TextDirection.ltr,
  String shape = 'rounded',
  GoRouter? router,
}) async {
  setAdaptiveTestViewport(tester, size);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        subsonicApiProvider.overrideWith((_) => null),
        coverArtShapeProvider.overrideWithValue(shape),
        queueProvider.overrideWith(QueueReplaceSpy.new),
      ],
      child: MaterialApp(
        theme: testTheme(theme ?? buildDarkTheme(Colors.teal)),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, app) => Directionality(
          textDirection: textDirection,
          child: MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: router == null
                ? app!
                : InheritedGoRouter(goRouter: router, child: app!),
          ),
        ),
        home: Scaffold(
          body: Align(alignment: Alignment.topLeft, child: child),
        ),
      ),
    ),
  );
  await tester.pump();
  return ProviderScope.containerOf(tester.element(find.byType(Scaffold)));
}

HomeMixCard _card({
  required List<String> ids,
  String title = 'Weekly Jams',
  String credit = 'ListenBrainz • 2 songs',
  List<Song> songs = const <Song>[],
  VoidCallback? onOpen,
  double width = 306,
  int maxSlices = 3,
}) => HomeMixCard(
  title: title,
  credit: credit,
  coverArtIds: ids,
  fallbackIcon: Icons.auto_awesome_outlined,
  songs: songs,
  onOpen: onOpen ?? () {},
  width: width,
  height: width / 1.6,
  maxSlices: maxSlices,
);

Finder _slices() => find.descendant(
  of: find.byType(PlaylistCoverMosaic),
  matching: find.byType(CoverArtImage),
);

Finder _slice(String id) =>
    find.byWidgetPredicate((w) => w is CoverArtImage && w.coverArtId == id);

void main() {
  group('slice covers', () {
    testWidgets('1 shows 0..maxSlices distinct covers, each width / n', (
      tester,
    ) async {
      for (final (n, max, shown) in <(int, int, int)>[
        (0, 3, 0),
        (1, 3, 1),
        (2, 3, 2),
        (3, 3, 3),
        (5, 3, 3),
        (5, 2, 2),
      ]) {
        await _pump(
          tester,
          _card(
            ids: <String>[for (var i = 0; i < n; i++) 'c$i'],
            maxSlices: max,
          ),
        );
        expect(_slices(), findsNWidgets(shown), reason: '$n ids, max $max');
        if (shown == 0) {
          expect(find.byIcon(Icons.auto_awesome_outlined), findsOneWidget);
        } else {
          for (final e in _slices().evaluate()) {
            expect(e.size!.width, closeTo(306 / shown, 0.5));
            expect(e.size!.height, closeTo(306 / 1.6, 0.5));
          }
        }
      }
    });

    testWidgets('2 blank and repeated ids are dropped, order kept', (
      tester,
    ) async {
      await _pump(
        tester,
        _card(ids: const <String>['a', 'a', ' ', 'b', 'a', 'c']),
      );
      final lefts = <String, double>{
        for (final id in <String>['a', 'b', 'c'])
          id: tester.getTopLeft(_slice(id)).dx,
      };
      expect(_slices(), findsNWidgets(3));
      expect(lefts['a']!, lessThan(lefts['b']!));
      expect(lefts['b']!, lessThan(lefts['c']!));
    });

    testWidgets('3 RTL mirrors the strips: the first id is right-most', (
      tester,
    ) async {
      await _pump(
        tester,
        _card(ids: const <String>['a', 'b', 'c']),
        textDirection: TextDirection.rtl,
      );
      expect(
        tester.getTopLeft(_slice('a')).dx,
        greaterThan(tester.getTopLeft(_slice('c')).dx),
      );
    });

    testWidgets('4 a weekly mix never uses the ListenBrainz square image', (
      tester,
    ) async {
      await _pump(
        tester,
        HomeMixShelf(
          items: <PlaylistLibraryItem>[
            PlaylistLibraryItem.virtual(
              _weekly(image: 'https://example.com/cover.jpg'),
            ),
          ],
          padded: true,
        ),
      );
      expect(find.byType(ExternalArtworkImage), findsNothing);
      expect(find.byType(ListenBrainzPlaylistArtwork), findsNothing);
      expect(
        tester
            .widget<PlaylistCoverMosaic>(find.byType(PlaylistCoverMosaic))
            .maxSlices,
        isNotNull,
      );
    });

    testWidgets('5 the square mosaic is still a 2x2 grid of four', (
      tester,
    ) async {
      await _pump(
        tester,
        const PlaylistCoverMosaic(
          coverArtIds: <String>['a', 'b', 'c', 'd', 'e'],
          size: 100,
        ),
      );
      expect(find.byType(GridView), findsOneWidget);
      expect(_slices(), findsNWidgets(4));
      expect(tester.getSize(find.byType(PlaylistCoverMosaic)).height, 100);
    });
  });

  group('play', () {
    testWidgets('6 Play queues the playable songs and does not open', (
      tester,
    ) async {
      final router = _RecordingRouter();
      final container = await _pump(
        tester,
        HomeMixShelf(
          items: <PlaylistLibraryItem>[
            PlaylistLibraryItem.virtual(_weekly(pending: 1)),
          ],
          padded: true,
        ),
        router: router,
      );
      expect(find.byTooltip('Play Weekly Jams'), findsOneWidget);
      await tester.tap(find.byTooltip('Play Weekly Jams'));
      await tester.pump();
      final spy = container.read(queueProvider.notifier) as QueueReplaceSpy;
      expect(spy.lastReplaceIds, <String>['s0', 's1']);
      expect(spy.lastStartIndex, 0);
      expect(spy.lastExpandMatchFlows, isFalse);
      expect(router.pushed, isEmpty);
    });

    testWidgets('6 Trending queues the resolved songs in chart order', (
      tester,
    ) async {
      final container = await _pump(
        tester,
        HomeMixShelf(
          items: <PlaylistLibraryItem>[
            PlaylistLibraryItem.trending(<ResolvedArtistTopTrack>[
              ResolvedArtistTopTrack(
                rank: 1,
                title: 'One',
                artist: 'A',
                resolvedSong: _song('t1', coverArt: 'x1'),
              ),
              const ResolvedArtistTopTrack(rank: 2, title: 'Two', artist: 'B'),
              ResolvedArtistTopTrack(
                rank: 3,
                title: 'Three',
                artist: 'C',
                resolvedSong: _song('t3', coverArt: 'x3'),
              ),
            ]),
          ],
          padded: true,
        ),
      );
      await tester.tap(find.byTooltip('Play Trending Now'));
      await tester.pump();
      final spy = container.read(queueProvider.notifier) as QueueReplaceSpy;
      expect(spy.lastReplaceIds, <String>['t1', 't3']);
    });

    testWidgets('6 no playable song, no Play button', (tester) async {
      await _pump(
        tester,
        HomeMixShelf(
          items: <PlaylistLibraryItem>[
            PlaylistLibraryItem.virtual(_weekly(playable: 0, pending: 2)),
            const PlaylistLibraryItem.trending(<ResolvedArtistTopTrack>[
              ResolvedArtistTopTrack(rank: 1, title: 'One', artist: 'A'),
            ]),
          ],
          padded: true,
        ),
      );
      expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
      expect(find.text('Weekly Jams'), findsOneWidget);
      expect(find.text('Trending Now'), findsOneWidget);
    });

    testWidgets('7 tapping the card opens the weekly page and Trending', (
      tester,
    ) async {
      final router = _RecordingRouter();
      await _pump(
        tester,
        HomeMixShelf(
          items: <PlaylistLibraryItem>[
            PlaylistLibraryItem.virtual(_weekly()),
            const PlaylistLibraryItem.trending(<ResolvedArtistTopTrack>[
              ResolvedArtistTopTrack(rank: 1, title: 'One', artist: 'A'),
            ]),
          ],
          padded: true,
        ),
        router: router,
      );
      await tester.tap(find.text('Weekly Jams'));
      await tester.pump();
      expect(router.pushed, <String>[
        AppRoutes.listenBrainzWeekly('weekly-jams'),
      ]);
      await tester.ensureVisible(find.text('Trending Now'));
      await tester.pump();
      await tester.tap(find.text('Trending Now'));
      await tester.pump();
      expect(router.pushed.last, AppRoutes.trending);
    });
  });

  group('layout', () {
    const longTitle =
        'A mix with an extraordinarily long title that cannot fit one line';
    const longCredit = 'ListenBrainz • 50 songs and then some more words';

    testWidgets('8 narrow, text scale 2: title and credit stay inside', (
      tester,
    ) async {
      await _pump(
        tester,
        _card(
          ids: const <String>['a', 'b'],
          title: longTitle,
          credit: longCredit,
          songs: <Song>[_song('s0')],
          width: 236,
        ),
        size: const Size(320, 700),
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
      final card = tester.getRect(find.byType(HomeMixCard));
      final credit = tester.getRect(find.text(longCredit));
      expect(find.text(longTitle), findsOneWidget);
      expect(credit.bottom, lessThanOrEqualTo(card.bottom));
      expect(credit.top, greaterThanOrEqualTo(card.top));
      expect(
        tester.getRect(find.text(longTitle)).top,
        greaterThanOrEqualTo(card.top),
      );
    });

    testWidgets('8 412 wide, scale 1: a two-line title fits', (tester) async {
      await _pump(
        tester,
        _card(
          ids: const <String>['a'],
          title: longTitle,
          credit: longCredit,
          songs: <Song>[_song('s0')],
          width: 328,
        ),
        size: const Size(412, 800),
      );
      expect(tester.takeException(), isNull);
      final card = tester.getRect(find.byType(HomeMixCard));
      final title = tester.getRect(find.text(longTitle));
      expect(title.height, greaterThan(30)); // two lines
      expect(title.top, greaterThanOrEqualTo(card.top));
      expect(
        tester.getRect(find.text(longCredit)).bottom,
        lessThan(card.bottom),
      );
    });

    test('9 mixCardWidth: width - 84 up to 340, 296 from 600', () {
      expect(ContentLayout.mixCardWidth(320), 236);
      expect(ContentLayout.mixCardWidth(390), 306);
      expect(ContentLayout.mixCardWidth(412), 328);
      expect(ContentLayout.mixCardWidth(599), 340);
      expect(ContentLayout.mixCardWidth(600), 296);
      expect(ContentLayout.mixCardWidth(1280), 296);
    });

    List<PlaylistLibraryItem> items(int n) => <PlaylistLibraryItem>[
      for (var i = 0; i < n; i++)
        PlaylistLibraryItem.virtual(
          _weekly(sourcePatch: 'mix-$i', title: 'Mix $i'),
        ),
    ];

    Finder firstCard() =>
        find.byKey(ValueKey<String>('homeMadeForYou-${items(1).single.id}'));

    testWidgets('9 phone 390: 306 x 191.25, shelf as tall as the card', (
      tester,
    ) async {
      await _pump(
        tester,
        SizedBox(
          width: 390,
          child: HomeMixShelf(items: items(3), padded: true),
        ),
      );
      expect(tester.getSize(firstCard()), const Size(306, 191.25));
      expect(tester.getSize(find.byType(ContentShelf)).height, 191.25);
      // The next card peeks at the right edge.
      expect(
        tester.getRect(find.byType(HomeMixCard).at(1)).left,
        lessThan(390),
      );
    });

    testWidgets('9 tablet 800: 296 x 185, flush with the shelf', (
      tester,
    ) async {
      await _pump(
        tester,
        SizedBox(
          width: 800,
          child: HomeMixShelf(items: items(3), padded: false),
        ),
        size: const Size(800, 900),
      );
      expect(tester.getSize(firstCard()), const Size(296, 185));
      expect(tester.getTopLeft(firstCard()).dx, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('9 desktop 1280: 296 x 185 and a next arrow on overflow', (
      tester,
    ) async {
      debugDesktopRuntimeOverride = true;
      addTearDown(() => debugDesktopRuntimeOverride = null);
      await _pump(
        tester,
        SizedBox(
          width: 1280,
          child: HomeMixShelf(items: items(6), padded: false),
        ),
        size: const Size(1280, 900),
      );
      await tester.pump();
      expect(tester.getSize(firstCard()), const Size(296, 185));
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('9 Flat text over artwork: caption below, shelf taller', (
      tester,
    ) async {
      await _pump(
        tester,
        SizedBox(
          width: 390,
          child: HomeMixShelf(items: items(2), padded: true),
        ),
        theme: buildDarkTheme(
          Colors.teal,
          flat: true,
          flatAreas: const FlatAreas(artworkText: true),
        ),
      );
      final extra = albumCardCaptionHeight(
        tester.element(find.byType(ContentShelf)),
      );
      expect(
        tester.getSize(find.byType(ContentShelf)).height,
        closeTo(191.25 + extra, 0.01),
      );
      final art = tester.getRect(find.byType(PlaylistCoverMosaic).first);
      expect(
        tester.getRect(find.text('Mix 0')).top,
        greaterThanOrEqualTo(art.bottom),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('look', () {
    testWidgets('10 white text on the scrim keeps 4.5:1 in every theme', (
      tester,
    ) async {
      for (final accent in <Color>[const Color(0xFFFFA08C), Colors.white]) {
        for (final theme in <ThemeData>[
          buildLightTheme(accent),
          buildDarkTheme(accent),
          buildOledTheme(accent),
        ]) {
          late Color scrim;
          await _pump(
            tester,
            Builder(
              builder: (context) {
                scrim = mixCardScrim(context);
                return const SizedBox.shrink();
              },
            ),
            theme: theme,
          );
          // The scrim is 0.94 over the worst case, a white cover.
          final worst = Color.alphaBlend(scrim.withAlpha(240), Colors.white);
          expect(
            captionContrast(Colors.white, worst),
            greaterThanOrEqualTo(4.5),
          );
        }
      }
    });

    testWidgets('11 Artwork Shape: square has no radius, rounded is 12', (
      tester,
    ) async {
      BorderRadius radius() {
        final card = tester.widget<Card>(
          find.descendant(
            of: find.byType(HomeMixCard),
            matching: find.byType(Card),
          ),
        );
        return (card.shape! as RoundedRectangleBorder).borderRadius
            as BorderRadius;
      }

      await _pump(tester, _card(ids: const <String>['a']), shape: 'square');
      expect(radius(), BorderRadius.zero);
      await _pump(tester, _card(ids: const <String>['a']));
      expect(radius(), NavisRadius.mdAll);
    });
  });

  // With NAVIS_MFY_SLICE_SHOTS=<dir> the shelf is saved as PNGs for 2, 3 and
  // 4 slices at 320 and 412 wide, light and dark, rounded and square, to pick
  // kMixCoverMaxSlices by eye; without it one shelf is pumped and asserted.
  group('slice comparison', () {
    final dir = Platform.environment['NAVIS_MFY_SLICE_SHOTS'];
    const accent = Color(0xFFFFA08C);

    /// A 600 px cover: a flat colour with a centred motif, so the centre crop
    /// of each strip is visible.
    Future<File> cover(Directory into, int i) async {
      const palette = <Color>[
        Color(0xFFE53935),
        Color(0xFF1E88E5),
        Color(0xFF43A047),
        Color(0xFFFDD835),
        Color(0xFF8E24AA),
        Color(0xFFFB8C00),
        Color(0xFF00ACC1),
        Color(0xFF6D4C41),
      ];
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final base = palette[i % palette.length];
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 600, 600),
        Paint()..color = base,
      );
      final ink = Paint()..color = Colors.white.withValues(alpha: 0.9);
      canvas.drawCircle(const Offset(300, 300), 150, ink);
      canvas.drawCircle(
        const Offset(300, 300),
        90,
        Paint()..color = HSLColor.fromColor(base).withLightness(0.25).toColor(),
      );
      for (var k = 0; k <= i; k++) {
        canvas.drawRect(Rect.fromLTWH(24.0 + k * 28, 24, 18, 18), ink);
      }
      final image = await recorder.endRecording().toImage(600, 600);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      return File('${into.path}/cover$i.png')
        ..writeAsBytesSync(bytes!.buffer.asUint8List());
    }

    PlaylistLibraryItem weekly(String patch, String title, List<int> covers) =>
        PlaylistLibraryItem.virtual(
          ListenBrainzDiscoverPlaylist(
            playlist: ListenBrainzPlaylist(
              identifier: patch,
              title: title,
              sourcePatch: patch,
              tracks: const <ListenBrainzPlaylistTrack>[],
            ),
            recommendations: <ListenBrainzResolvedRecommendation>[
              for (final c in covers)
                ListenBrainzResolvedRecommendation(
                  track: ListenBrainzPlaylistTrack(title: 'T$c'),
                  status: ListenBrainzRecommendationMatchStatus.matched,
                  song: _song('$patch-$c', coverArt: 'cover$c'),
                ),
            ],
          ),
        );

    testWidgets('2, 3 and 4 slices side by side', (tester) async {
      final temp = Directory.systemTemp.createTempSync('navis_mfy_');
      addTearDown(() => temp.deleteSync(recursive: true));
      await tester.runAsync(
        (FontLoader(
          navisFontFamily,
        )..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'))).load,
      );
      final icons = File(
        '${Platform.environment['FLUTTER_ROOT']}'
        '/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      );
      if (icons.existsSync()) {
        await tester.runAsync(() async {
          final bytes = await icons.readAsBytes();
          await (FontLoader(
            'MaterialIcons',
          )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
        });
      }
      final files = <String, File>{};
      await tester.runAsync(() async {
        for (var i = 0; i < 8; i++) {
          files['cover$i'] = await cover(temp, i);
        }
      });
      final items = <PlaylistLibraryItem>[
        weekly('weekly-jams', 'Weekly Jams', <int>[0, 1, 2, 3, 4, 5, 6, 7]),
        weekly('weekly-exploration', 'Weekly Exploration', <int>[5, 2]),
        weekly('daily-jams', 'Daily Jams', <int>[3]),
        PlaylistLibraryItem.trending(<ResolvedArtistTopTrack>[
          for (final c in <int>[6, 1, 4, 7, 2])
            ResolvedArtistTopTrack(
              rank: c,
              title: 'T$c',
              artist: 'A',
              resolvedSong: _song('trend-$c', coverArt: 'cover$c'),
            ),
        ]),
      ];
      final configs = <(int, String, ThemeData, String, int)>[
        for (final w in dir == null ? <int>[412] : <int>[320, 412])
          for (final (themeName, theme) in <(String, ThemeData)>[
            ('light', buildLightTheme(accent)),
            ('dark', buildDarkTheme(accent)),
          ])
            for (final shape in <String>['rounded', 'square'])
              for (final n in <int>[2, 3, 4]) (w, themeName, theme, shape, n),
      ];
      for (final (w, themeName, theme, shape, n) in configs) {
        final boundary = GlobalKey();
        tester.view
          ..devicePixelRatio = 2
          ..physicalSize = Size(w * 2.0, 600);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              subsonicApiProvider.overrideWith((_) => null),
              coverArtShapeProvider.overrideWithValue(shape),
              queueProvider.overrideWith(QueueReplaceSpy.new),
              permanentArtworkStoreProvider.overrideWithValue(
                _StoredArtwork(files),
              ),
            ],
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: testTheme(theme),
              localizationsDelegates: navisLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: RepaintBoundary(
                key: boundary,
                child: Builder(
                  builder: (context) => ColoredBox(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const SizedBox(height: 24),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: Text(
                            'Made for You',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        HomeMixShelf(items: items, padded: true, maxSlices: n),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        // Decode the stored covers (real async work) before the shot.
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 120)),
          );
          await tester.pump();
        }
        expect(tester.takeException(), isNull);
        expect(_slices(), findsWidgets);
        if (dir == null) break;
        await tester.runAsync(() async {
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await render.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          File('$dir/mfy_${w}_${themeName}_${shape}_n$n.png')
              .writeAsBytesSync(bytes!.buffer.asUint8List());
        });
      }
    });
  });
}

/// A download artwork store holding fixed covers.
class _StoredArtwork extends PermanentArtworkStore {
  new(this._files)
    : super(readApplicationSupportDirectory: Directory.systemTemp.createTemp);

  final Map<String, File> _files;

  @override
  File? loadedFileFor(String? coverArtId) => _files[coverArtId];

  @override
  Future<File?> fileFor(String? coverArtId) async => _files[coverArtId];
}
