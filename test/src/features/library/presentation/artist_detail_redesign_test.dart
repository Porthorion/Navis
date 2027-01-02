import 'dart:ui' show lerpDouble;

import 'package:drift/drift.dart' show Value;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:navis/src/features/settings/domain/flat_areas.dart';
import 'package:navis/src/common_widgets/artwork_scrim.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/deezer_models.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/album_card.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/library/domain/similar_artist_entry.dart';
import 'package:navis/src/features/library/presentation/artist_deezer_providers.dart';
import 'package:navis/src/features/library/presentation/artist_detail_screen.dart';
import 'package:navis/src/features/library/presentation/artist_top_tracks_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

const _id = 'artist-1';
const _key = (artistId: _id, name: 'Artist 1');
const _bio = 'A long biography sentence about the artist.';

/// The artist page's rows come from the real database so the sort is the
/// DAO's; everything online is stubbed.
Future<ProviderContainer> _pump(
  WidgetTester tester, {
  Size size = const Size(390, 4000),
  bool desktop = false,
  int albumCount = 4,
  int featuredCount = 1,
  bool withBio = true,
  bool topSongs = true,
  bool withRelated = true,
  bool withMissing = false,
  double textScale = 1,
  bool reduceMotion = true,
  bool rtl = false,
  ThemeData? theme,
  bool loading = false,
  String? photoUrl,
  double topPadding = 0,
}) async {
  setAdaptiveTestViewport(tester, size);
  final database = createTestDatabase();
  addTearDown(database.close);
  await tester.runAsync(() async {
    await database.libraryDao.upsertArtists([
      ArtistsTableCompanion.insert(id: _id, name: 'Artist 1'),
      ArtistsTableCompanion.insert(id: 'other', name: 'Other'),
    ]);
    await database.libraryDao.upsertAlbums([
      for (var i = 0; i < albumCount; i++)
        AlbumsTableCompanion.insert(
          id: 'album-$i',
          name: 'Album ${String.fromCharCode(90 - i % 26)}$i',
          artistId: const Value(_id),
          artistName: const Value('Artist 1'),
          year: Value(2020 - i % 20),
        ),
      for (var i = 0; i < featuredCount; i++)
        AlbumsTableCompanion.insert(
          id: 'feat-$i',
          name: 'Compilation $i',
          artistId: const Value('other'),
          artistName: const Value('Other'),
        ),
    ]);
    await database.libraryDao.upsertSongs([
      for (var i = 0; i < featuredCount; i++)
        SongsTableCompanion.insert(
          id: 'feat-song-$i',
          title: 'Song',
          albumId: Value('feat-$i'),
          artistId: const Value(_id),
        ),
    ]);
  });
  final context = resolveAdaptiveContext(
    desktopRuntime: desktop,
    viewportSize: size,
    safePadding: EdgeInsets.zero,
  );
  final scope = ProviderScope(
    overrides: [
      navisDatabaseProvider.overrideWithValue(database),
      serverConfigStateProvider.overrideWithValue(const AsyncData(null)),
      subsonicApiProvider.overrideWith((_) => null),
      connectivityProvider.overrideWith(
        (_) => Stream.value(const [ConnectivityResult.wifi]),
      ),
      networkTypeProvider.overrideWithValue(NetworkType.wifi),
      appSettingsProvider.overrideWithValue(
        const AsyncData(AppSettingsModel.defaults()),
      ),
      // The page's skeleton while this stream connects is not under test.
      artistByIdProvider(_id).overrideWithValue(
        loading
            ? const AsyncLoading<ArtistsTableData?>()
            : const AsyncData(
                ArtistsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: _id,
                  name: 'Artist 1',
                ),
              ),
      ),
      artistTopSongsAllowedProvider.overrideWithValue(topSongs),
      artistTopTrackSeedsProvider.overrideWith(
        (ref, key) async => const <ArtistTopTrackSeed>[],
      ),
      artistTopTracksProvider(_key).overrideWith(
        (ref) => Stream.value([
          for (var i = 1; i <= 3; i++)
            ResolvedArtistTopTrack(
              rank: i,
              title: 'Hit $i',
              artist: 'Artist 1',
              resolvedSong: Song(id: 'top-$i', title: 'Hit $i', artist: 'A'),
            ),
        ]),
      ),
      songByIdProvider.overrideWith((ref, id) => Stream.value(null)),
      songDownloadStateProvider.overrideWith(
        (ref, id) => SongDownloadState.none,
      ),
      artistDeezerIdProvider.overrideWith((ref, key) async => null),
      artistInfoProvider(_id).overrideWithValue(
        AsyncData(
          ArtistInfo(biography: withBio ? _bio : null, largeImageUrl: photoUrl),
        ),
      ),
      artistFansAlsoLikeProvider(_key).overrideWith(
        (ref) async => withRelated
            ? [
                for (var i = 0; i < 4; i++)
                  SimilarArtistEntry(name: 'Fan $i', deezerArtistId: 100 + i),
              ]
            : const <SimilarArtistEntry>[],
      ),
      if (withMissing)
        artistMissingAlbumsProvider(_key).overrideWithValue([
          const DeezerAlbum(
            id: 7,
            title: 'Gap Album',
            recordType: 'album',
            releaseDate: '2010-01-01',
          ),
        ]),
    ],
    child: MaterialApp(
      theme: testTheme(theme),
      localizationsDelegates: navisLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => Directionality(
        textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reduceMotion,
            textScaler: TextScaler.linear(textScale),
            padding: EdgeInsets.only(top: topPadding),
          ),
          child: child!,
        ),
      ),
      home: AdaptiveContextScope(
        adaptiveContext: context,
        child: const ArtistDetailScreen(artistId: _id),
      ),
    ),
  );
  await tester.pumpWidget(scope);
  await _settle(tester);
  if (loading) return ProviderContainer();
  return ProviderScope.containerOf(
    tester.element(find.byType(ArtistDetailScreen)),
  );
}

