import 'package:drift/drift.dart' show InsertMode, Value, driftRuntimeOptions;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:navis/src/features/search/domain/deezer_search_boost.dart';
import 'package:navis/src/features/search/presentation/search_top_results.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/dynamic_accent_provider.dart';
import 'package:navis/src/theme/navis_theme.dart' show navisFontFamily;
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/theme/navis_shape_data.dart';

import '../../../helpers/queue_replace_spy.dart';
import '../../../helpers/song_mix_overrides.dart';
import '../../../helpers/test_database.dart';

const _artist = TopArtistResult(
  Artist(id: 'ar', name: 'Radiohead', albumCount: 9, coverArt: 'ar-art'),
);
const _album = TopAlbumResult(
  Album(id: 'al', name: 'Pablo Honey', artist: 'Radiohead', year: 1993),
);
const _song = TopSongResult(
  Song(
    id: 's',
    title: 'Creep',
    artist: 'Radiohead',
    album: 'Pablo Honey',
    duration: 238,
  ),
);

/// Stores an album and its songs the way opening an unsynced album does.
class _HydratingSync extends LibrarySyncController {
  new(this._database, this._songIds);

  final NavisDatabase _database;
  final List<String> _songIds;
  final List<String> hydrated = <String>[];

  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState?> hydrateOpenedAlbum(String albumId) async {
    hydrated.add(albumId);
    await _database
        .into(_database.albumsTable)
        .insert(
          AlbumsTableCompanion.insert(
            id: albumId,
            name: 'Fetched Album',
            songsHydrated: const Value(true),
            isProvisional: const Value(false),
          ),
          mode: InsertMode.insertOrReplace,
        );
    for (final (index, songId) in _songIds.indexed) {
      await _database
          .into(_database.songsTable)
          .insert(
            SongsTableCompanion.insert(
              id: songId,
              title: 'Song $songId',
              albumId: Value(albumId),
              artistName: const Value('Artist'),
              albumName: const Value('Fetched Album'),
              track: Value(index + 1),
              duration: const Value(210),
              isProvisional: const Value(false),
            ),
            mode: InsertMode.insertOrReplace,
          );
    }
    return const LibrarySyncState.idle();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _RecordingColourCache extends DynamicAccentColorCache {
  final List<String> sources = <String>[];

  @override
  Future<int?> resolve({
    required String source,
    required SourceFor sourceFor,
    required BaseCacheManager cacheManager,
  }) async {
    sources.add(source);
    return null;
  }
}

void main() {
  late QueueReplaceSpy queue;
  late NavisDatabase db;

  /// The pages a tap opened (set when a test pumps with [pump]'s `routed`).
  final opened = <String>[];

  Future<void> pump(
    WidgetTester tester,
    List<SearchTopResult> tops, {
    bool desktop = false,
    Size size = const Size(400, 900),
    double textScale = 1,
    NavisShapeData? shape,
    SubsonicApiClient? api,
    List<Override> overrides = const <Override>[],
    bool routed = false,
    TextDirection direction = TextDirection.ltr,
    Brightness brightness = Brightness.light,
    String? fontFamily,
  }) async {
    if (!sqliteAvailable) return;
    opened.clear();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final database = createTestDatabase();
    db = database;
    queue = QueueReplaceSpy();
    final container = ProviderContainer(
      overrides: withTestDatabase(
        database,
        overrides: <Override>[
          queueProvider.overrideWith(() => queue),
          subsonicApiProvider.overrideWithValue(api),
          ...overrides,
        ],
      ),
    );
    addTearDown(() async {
      container.dispose();
      await database.close();
    });
    final home = MediaQuery(
      data: MediaQueryData(
        size: size,
        textScaler: TextScaler.linear(textScale),
      ),
      child: Directionality(
        textDirection: direction,
        child: Scaffold(
          body: SingleChildScrollView(
            child: SearchTopResultsSection(
              topResults: tops,
              desktopMode: desktop,
            ),
          ),
        ),
      ),
    );
    final theme = ThemeData(
      brightness: brightness,
      fontFamily: fontFamily,
      extensions: <ThemeExtension<dynamic>>[?shape],
    );
    // A router only for tests that follow a tap to its page.
    GoRouter? router;
    if (routed) {
      Widget page(GoRouterState state) {
        opened.add(state.uri.toString());
        return Scaffold(body: Text('page ${state.uri.path}'));
      }

      router = GoRouter(
        routes: <RouteBase>[
          GoRoute(path: '/', builder: (context, state) => home),
          GoRoute(
            path: '${AppRoutes.library}/${AppRoutes.artistSegment}',
            builder: (context, state) => page(state),
          ),
          GoRoute(
            path: '${AppRoutes.library}/${AppRoutes.albumSegment}',
            builder: (context, state) => page(state),
          ),
        ],
      );
      addTearDown(router.dispose);
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: router == null
            ? MaterialApp(
                theme: theme,
                localizationsDelegates: navisLocalizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: home,
              )
            : MaterialApp.router(
                theme: theme,
                localizationsDelegates: navisLocalizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                routerConfig: router,
              ),
      ),
    );
    await tester.pump();
  }

  Finder key(String value) => find.byKey(ValueKey<String>(value));

  group('hero', () {
    testWidgets('artist: kind and album count, Shuffle as second action', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await pump(tester, [_artist]);
      expect(find.text('Radiohead'), findsOneWidget);
      expect(find.text('Artist · 9 albums'), findsOneWidget);
      expect(find.byTooltip('Play'), findsNothing); // a labelled button
      expect(find.text('Play'), findsOneWidget);
      expect(find.byTooltip('Shuffle'), findsOneWidget);
      expect(find.byTooltip('Like'), findsNothing);
      expect(find.byTooltip('More'), findsOneWidget);
    });

    testWidgets('artist without albums is just "Artist"', (tester) async {
      if (!sqliteAvailable) return;
      await pump(tester, [const TopArtistResult(Artist(id: 'a', name: 'X'))]);
      expect(find.text('Artist'), findsOneWidget);
    });

    testWidgets('album: kind and year, Shuffle as second action', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await pump(tester, [_album]);
      expect(find.text('Album · 1993'), findsOneWidget);
      expect(find.byTooltip('Shuffle'), findsOneWidget);
      expect(find.byTooltip('Like'), findsNothing);
    });

    testWidgets(
      'song: overline, artist, album and duration, Like as second action',
      (tester) async {
        if (!sqliteAvailable) return;
        await pump(tester, [_song]);
        expect(find.text('SONG'), findsOneWidget);
        expect(find.text('Radiohead'), findsOneWidget);
        expect(find.text('Pablo Honey'), findsOneWidget);
        expect(find.byTooltip('Like'), findsOneWidget);
        expect(find.byTooltip('Shuffle'), findsNothing);
      },
    );

    testWidgets('a song names all of its artists', (tester) async {
      if (!sqliteAvailable) return;
      await pump(tester, [
        const TopSongResult(
          Song(
            id: 's',
            title: 'Creep',
            artist: 'Alpha',
            artists: [
              ArtistRef(id: '1', name: 'Alpha'),
              ArtistRef(id: '2', name: 'Beta'),
            ],
          ),
        ),
      ]);
      expect(find.textContaining('Alpha \u2022 Beta'), findsOneWidget);
    });

    testWidgets('a song without album or duration is just "Song"', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await pump(tester, [const TopSongResult(Song(id: 's', title: 'Creep'))]);
      expect(find.text('SONG'), findsOneWidget);
    });