/// The artist page keeps a progress animation alive; fixed pumps instead of
/// pumpAndSettle, long enough for the DAO's 250 ms throttle.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

List<String> _gridOrder(WidgetTester tester) => tester
    .widgetList<AlbumCard>(find.byType(AlbumCard))
    .map((card) => card.album.id)
    .toList();

double _top(WidgetTester tester, Finder finder) =>
    tester.getTopLeft(finder.first).dy;

const _sortButton = ValueKey<String>('artist-albums-sort');
const _titleKey = ValueKey<String>('artist-appbar-title');

void main() {
  group('discography sort', () {
    testWidgets('the menu reorders the grid and holds the provider value', (
      tester,
    ) async {
      final container = await _pump(tester, featuredCount: 0);
      // Newest: the latest year first.
      expect(_gridOrder(tester), ['album-0', 'album-1', 'album-2', 'album-3']);
      expect(find.text('Newest (Year)'), findsOneWidget);

      await tester.tap(find.byKey(_sortButton));
      await _settle(tester);
      expect(find.text('Recently Added'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('artist-albums-sort-name')).first,
      );
      await _settle(tester);

      expect(container.read(artistAlbumSortProvider), AlbumSortOrder.name);
      expect(_gridOrder(tester), ['album-3', 'album-2', 'album-1', 'album-0']);
    });

    testWidgets('screen readers hear what the sort button sorts', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, featuredCount: 0);
      final label = tester.getSemantics(find.byKey(_sortButton)).label;
      expect(label, contains('Newest (Year)'));
      expect(
        label,
        contains(
          lookupAppLocalizations(const Locale('en')).libraryAlbumsSortLabel,
        ),
      );
      handle.dispose();
    });

    testWidgets('the menu is hidden with a single album', (tester) async {
      await _pump(tester, albumCount: 1, featuredCount: 0);
      expect(find.byKey(_sortButton), findsNothing);
      expect(find.byType(AlbumCard), findsOneWidget);
    });

    testWidgets('the sort also orders Featured In and survives a rebuild', (
      tester,
    ) async {
      final container = await _pump(tester, featuredCount: 2);
      container
          .read(artistAlbumSortProvider.notifier)
          .select(AlbumSortOrder.name);
      await _settle(tester);
      expect(_gridOrder(tester), [
        'album-3',
        'album-2',
        'album-1',
        'album-0',
        'feat-0',
        'feat-1',
      ]);
    });
  });

  group('order', () {
    testWidgets('the biography sits below the albums and Missing Albums', (
      tester,
    ) async {
      await _pump(tester, withMissing: true);
      final order = [
        _top(tester, find.text('Top Tracks')),
        _top(tester, find.byKey(const ValueKey<String>('artist-this-is-card'))),
        _top(tester, find.text('Albums')),
        _top(tester, find.text('Featured In')),
        _top(tester, find.text('Missing Albums')),
        _top(tester, find.textContaining('Biography')),
        _top(tester, find.text('Fans Also Like')),
      ];
      expect(order, orderedEquals([...order]..sort()));
      expect(
        _top(tester, find.byKey(const ValueKey<String>('artist-play'))),
        lessThan(order.first),
      );
    });

    testWidgets('wide: the biography sits beside the related artists', (
      tester,
    ) async {
      await _pump(tester, size: const Size(1280, 4000));
      final bio = find.textContaining('Biography');
      final related = find.text('Fans Also Like');
      expect(_top(tester, bio), closeTo(_top(tester, related), 1));
      expect(
        tester.getTopLeft(related).dx,
        greaterThan(tester.getTopLeft(bio).dx + 300),
      );
    });

    testWidgets('narrow: the biography stacks above the related artists', (
      tester,
    ) async {
      await _pump(tester);
      expect(
        _top(tester, find.text('Fans Also Like')),
        greaterThan(_top(tester, find.textContaining('Biography'))),
      );
      expect(
        tester.getTopLeft(find.text('Fans Also Like')).dx,
        tester.getTopLeft(find.textContaining('Biography')).dx,
      );
    });

    testWidgets('without a biography the related artists take the full width', (
      tester,
    ) async {
      await _pump(tester, size: const Size(1280, 4000), withBio: false);
      expect(find.textContaining('Biography'), findsNothing);
      expect(tester.getTopLeft(find.text('Fans Also Like')).dx, lessThan(60));
    });

    testWidgets('This Is sits beside Top Tracks on a wide desktop pane', (
      tester,
    ) async {
      await _pump(tester, size: const Size(1920, 4000), desktop: true);
      final card = find.byKey(const ValueKey<String>('artist-this-is-card'));
      // The card's box starts 28 above its Material, level with the title.
      expect(
        _top(tester, card) + 28,
        closeTo(_top(tester, find.text('Top Tracks')), 2),
      );
      expect(
        tester.getTopLeft(card).dx,
        greaterThan(tester.getTopLeft(find.text('Top Tracks')).dx + 600),
      );
    });

    testWidgets('This Is stays under Top Tracks on a narrower desktop pane', (
      tester,
    ) async {
      await _pump(tester, size: const Size(1024, 4000), desktop: true);
      final card = find.byKey(const ValueKey<String>('artist-this-is-card'));
      expect(
        _top(tester, card),
        greaterThan(_top(tester, find.text('Top Tracks')) + 100),
      );
    });

    testWidgets('no top songs: no Top Tracks, no This Is, no gap', (
      tester,
    ) async {
      await _pump(
        tester,
        size: const Size(1920, 4000),
        desktop: true,
        topSongs: false,
      );
      expect(find.text('Top Tracks'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('artist-this-is-card')),
        findsNothing,
      );
      expect(find.text('Albums'), findsOneWidget);
    });

    testWidgets('hundreds of albums stay lazy', (tester) async {
      await _pump(
        tester,
        size: const Size(390, 800),
        albumCount: 200,
        featuredCount: 0,
      );
      expect(find.byType(AlbumCard).evaluate().length, lessThan(60));
    });

    testWidgets('semantics read header, Top Tracks, Albums, then biography', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pump(tester);
      final labels = tester.semantics
          .simulatedAccessibilityTraversal()
          .map((node) => node.label)
          .toList();
      int at(String text) => labels.indexWhere((l) => l.contains(text));
      expect(at('Artist 1'), greaterThanOrEqualTo(0));
      expect(at('Top Tracks'), greaterThan(at('Artist 1')));
      expect(at('Albums'), greaterThan(at('Top Tracks')));
      expect(at('Biography'), greaterThan(at('Albums')));
      handle.dispose();
    });
  });

  group('phone hero behind the app bar', () {
    final appBar = find.byType(AppBar);
    final nameHeader = find.byKey(const ValueKey<String>('artist-name-header'));
    bool extended(WidgetTester tester) => tester
        .widget<Scaffold>(find.byType(Scaffold).first)
        .extendBodyBehindAppBar;

    testWidgets('a phone extends the body; the header starts at the top', (
      tester,
    ) async {
      await _pump(tester, size: const Size(390, 800), albumCount: 60);
      expect(extended(tester), isTrue);
      expect(tester.getTopLeft(nameHeader).dy, 0);
      // The name starts below the transparent bar.
      expect(
        tester.getTopLeft(find.text('Artist 1').first).dy,
        greaterThanOrEqualTo(kToolbarHeight),
      );
      expect(tester.widget<AppBar>(appBar).backgroundColor, Colors.transparent);
    });

    testWidgets('the bar turns opaque once the hero scrolled away', (
      tester,
    ) async {
      await _pump(tester, size: const Size(390, 800), albumCount: 60);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
      await tester.pump();
      expect(
        tester.widget<AppBar>(appBar).backgroundColor,
        isNot(Colors.transparent),
      );
    });

    testWidgets('Light theme with no photo keeps the default ink', (
      tester,
    ) async {
      await _pump(
        tester,
        size: const Size(390, 800),
        theme: ThemeData.light(useMaterial3: true),
      );
      final bar = tester.widget<AppBar>(appBar);
      expect(bar.foregroundColor, isNull);
      expect(bar.systemOverlayStyle, isNull);
    });

    for (final (size, textScale, desktop) in const <(Size, double, bool)>[
      (Size(390, 800), 1, false),
      (Size(390, 800), 2, false),
      (Size(1400, 900), 1, false),
      (Size(1400, 900), 2, false),
      (Size(1400, 900), 1, true),
      // The name fills the whole desktop photo.
      (Size(1400, 700), 2, true),
      (Size(900, 600), 2, true),
    ]) {
      testWidgets('Flat text over artwork drops the hero text shadows and '
          'keeps the name readable at ${size.width}x${size.height}, text scale $textScale '
          '(#1880)', (tester) async {
        const url = 'https://img.example/artist.jpg';
        final header = find.byKey(
          const ValueKey<String>('artist-header-image:$url'),
        );
        List<Shadow> shadows() => <Shadow>[
          for (final text in tester.widgetList<Text>(
            find.descendant(of: header, matching: find.byType(Text)),
          ))
            ...?text.style?.shadows,
        ];
        Future<void> pumpWith(FlatAreas? areas) async {
          await tester.pumpWidget(const SizedBox.shrink());
          await _pump(
            tester,
            size: size,
            desktop: desktop,
            textScale: textScale,
            photoUrl: url,
            theme: areas == null
                ? null
                : buildDarkTheme(Colors.teal, flat: true, flatAreas: areas),
          );
        }

        ArtworkScrim scrim() => tester.widget<ArtworkScrim>(
          find.descendant(of: header, matching: find.byType(ArtworkScrim)),
        );
        double alphaAt(double t) {
          final stops = scrim().stops!;
          var i = 0;
          while (i < stops.length - 2 && t > stops[i + 1]) {
            i++;
          }
          final length = stops[i + 1] - stops[i];
          final part = length == 0 ? 1.0 : (t - stops[i]) / length;
          return lerpDouble(
                scrim().alphas[i],
                scrim().alphas[i + 1],
                part.clamp(0, 1),
              )! /
              255;
        }

        // The phone photo runs behind the app bar, which darkens the top.
        final phone = size.width < 600;
        // Here the name fills the whole photo, up to its top.
        final textFills = desktop && textScale == 2 && size.height < 900;

        void expectTodaysScrim() {
          expect(scrim().alphas, <int>[phone ? 0x99 : 0x55, 0, 0xF2]);
          expect(scrim().stops, <double>[0, phone ? 0.45 : 0.35, 1]);
        }

        await pumpWith(null);
        expectTodaysScrim();
        final today = <double>[for (var i = 0; i <= 50; i++) alphaAt(i / 50)];
        final before = shadows();
        expect(before, hasLength(greaterThanOrEqualTo(2)));
        await pumpWith(const FlatAreas(artworkText: false));
        expect(shadows(), before);
        expectTodaysScrim();
        await pumpWith(const FlatAreas());
        expect(shadows(), isEmpty);
        // Never weaker than without Flat, or the light app bar icons and the
        // name lose their ground on a white photo.
        // No top fade where nothing lies on the photo: no app bar, no text.
        final bare = !phone && !textFills;
        if (bare) expect(alphaAt(0), 0);
        for (var i = bare ? 18 : 0; i <= 50; i++) {
          expect(
            alphaAt(i / 50),
            greaterThanOrEqualTo(today[i] - 0.005),
            reason: 'at ${i / 50}',
          );
        }

        // The scrim over a white photo where the name starts, and where a
        // short name, which FittedBox does not shrink, would: 3:1 for large
        // text.
        final page = tester.getRect(header);
        final name = tester.getRect(
          find.descendant(of: header, matching: find.text('Artist 1')),
        );
        final colour = NavisColorStyleData.of(tester.element(header));
        for (final top in <double>[
          name.top,
          name.bottom - 64 * 1.05 * textScale,
        ]) {
          final under = Color.alphaBlend(
            colour.artworkScrim.withValues(
              alpha: alphaAt((top - page.top) / page.height),
            ),
            Colors.white,
          );
          expect(
            1.05 / (under.computeLuminance() + 0.05),
            greaterThanOrEqualTo(3),
            reason: 'name top at $top of ${page.height}',
          );
        }
      });
    }

    testWidgets('a photo header gets light ink until it scrolls away', (
      tester,
    ) async {
      await _pump(
        tester,
        size: const Size(390, 800),
        albumCount: 60,
        photoUrl: 'https://img.example/artist.jpg',
      );
      expect(
        find.byKey(
          const ValueKey<String>(
            'artist-header-image:https://img.example/artist.jpg',
          ),
        ),
        findsOneWidget,
      );
      expect(tester.widget<AppBar>(appBar).foregroundColor, Colors.white);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
      await tester.pump();
      expect(tester.widget<AppBar>(appBar).foregroundColor, isNull);
    });

    testWidgets('the loading skeleton sits where the header settles', (
      tester,
    ) async {
      await _pump(tester, size: const Size(390, 800), loading: true);
      final hero = tester.getRect(
        find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect(hero.top, 0);
      expect(hero.height, greaterThanOrEqualTo(260 + kToolbarHeight));
      expect(extended(tester), isTrue);
    });

    testWidgets('a status bar inset moves skeleton and name header alike', (
      tester,
    ) async {
      Future<double> skeleton(double inset) async {
        await _pump(
          tester,
          size: const Size(390, 800),
          loading: true,
          topPadding: inset,
        );
        return tester
            .getSize(
              find
                  .descendant(
                    of: find.byType(ListView),
                    matching: find.byType(DecoratedBox),
                  )
                  .first,
            )
            .height;
      }

      Future<double> nameTop(double inset) async {
        await _pump(tester, size: const Size(390, 800), topPadding: inset);
        return _top(tester, find.text('Artist 1'));
      }

      expect(await skeleton(47) - await skeleton(0), closeTo(47, 0.01));
      final nameFlat = await nameTop(0);
      final nameInset = await nameTop(47);
      expect(nameInset - nameFlat, closeTo(47, 0.01));
    });

    for (final (name, size, desktop) in <(String, Size, bool)>[
      ('1280 tablet', const Size(1280, 800), false),
      ('desktop', const Size(1280, 800), true),
    ]) {
      testWidgets('$name does not extend', (tester) async {
        await _pump(tester, size: size, desktop: desktop);
        expect(extended(tester), isFalse);
      });
    }
  });

  group('slim header', () {
    Future<void> scrollPast(WidgetTester tester) async {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
      await tester.pump();
    }

    testWidgets('the title shows once the hero has scrolled away', (
      tester,
    ) async {
      await _pump(tester, size: const Size(1280, 800), albumCount: 60);
      expect(find.byKey(_titleKey), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('artist-appbar-play')),
        findsNothing,
      );
      await scrollPast(tester);
      expect(find.byKey(_titleKey), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('artist-appbar-play')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('artist-appbar-like')),
        findsOneWidget,
      );
      // Back at the top the hero carries the name again.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 5000));
      await tester.pump();
      expect(find.byKey(_titleKey), findsNothing);
    });

    testWidgets('a phone keeps only the name: no Play, no Like', (
      tester,
    ) async {
      await _pump(tester, size: const Size(390, 800), albumCount: 60);
      await scrollPast(tester);
      expect(find.byKey(_titleKey), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('artist-appbar-play')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('artist-appbar-like')),
        findsNothing,
      );
    });

    testWidgets('the Like heart toggles the star', (tester) async {
      await _pump(tester, size: const Size(1280, 800), albumCount: 60);
      await scrollPast(tester);
      expect(find.byIcon(Icons.favorite_border), findsWidgets);
      await tester.tap(
        find.byKey(const ValueKey<String>('artist-appbar-like')),
      );
      await _settle(tester);
      expect(find.byIcon(Icons.favorite), findsWidgets);
    });

    testWidgets(
      'animated motion fades the title in over the surface duration',
      (tester) async {
        await _pump(
          tester,
          size: const Size(1280, 800),
          albumCount: 60,
          reduceMotion: false,
        );
        await scrollPast(tester);
        // Mid-fade: the title is in the tree but not yet opaque.
        await tester.pump(const Duration(milliseconds: 60));
        final fade = tester.widget<FadeTransition>(
          find
              .ancestor(
                of: find.byKey(_titleKey),
                matching: find.byType(FadeTransition),
              )
              .first,
        );
        expect(fade.opacity.value, inExclusiveRange(0, 1));
        await tester.pump(const Duration(milliseconds: 300));
      },
    );
  });

  group('layout', () {
    for (final width in <double>[320, 390]) {
      testWidgets('text scale 2.0 at $width has no overflow', (tester) async {
        await _pump(
          tester,
          size: Size(width, 4000),
          textScale: 2,
          withMissing: true,
        );
        expect(tester.takeException(), isNull);
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }

    for (final dark in <bool>[false, true]) {
      testWidgets('builds in ${dark ? 'dark' : 'light'}', (tester) async {
        await _pump(
          tester,
          size: const Size(1280, 4000),
          theme: dark ? ThemeData.dark() : ThemeData.light(),
        );
        expect(tester.takeException(), isNull);
        expect(find.textContaining('Biography'), findsOneWidget);
      });
    }

    testWidgets('right-to-left mirrors the wide biography row', (tester) async {
      await _pump(tester, size: const Size(1280, 4000), rtl: true);
      expect(tester.takeException(), isNull);
      // The biography starts at the right edge, the related artists left.
      expect(
        tester.getTopLeft(find.textContaining('Biography')).dx,
        greaterThan(tester.getTopLeft(find.text('Fans Also Like')).dx + 300),
      );
    });
  });
}