    testWidgets('Play on a song plays it, and the card is one tap target', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await pump(tester, [_song]);
      await tester.tap(find.text('Play'));
      await tester.pump();
      expect(queue.lastReplaceIds, <String>['s']);
      queue.lastReplaceIds = null;
      await tester.tap(find.text('Creep'));
      await tester.pump();
      expect(queue.lastReplaceIds, <String>['s']);
      expect(
        find.bySemanticsLabel('Creep, Radiohead, Song · Pablo Honey · 3:58'),
        findsOneWidget,
      );
    });

    testWidgets('a tapped song starts a mix from itself (#1035)', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      final log = <String>[];
      await pump(
        tester,
        [_song],
        api: MockSongMixApi(),
        overrides: songMixOverrides(log, 's'),
      );
      await tester.tap(find.text('Creep'));
      await tester.pumpAndSettle();
      expect(queue.lastReplaceIds, <String>['s']);
      expect(log, <String>['sameVibes:s:true']);
    });

    for (final (kind, top, label) in <(String, SearchTopResult, String)>[
      ('album', _album, 'Pablo Honey'),
      ('artist', _artist, 'Radiohead'),
    ]) {
      testWidgets('opening an $kind starts no mix (#1035)', (tester) async {
        if (!sqliteAvailable) return;
        final log = <String>[];
        await pump(
          tester,
          [top],
          routed: true,
          overrides: songMixOverrides(log, 's'),
        );
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(opened, isNotEmpty);
        expect(queue.lastReplaceIds, isNull);
        expect(log, isEmpty);
      });
    }

    testWidgets('More opens the existing song menu with Add to Playlist', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await pump(tester, [_song]);
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(find.text('Add to Playlist'), findsOneWidget);
      expect(find.text('Play Next'), findsOneWidget);
    });

    testWidgets('More opens the artist menu', (tester) async {
      if (!sqliteAvailable) return;
      await pump(tester, [_artist]);
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(find.text('Open Artist'), findsOneWidget);
    });

    // The art is inset in the card (16 px all round) with its own shape:
    // artist round (Artist Card Shape), album and song rounded (Artwork
    // Shape), 104 / 104 / 88 px, 64 at text scale 2.
    for (final (name, top, role, extent)
        in <(String, SearchTopResult, ArtworkShapeRole, double)>[
          ('artist', _artist, ArtworkShapeRole.artist, 104),
          ('album', _album, ArtworkShapeRole.cover, 104),
          ('song', _song, ArtworkShapeRole.cover, 88),
        ]) {
      for (final scale in <double>[1, 2]) {
        for (final direction in TextDirection.values) {
          testWidgets(
            'the $name art is inset with its own shape at scale $scale '
            '($direction)',
            (tester) async {
              if (!sqliteAvailable) return;
              await pump(
                tester,
                [top],
                direction: direction,
                textScale: scale,
                overrides: [
                  coverArtShapeProvider.overrideWithValue('rounded'),
                  artistCardShapeProvider.overrideWithValue('circle'),
                ],
              );
              final side = scale >= 2 ? 64.0 : extent;
              final card = tester.getRect(key('search-top-result-0'));
              final art = tester.getRect(key('search-top-art'));
              expect(art.size, Size(side, side));
              if (direction == TextDirection.ltr) {
                expect(art.left, card.left + 16);
              } else {
                expect(art.right, card.right - 16);
              }
              expect(art.top, greaterThanOrEqualTo(card.top + 16));
              expect(art.bottom, lessThan(card.bottom - 16));
              final image = find.descendant(
                of: key('search-top-art'),
                matching: find.byType(CoverArtImage),
              );
              expect(tester.getRect(image), art);
              final cover = tester.widget<CoverArtImage>(image);
              // The shape setting does the clipping, never the card.
              expect(cover.shape, role);
              expect(cover.width, side);
              expect(cover.height, side);
              expect(cover.size, kCoverArtStandardSize);
              if (role == ArtworkShapeRole.artist) {
                expect(
                  find.descendant(
                    of: key('search-top-art'),
                    matching: find.byWidgetPredicate(
                      (w) =>
                          w is ClipOval ||
                          (w is DecoratedBox &&
                              w.decoration is BoxDecoration &&
                              (w.decoration as BoxDecoration).shape ==
                                  BoxShape.circle),
                    ),
                  ),
                  findsWidgets,
                );
              }
            },
          );
        }
      }
    }

    testWidgets('the art follows the shape settings', (tester) async {
      if (!sqliteAvailable) return;
      await pump(
        tester,
        [_artist],
        overrides: [artistCardShapeProvider.overrideWithValue('square')],
      );
      final clips = find.descendant(
        of: key('search-top-art'),
        matching: find.byType(ClipOval),
      );
      expect(clips, findsNothing);
    });

    for (final scale in <double>[1, 2]) {
      testWidgets('a long title wraps, never ellipsizes, at scale $scale', (
        tester,
      ) async {
        if (!sqliteAvailable) return;
        const long = 'The Extraordinarily Long-Named Midnight Orchestra';
        await pump(
          tester,
          [const TopArtistResult(Artist(id: 'r', name: long, albumCount: 7))],
          size: const Size(320, 900),
          textScale: scale,
        );
        expect(tester.takeException(), isNull);
        for (final text in tester.widgetList<Text>(
          find.descendant(
            of: key('search-top-result-0'),
            matching: find.byType(Text),
          ),
        )) {
          expect(text.overflow, isNot(TextOverflow.ellipsis));
          expect(text.maxLines, isNull);
        }
      });
    }

    testWidgets('the card clips with the Corner Style radius', (tester) async {
      if (!sqliteAvailable) return;
      await pump(tester, [_album], shape: NavisShapeData.square);
      final card = tester.widget<AnimatedContainer>(
        find
            .ancestor(
              of: key('search-top-art'),
              matching: find.byType(AnimatedContainer),
            )
            .first,
      );
      expect(card.clipBehavior, Clip.antiAlias);
      expect(
        (card.decoration! as BoxDecoration).borderRadius,
        NavisShapeData.square.lgAll,
      );
    });

    for (final style in <NavisShapeData>[
      NavisShapeData.square,
      NavisShapeData.soft,
    ]) {
      testWidgets(
        'the card corners follow Corner Style (${style.style.name})',
        (tester) async {
          if (!sqliteAvailable) return;
          await pump(tester, [_song], shape: style);
          await tester.pumpAndSettle();
          final decoration =
              tester
                      .widget<AnimatedContainer>(
                        find.descendant(
                          of: key('search-top-result-0'),
                          matching: find.byType(AnimatedContainer),
                        ),
                      )
                      .decoration!
                  as BoxDecoration;
          expect(decoration.borderRadius, style.lgAll);
        },
      );
    }

    testWidgets('tints flat from the cover colour, plain until it resolves', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      // The second pump opens a second database while the first is open.
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(
        () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = false,
      );
      Color? fill() =>
          (tester
                      .widget<AnimatedContainer>(
                        find.descendant(
                          of: key('search-top-result-0'),
                          matching: find.byType(AnimatedContainer),
                        ),
                      )
                      .decoration!
                  as BoxDecoration)
              .color;
      await pump(tester, [_artist]);
      final plain = fill();
      expect(
        plain,
        Theme.of(tester.element(find.byType(Scaffold)))
            .colorScheme
            .surfaceContainerHigh,
      );
      await pump(
        tester,
        [_artist],
        overrides: [
          artworkSeedColorProvider((
            coverArtId: 'ar-art',
            size: kCoverArtStandardSize,
          )).overrideWith((ref) async => 0xFFFF0000),
        ],
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(fill(), isNot(plain));
      expect(fill()!.r, greaterThan(fill()!.b));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('layout', () {
    for (final scale in <double>[1, 2]) {
      for (final direction in TextDirection.values) {
        testWidgets(
          'the relatives are 48 px art rows under the card at scale $scale '
          '($direction)',
          (tester) async {
            if (!sqliteAvailable) return;
            await pump(
              tester,
              [_artist, _album, _song],
              direction: direction,
              textScale: scale,
              overrides: [
                coverArtShapeProvider.overrideWithValue('rounded'),
                artistCardShapeProvider.overrideWithValue('circle'),
              ],
            );
            final hero = tester.getRect(key('search-top-result-0'));
            var previous = hero.bottom;
            for (final (i, role) in <(int, ArtworkShapeRole)>[
              (1, ArtworkShapeRole.cover),
              (2, ArtworkShapeRole.cover),
            ]) {
              final row = tester.getRect(key('search-top-result-$i'));
              expect(
                find.descendant(
                  of: key('search-top-result-$i'),
                  matching: find.byType(ListTile),
                ),
                findsOneWidget,
              );
              // One row per line, in order, full width of the section.
              expect(row.top, greaterThanOrEqualTo(previous));
              previous = row.bottom;
              expect(row.width, 400);
              final art = tester.getRect(
                find.descendant(
                  of: key('search-top-result-$i'),
                  matching: key('search-top-art'),
                ),
              );
              expect(art.size, const Size(48, 48));
              if (direction == TextDirection.ltr) {
                expect(art.left, hero.left);
              } else {
                expect(art.right, hero.right);
              }
              final cover = tester.widget<CoverArtImage>(
                find.descendant(
                  of: key('search-top-result-$i'),
                  matching: find.byType(CoverArtImage),
                ),
              );
              expect(cover.shape, role, reason: 'row $i');
              expect(cover.width, 48);
            }
          },
        );
      }
    }

    // The relatives are plain rows: nothing ellipsizes, at any width or text.
    for (final width in <double>[390, 320]) {
      for (final scale in <double>[1, 2]) {
        testWidgets('a long-titled relative wraps at $width px, text $scale', (
          tester,
        ) async {
          if (!sqliteAvailable) return;
          const long =
              'An Extremely Long Title That Goes On And On Forever And Ever Amen';
          await pump(
            tester,
            [
              _artist,
              const TopAlbumResult(Album(id: 'a', name: long, year: 1999)),
              const TopSongResult(Song(id: 's', title: long, album: long)),
            ],
            size: Size(width, 900),
            textScale: scale,
          );
          expect(tester.takeException(), isNull);
          for (final i in <int>[1, 2]) {
            final texts = tester.widgetList<Text>(
              find.descendant(
                of: key('search-top-result-$i'),
                matching: find.byType(Text),
              ),
            );
            expect(texts, isNotEmpty);
            for (final text in texts) {
              expect(text.maxLines, isNull, reason: 'row $i');
              expect(text.overflow, isNot(TextOverflow.ellipsis));
            }
            final art = tester.getSize(
              find.descendant(
                of: key('search-top-result-$i'),
                matching: key('search-top-art'),
              ),
            );
            expect(art, const Size(48, 48));
          }
        });
      }
    }

    for (final brightness in Brightness.values) {
      testWidgets('lays out in the ${brightness.name} theme at text 2', (
        tester,
      ) async {
        if (!sqliteAvailable) return;
        await pump(
          tester,
          [_artist, _album, _song],
          brightness: brightness,
          textScale: 2,
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('one top is the hero alone', (tester) async {
      if (!sqliteAvailable) return;
      await pump(tester, [_artist]);
      expect(key('search-top-result-0'), findsOneWidget);
      expect(key('search-top-result-1'), findsNothing);
    });

    testWidgets('mobile: the relatives are rows under the card', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await pump(tester, [_artist, _album, _song]);
      final hero = tester.getRect(key('search-top-result-0'));
      final first = tester.getRect(key('search-top-result-1'));
      final second = tester.getRect(key('search-top-result-2'));
      expect(hero.width, closeTo(400 - 32, 0.5));
      expect(first.top, greaterThanOrEqualTo(hero.bottom));
      expect(second.top, greaterThanOrEqualTo(first.bottom));
    });

    for (final width in <double>[800, 1280, 1920]) {
      testWidgets('desktop $width: the relatives are a column beside the '
          'card, filling the width', (tester) async {
        if (!sqliteAvailable) return;
        await pump(
          tester,
          [_artist, _album, _song],
          desktop: true,
          size: Size(width, 800),
        );
        expect(tester.takeException(), isNull);
        final hero = tester.getRect(key('search-top-result-0'));
        final first = tester.getRect(key('search-top-result-1'));
        final second = tester.getRect(key('search-top-result-2'));
        expect(first.left, greaterThan(hero.right));
        expect(second.left, first.left);
        expect(second.top, greaterThanOrEqualTo(first.bottom));
        expect(first.top, hero.top);
        // Both sides use the width: the card is the larger share, the
        // column reaches the content's end.
        expect(hero.left, 16);
        expect(first.right, closeTo(width - 16, 0.01));
        expect(hero.width, greaterThan(first.width));
        expect(first.width, greaterThan(width / 4));
        // The rows sit inside the card's height.
        expect(second.bottom, lessThanOrEqualTo(hero.bottom + 1));
      });
    }

    testWidgets('desktop RTL: the relatives sit at the start-opposite side', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await pump(
        tester,
        [_artist, _album, _song],
        desktop: true,
        size: const Size(1280, 800),
        direction: TextDirection.rtl,
      );
      final hero = tester.getRect(key('search-top-result-0'));
      final first = tester.getRect(key('search-top-result-1'));
      expect(first.right, lessThan(hero.left));
      expect(hero.right, 1280 - 16);
    });

    for (final width in <double>[800, 1280, 1920]) {
      testWidgets('desktop $width: a lone hero fills the width', (
        tester,
      ) async {
        if (!sqliteAvailable) return;
        await pump(tester, [_artist], desktop: true, size: Size(width, 700));
        final hero = tester.getRect(key('search-top-result-0'));
        expect(hero.left, 16);
        expect(hero.right, closeTo(width - 16, 0.01));
      });
    }

    testWidgets('a wide lone hero puts the actions beside the title', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await pump(tester, [_artist], desktop: true, size: const Size(1920, 700));
      expect(tester.takeException(), isNull);
      final hero = tester.getRect(key('search-top-result-0'));
      final play = tester.getRect(find.byType(FilledButton));
      final more = tester.getRect(key('search-top-menu'));
      expect(play.width, lessThan(hero.width / 4));
      expect(
        play.center.dy,
        closeTo(tester.getRect(key('search-top-art')).center.dy, 1),
      );
      expect(more.right, closeTo(hero.right - 16, 12));
    });

    testWidgets('long titles do not overflow at 320 px, 1.3x', (tester) async {
      if (!sqliteAvailable) return;
      const long =
          'An Extremely Long Title That Goes On And On Forever And Ever Amen';
      await pump(
        tester,
        [
          const TopAlbumResult(Album(id: 'a', name: long, year: 1999)),
          const TopSongResult(
            Song(id: 's', title: long, album: long, duration: 61),
          ),
          const TopArtistResult(Artist(id: 'r', name: long, albumCount: 3)),
        ],
        size: const Size(320, 900),
        textScale: 1.3,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('long titles do not overflow on desktop 800 px', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      const long =
          'An Extremely Long Title That Goes On And On Forever And Ever Amen';
      await pump(
        tester,
        [
          const TopAlbumResult(Album(id: 'a', name: long, year: 1999)),
          const TopSongResult(Song(id: 's', title: long, album: long)),
          const TopArtistResult(Artist(id: 'r', name: long, albumCount: 3)),
        ],
        desktop: true,
        size: const Size(800, 600),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('remote results keep their Remote label and play', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await pump(
        tester,
        [
          const TopSongResult(
            Song(id: 'ext-deezer-song-1', title: 'Creep', isExternal: true),
          ),
          const TopAlbumResult(
            Album(id: 'ext-deezer-album-2', name: 'Pablo', isExternal: true),
          ),
          const TopArtistResult(
            Artist(id: 'ext-deezer-artist-3', name: 'Radiohead'),
          ),
        ],
        desktop: true,
        size: const Size(1200, 700),
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(RemoteSourceIndicator.semanticsKey), findsNWidgets(3));
      // The heart stays, dimmed; a tap explains why.
      expect(
        find.byTooltip('Like unavailable for remote songs'),
        findsOneWidget,
      );
    });

    for (final desktop in <bool>[true, false]) {
      testWidgets('remote results do not overflow at 640 wide, text 2.0 '
          '(desktop: $desktop)', (tester) async {
        if (!sqliteAvailable) return;
        await pump(
          tester,
          [
            const TopSongResult(
              Song(id: 'ext-deezer-song-1', title: 'Creep', isExternal: true),
            ),
            const TopAlbumResult(
              Album(id: 'ext-deezer-album-2', name: 'Pablo', isExternal: true),
            ),
            const TopArtistResult(
              Artist(id: 'ext-deezer-artist-3', name: 'Radiohead'),
            ),
          ],
          desktop: desktop,
          size: const Size(640, 900),
          textScale: 2,
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('an external song with a plain id keeps its heart dimmed', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await pump(
        tester,
        [
          const TopSongResult(
            Song(id: 'pl-deezer-1', title: 'Creep', isExternal: true),
          ),
        ],
        desktop: true,
        size: const Size(1200, 700),
      );
      expect(
        find.byTooltip('Like unavailable for remote songs'),
        findsOneWidget,
      );
      expect(find.byTooltip('Like'), findsNothing);
    });

    testWidgets('three albums (Albums filter): hero and two tiles', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await pump(tester, [
        _album,
        const TopAlbumResult(Album(id: 'b', name: 'The Bends', year: 1995)),
        const TopAlbumResult(Album(id: 'c', name: 'OK Computer', year: 1997)),
      ]);
      expect(find.text('Album · 1993'), findsOneWidget);
      expect(find.text('Album · 1995'), findsOneWidget);
      expect(find.text('Album · 1997'), findsOneWidget);
      expect(find.text('Play'), findsOneWidget);
    });

    for (final (name, top, menu) in <(String, SearchTopResult, String)>[
      ('artist', _artist, 'Open Artist'),
      ('album', _album, 'Open Album'),
    ]) {
      testWidgets('a long press or right-click on the $name row opens its '
          'menu', (tester) async {
        if (!sqliteAvailable) return;
        await pump(tester, [_song, top], routed: true);
        await tester.longPressAt(tester.getCenter(key('search-top-result-1')));
        await tester.pumpAndSettle();
        expect(find.text(menu), findsOneWidget, reason: 'long press');
        await tester.tapAt(const Offset(2, 2));
        await tester.pumpAndSettle();
        await tester.tapAt(
          tester.getCenter(key('search-top-result-1')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(find.text(menu), findsOneWidget, reason: 'right-click');
        expect(opened, isEmpty);
      });
    }

    testWidgets('a tile opens its result like the row does', (tester) async {
      if (!sqliteAvailable) return;
      await pump(tester, [_artist, _album, _song]);
      await tester.tap(find.text('Creep'));
      await tester.pump();
      expect(queue.lastReplaceIds, <String>['s']);
    });
  });

  group('the whole card opens its item', () {
    for (final (name, desktop, size) in <(String, bool, Size)>[
      ('mobile', false, const Size(400, 900)),
      ('desktop', true, const Size(1200, 700)),
    ]) {
      Future<void> tapCorner(WidgetTester tester, String card) async {
        final rect = tester.getRect(key(card));
        await tester.tapAt(rect.bottomRight - const Offset(8, 8));
        await tester.pumpAndSettle();
      }

      for (final (kind, top, page) in <(String, SearchTopResult, String)>[
        ('artist', _artist, '/library/artists/ar'),
        ('album', _album, '/library/albums/al'),
      ]) {
        testWidgets('$name: the $kind hero opens from its empty corner', (
          tester,
        ) async {
          if (!sqliteAvailable) return;
          await pump(tester, [top], desktop: desktop, size: size, routed: true);
          await tapCorner(tester, 'search-top-result-0');
          expect(opened.map(Uri.parse).map((uri) => uri.path), [page]);
        });

        testWidgets('$name: the $kind hero opens from its text', (
          tester,
        ) async {
          if (!sqliteAvailable) return;
          await pump(tester, [top], desktop: desktop, size: size, routed: true);
          await tester.tap(
            find.text(top is TopArtistResult ? 'Radiohead' : 'Pablo Honey'),
          );
          await tester.pumpAndSettle();
          expect(opened.map(Uri.parse).map((uri) => uri.path), [page]);
        });

        testWidgets('$name: the $kind tile opens its page', (tester) async {
          if (!sqliteAvailable) return;
          await pump(
            tester,
            [_song, top],
            desktop: desktop,
            size: size,
            routed: true,
          );
          await tester.tapAt(tester.getCenter(key('search-top-result-1')));
          await tester.pumpAndSettle();
          expect(opened.map(Uri.parse).map((uri) => uri.path), [page]);
          expect(queue.lastReplaceIds, isNull);
        });

        testWidgets('$name: Play, Shuffle and More on the $kind hero do not '
            'also open it', (tester) async {
          if (!sqliteAvailable) return;
          await pump(tester, [top], desktop: desktop, size: size, routed: true);
          await tester.tap(find.text('Play'));
          await tester.pump(const Duration(milliseconds: 300));
          await tester.tap(find.byTooltip('Shuffle'));
          await tester.pump(const Duration(milliseconds: 300));
          await tester.tap(find.byTooltip('More'));
          await tester.pumpAndSettle();
          expect(opened, isEmpty);
        });

        testWidgets('$name: a long press or right-click on a $kind hero '
            'button opens no item menu', (tester) async {
          if (!sqliteAvailable) return;
          await pump(tester, [top], desktop: desktop, size: size, routed: true);
          final menu = find.text(
            kind == 'artist' ? 'Open Artist' : 'Open Album',
          );
          for (final button in <Finder>[
            find.text('Play'),
            find.byTooltip('Shuffle'),
            find.byTooltip('More'),
          ]) {
            await tester.longPress(button);
            await tester.pump(const Duration(milliseconds: 300));
            expect(menu, findsNothing, reason: 'long press');
            await tester.tap(button, buttons: kSecondaryMouseButton);
            await tester.pump(const Duration(milliseconds: 300));
            expect(menu, findsNothing, reason: 'right-click');
          }
          expect(opened, isEmpty);
        });

        testWidgets('$name: a long press on the $kind hero\'s empty corner '
            'still opens its menu', (tester) async {
          if (!sqliteAvailable) return;
          await pump(tester, [top], desktop: desktop, size: size, routed: true);
          final rect = tester.getRect(key('search-top-result-0'));
          await tester.longPressAt(rect.bottomRight - const Offset(8, 8));
          await tester.pumpAndSettle();
          expect(
            find.text(kind == 'artist' ? 'Open Artist' : 'Open Album'),
            findsOneWidget,
          );
        });
      }

      testWidgets('$name: the song hero plays from its empty corner', (
        tester,
      ) async {
        if (!sqliteAvailable) return;
        await pump(tester, [_song], desktop: desktop, size: size, routed: true);
        await tapCorner(tester, 'search-top-result-0');
        expect(queue.lastReplaceIds, <String>['s']);
        expect(opened, isEmpty);
      });

      testWidgets('$name: Like and More on a song hero do not also play it', (
        tester,
      ) async {
        if (!sqliteAvailable) return;
        await pump(tester, [_song], desktop: desktop, size: size, routed: true);
        await tester.tap(find.byTooltip('Like'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        expect(queue.lastReplaceIds, isNull);
        expect(opened, isEmpty);
      });

      testWidgets('$name: a song tile plays like a song row tap', (
        tester,
      ) async {
        if (!sqliteAvailable) return;
        await pump(
          tester,
          [_artist, _song],
          desktop: desktop,
          size: size,
          routed: true,
        );
        await tester.tapAt(tester.getCenter(key('search-top-result-1')));
        await tester.pumpAndSettle();
        expect(queue.lastReplaceIds, <String>['s']);
        expect(opened, isEmpty);
      });
    }

    testWidgets('the hero is read as one button above its buttons', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      final handle = tester.ensureSemantics();
      await pump(tester, [_artist]);
      expect(
        tester.getSemantics(
          find.bySemanticsLabel('Radiohead, Artist · 9 albums'),
        ),
        matchesSemantics(
          label: 'Radiohead, Artist · 9 albums',
          isButton: true,
          hasTapAction: true,
          hasLongPressAction: true,
        ),
      );
      // Play stays its own node, not folded into the card.
      expect(find.bySemanticsLabel('Play'), findsOneWidget);
      handle.dispose();
    });
  });

  group('built tiles', () {
    const adele = TopArtistResult(Artist(id: 'adele', name: 'Adele'));
    const album25 = TopAlbumResult(
      Album(id: 'album-25', name: '25', artist: 'Adele', artistId: 'adele'),
    );

    String? coverOf(WidgetTester tester, String card) => tester
        .widget<CoverArtImage>(
          find.descendant(of: key(card), matching: find.byType(CoverArtImage)),
        )
        .coverArtId;

    testWidgets('an artist tile shows the placeholder, then the stored art', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await pump(tester, [_song, adele]);
      expect(coverOf(tester, 'search-top-result-1'), isNull);
      // The library stores the artist (a sync, or opening its page).
      await tester.runAsync(
        () => db
            .into(db.artistsTable)
            .insert(
              ArtistsTableCompanion.insert(
                id: 'adele',
                name: 'Adele',
                coverArt: const Value('ar-adele_1'),
              ),
            ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(coverOf(tester, 'search-top-result-1'), 'ar-adele_1');
    });

    testWidgets('an album tile shows the placeholder, then the stored art', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await pump(tester, [_song, album25]);
      expect(
        tester
            .widget<CoverArtImage>(
              find.descendant(
                of: key('search-top-result-1'),
                matching: find.byType(CoverArtImage),
              ),
            )
            .coverArtId,
        isNull,
      );
      await tester.runAsync(
        () => db
            .into(db.albumsTable)
            .insert(
              AlbumsTableCompanion.insert(
                id: 'album-25',
                name: '25',
                coverArt: const Value('al-album-25_1'),
              ),
            ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        tester
            .widget<CoverArtImage>(
              find.descendant(
                of: key('search-top-result-1'),
                matching: find.byType(CoverArtImage),
              ),
            )
            .coverArtId,
        'al-album-25_1',
      );
    });

    testWidgets('a remote tile without an art id asks for its own id', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await pump(tester, [
        _song,
        const TopArtistResult(Artist(id: 'ext-deezer-artist-3', name: 'Luis')),
      ]);
      expect(coverOf(tester, 'search-top-result-1'), 'ext-deezer-artist-3');
    });

    testWidgets('a tile that has its art id never reads the library', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await pump(tester, [_song, _artist]);
      expect(coverOf(tester, 'search-top-result-1'), 'ar-art');
    });
  });

  group('review fixes', () {
    testWidgets('on a phone, More opens the bottom sheet, not the popup', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      debugDesktopRuntimeOverride = false;
      addTearDown(() => debugDesktopRuntimeOverride = null);
      await pump(tester, [
        const TopSongResult(
          Song(id: 's', title: 'Creep', album: 'Pablo Honey', albumId: 'alb'),
        ),
      ]);
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(find.text('Go to Album'), findsOneWidget);
    });

    testWidgets('a remote hero and tile are read as Remote', (tester) async {
      if (!sqliteAvailable) return;
      final handle = tester.ensureSemantics();
      await pump(tester, [
        const TopSongResult(
          Song(id: 'ext-deezer-song-1', title: 'Creep', isExternal: true),
        ),
        const TopAlbumResult(
          Album(id: 'ext-deezer-album-2', name: 'Pablo', isExternal: true),
        ),
        _artist,
      ]);
      expect(
        find.bySemanticsLabel(RegExp('^Creep, Song, Remote source')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp('^Pablo, Album, Remote source')),
        findsOneWidget,
      );
      // A library item's label has no Remote part.
      expect(
        find.bySemanticsLabel('Radiohead, Artist · 9 albums'),
        findsOneWidget,
      );
      handle.dispose();
    });

    for (final shuffle in <bool>[false, true]) {
      testWidgets(
        'an unsynced album is fetched, then ${shuffle ? 'shuffled' : 'played'}',
        (tester) async {
          if (!sqliteAvailable) return;
          late _HydratingSync sync;
          await pump(
            tester,
            [const TopAlbumResult(Album(id: 'ext-deezer-album-9', name: 'X'))],
            overrides: [
              librarySyncControllerProvider.overrideWith(
                () => sync = _HydratingSync(db, <String>['a1', 'a2']),
              ),
            ],
          );
          await tester.tap(
            shuffle ? find.byTooltip('Shuffle') : find.text('Play'),
          );
          await tester.pump(const Duration(milliseconds: 300));
          expect(sync.hydrated, contains('ext-deezer-album-9'));
          expect(queue.lastReplaceIds?.toSet(), <String>{'a1', 'a2'});
        },
      );
    }

    testWidgets('the tint reads the cover at the size the card shows', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      final cache = _RecordingColourCache();
      await pump(
        tester,
        [_artist],
        api: SubsonicApiClient(
          idKey: '',
          baseUrl: 'https://example.com',
          authConfig: const SubsonicAuthConfig(
            username: 'a',
            password: 'b',
            apiVersion: '1.16.1',
          ),
          enableLogging: false,
        ),
        overrides: [
          dynamicAccentColorCacheProvider.overrideWithValue(cache),
          networkTypeProvider.overrideWithValue(NetworkType.wifi),
        ],
      );
      await tester.pump();
      expect(cache.sources, <String>['id:ar-art@$kCoverArtStandardSize']);
    });

    testWidgets('relative art follows the shape settings', (tester) async {
      if (!sqliteAvailable) return;
      await pump(
        tester,
        [_song, _artist, _album],
        overrides: [
          coverArtShapeProvider.overrideWithValue('rounded'),
          artistCardShapeProvider.overrideWithValue('circle'),
        ],
      );
      final roles = <int, ArtworkShapeRole>{
        1: ArtworkShapeRole.artist,
        2: ArtworkShapeRole.cover,
      };
      for (final MapEntry(key: i, value: role) in roles.entries) {
        final image = tester.widget<CoverArtImage>(
          find.descendant(
            of: key('search-top-result-$i'),
            matching: find.byType(CoverArtImage),
          ),
        );
        expect(image.shape, role, reason: 'row $i');
      }
    });
  });

  group('song hero (#1407)', () {
    const long =
        'Everything I Wanted (Live from the Hollywood Bowl, Extended '
        'Orchestral Version) And Then Some More Words To Be Sure';
    const longName =
        'The Extraordinarily Long-Named Midnight Orchestra And Choir Of '
        'Many Many Voices';

    Finder inCard(Finder f) =>
        find.descendant(of: key('search-top-result-0'), matching: f);

    testWidgets('lines run overline, title, artist, album + duration', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await pump(tester, [_song]);
      final overline = tester.getTopLeft(inCard(find.text('SONG'))).dy;
      final title = tester.getTopLeft(inCard(find.text('Creep'))).dy;
      final artist = tester.getTopLeft(inCard(find.text('Radiohead'))).dy;
      final album = tester.getTopLeft(inCard(find.text('Pablo Honey'))).dy;
      expect(overline, lessThan(title));
      expect(title, lessThan(artist));
      expect(artist, lessThan(album));
      expect(inCard(find.text(' · 3:58')), findsOneWidget);
      // The old combined subtitle is gone from the hero.
      expect(inCard(find.text('Song · Pablo Honey · 3:58')), findsNothing);
    });

    testWidgets('the title clamps at two lines with an ellipsis', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await pump(tester, [
        const TopSongResult(Song(id: 's', title: long, artist: 'A')),
      ], size: const Size(360, 900));
      final title = tester.widget<Text>(inCard(find.text(long)));
      expect(title.maxLines, 2);
      expect(title.overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);
    });

    double bottomOf(WidgetTester tester, String text) =>
        tester.getBottomLeft(inCard(find.text(text))).dy;
    double topOf(WidgetTester tester, String text) =>
        tester.getTopLeft(inCard(find.text(text))).dy;

    testWidgets('a missing artist leaves no blank gap', (tester) async {
      if (!sqliteAvailable) return;
      await pump(tester, [
        const TopSongResult(
          Song(id: 's', title: 'Creep', album: 'Pablo Honey', duration: 238),
        ),
      ]);
      expect(tester.takeException(), isNull);
      expect(
        topOf(tester, 'Pablo Honey') - bottomOf(tester, 'Creep'),
        lessThan(8),
      );
    });

    testWidgets('a missing album keeps the duration under the artist', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await pump(tester, [
        const TopSongResult(
          Song(id: 's', title: 'Creep', artist: 'Radiohead', duration: 238),
        ),
      ]);
      expect(tester.takeException(), isNull);
      expect(
        topOf(tester, '3:58') - bottomOf(tester, 'Radiohead'),
        lessThan(8),
      );
    });

    for (final (name, song) in const <(String, Song)>[
      ('no artist, album or duration', Song(id: 's', title: 'Creep')),
      ('blank artist and album', Song(id: 's', title: 'Creep', artist: ' ')),
    ]) {
      testWidgets('$name: only the overline and title', (tester) async {
        if (!sqliteAvailable) return;
        await pump(tester, [TopSongResult(song)]);
        expect(tester.takeException(), isNull);
        expect(inCard(find.text('SONG')), findsOneWidget);
        expect(inCard(find.text('Creep')), findsOneWidget);
        // Overline, title and the Play label are the card's only texts.
        expect(inCard(find.byType(Text)), findsNWidgets(3));
      });
    }

    for (final (name, song) in const <(String, Song)>[
      (
        'with artist and album',
        Song(
          id: 'ext-deezer-song-1',
          title: 'Creep',
          artist: 'Radiohead',
          album: 'Pablo Honey',
          isExternal: true,
        ),
      ),
      (
        'with nothing else',
        Song(id: 'ext-deezer-song-1', title: 'Creep', isExternal: true),
      ),
    ]) {
      testWidgets('a remote song $name still shows the Remote label', (
        tester,
      ) async {
        if (!sqliteAvailable) return;
        await pump(tester, [TopSongResult(song)]);
        expect(
          inCard(find.byKey(RemoteSourceIndicator.semanticsKey)),
          findsOneWidget,
        );
      });
    }

    for (final (name, brightness) in <(String, Brightness)>[
      ('light', Brightness.light),
      ('dark', Brightness.dark),
    ]) {
      for (final (width, desktop) in <(double, bool)>[
        (320, false),
        (400, false),
        (800, false),
        (1280, true),
      ]) {
        for (final scale in <double>[1, 2]) {
          testWidgets(
            'long title, artist and album do not overflow: $name, $width px, '
            'text $scale',
            (tester) async {
              if (!sqliteAvailable) return;
              await pump(
                tester,
                [
                  const TopSongResult(
                    Song(
                      id: 's',
                      title: long,
                      artist: '$longName & Another Equally Long Artist',
                      album: longName,
                      duration: 238,
                    ),
                  ),
                  _album,
                ],
                size: Size(width, 900),
                textScale: scale,
                desktop: desktop,
                brightness: brightness,
              );
              expect(tester.takeException(), isNull);
              expect(find.byTooltip('Like'), findsOneWidget);
              expect(find.byTooltip('More'), findsWidgets);
              // Title two lines at most: the art stays beside a short block.
              final card = tester.getRect(key('search-top-result-0'));
              expect(
                tester.getRect(find.byTooltip('More').first).right,
                lessThanOrEqualTo(card.right),
              );
            },
          );
        }
      }
    }

    // Goldens (the real font; compare with ops/1-6-items/search-top-result/B4.png).
    for (final (name, song, brightness, scale, width)
        in <(String, Song, Brightness, double, double)>[
          (
            'short_dark',
            const Song(
              id: 's',
              title: 'bad guy',
              artist: 'Billie Eilish',
              album: 'WHEN WE ALL FALL ASLEEP, WHERE DO WE GO?',
              duration: 194,
            ),
            Brightness.dark,
            1,
            400,
          ),
          (
            'long_dark',
            const Song(
              id: 's',
              title:
                  'Everything I Wanted (Live from the Hollywood Bowl, Extended '
                  'Orchestral Version)',
              artist: 'Billie Eilish',
              album:
                  'Happier Than Ever: The Complete Anniversary Deluxe Edition',
              duration: 194,
            ),
            Brightness.dark,
            1,
            400,
          ),
          (
            'long_light',
            const Song(
              id: 's',
              title:
                  'Everything I Wanted (Live from the Hollywood Bowl, Extended '
                  'Orchestral Version)',
              artist: 'Billie Eilish & Another Artist & A Third Artist',
              album:
                  'Happier Than Ever: The Complete Anniversary Deluxe Edition',
              duration: 194,
            ),
            Brightness.light,
            1,
            400,
          ),
          (
            'long_dark_text2',
            const Song(
              id: 's',
              title:
                  'Everything I Wanted (Live from the Hollywood Bowl, Extended '
                  'Orchestral Version)',
              artist: 'Billie Eilish',
              album:
                  'Happier Than Ever: The Complete Anniversary Deluxe Edition',
              duration: 194,
            ),
            Brightness.dark,
            2,
            400,
          ),
          (
            'no_album_dark',
            const Song(id: 's', title: 'bad guy', artist: 'Billie Eilish'),
            Brightness.dark,
            1,
            400,
          ),
        ]) {
      testWidgets('golden: song hero $name', (tester) async {
        if (!sqliteAvailable) return;
        final inter = FontLoader(navisFontFamily)
          ..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'));
        await inter.load();
        await pump(
          tester,
          [TopSongResult(song)],
          size: Size(width, scale >= 2 ? 520 : 290),
          textScale: scale,
          brightness: brightness,
          fontFamily: navisFontFamily,
        );
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(SearchTopResultsSection),
          matchesGoldenFile('goldens/search_top_song_hero_$name.png'),
        );
      });
    }

    for (final (width, scale) in const <(double, double)>[
      (280, 2),
      (280, 1.5),
      (320, 3),
      (360, 3),
      (360, 1),
    ]) {
      testWidgets('a remote song with long lines fits at $width px, text '
          '$scale', (tester) async {
        if (!sqliteAvailable) return;
        await pump(
          tester,
          [
            const TopSongResult(
              Song(
                id: 'ext-deezer-song-1',
                title: long,
                artist: '$longName & Another Equally Long Artist',
                album: longName,
                duration: 3725,
                isExternal: true,
              ),
            ),
          ],
          size: Size(width, 1400),
          textScale: scale,
        );
        expect(tester.takeException(), isNull);
        expect(
          inCard(find.byKey(RemoteSourceIndicator.semanticsKey)),
          findsOneWidget,
        );
      });
    }

    testWidgets('a song relative row is read with its artist', (tester) async {
      if (!sqliteAvailable) return;
      final handle = tester.ensureSemantics();
      await pump(tester, [_artist, _song]);
      expect(
        find.bySemanticsLabel('Creep, Radiohead, Song · Pablo Honey · 3:58'),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('an artist hero keeps its one-line subtitle', (tester) async {
      if (!sqliteAvailable) return;
      await pump(tester, [_artist]);
      expect(find.text('Artist · 9 albums'), findsOneWidget);
      expect(find.text('SONG'), findsNothing);
    });

    testWidgets('an album hero keeps its one-line subtitle', (tester) async {
      if (!sqliteAvailable) return;
      await pump(tester, [_album]);
      expect(find.text('Album · 1993'), findsOneWidget);
      expect(find.text('SONG'), findsNothing);
    });

    testWidgets('a song relative row keeps the combined subtitle', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await pump(tester, [_artist, _song]);
      expect(find.text('Song · Pablo Honey · 3:58'), findsOneWidget);
    });
  });
}
