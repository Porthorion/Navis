// Foldable and tablet layout fixes (issue #410, I27), split from one file so
// the parts run in parallel isolates. Shared harness: foldable_layouts_harness.dart.
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/common_widgets/album_card.dart';
import 'package:navis/src/common_widgets/artist_card.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';

import 'foldable_layouts_harness.dart';

void main() {
  group('A1 artist letter tracking', () {
    flTestApp('scrolling the artist grid moves the active letter', (
      tester,
    ) async {
      final container = await flPumpApp(tester, flDuoPortrait);
      await container
          .read(navisDatabaseProvider)
          .appSettingsDao
          .updateArtistViewMode('grid');
      await flGo(tester, AppRoutes.librarySection('artists'));
      await flSettle(tester);

      String? activeLetter() {
        final finder = find.byKey(const Key('artistRailActiveLetter'));
        return finder.evaluate().isEmpty
            ? null
            : tester.widget<Text>(finder).data;
      }

      expect(activeLetter(), 'A');
      // Drag in steps: the tracker reads the previous frame's layout.
      for (var i = 0; i < 4; i++) {
        await tester.dragFrom(const Offset(300, 600), const Offset(0, -350));
        await flSettle(tester, 2);
      }

      expect(tester.takeException(), isNull);
      expect(activeLetter(), isNot('A'));
    });

    flTestApp(
      'the rail names the letter of the top card, also after a resize',
      (tester) async {
        final container = await flPumpApp(tester, flDuoFolded);
        final db = container.read(navisDatabaseProvider);
        // Enough artists per letter for 3 -> 5 columns to move the content by
        // more than a letter.
        await db.appSettingsDao.updateArtistViewMode('grid');
        await db.batch((batch) {
          batch.insertAll(db.artistsTable, <ArtistsTableCompanion>[
            for (final letter in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split(''))
              for (var n = 0; n < 10; n++)
                ArtistsTableCompanion.insert(
                  id: 'extra-$letter-$n',
                  name: '$letter band $n',
                  albumCount: const Value(1),
                ),
          ]);
        });
        await flGo(tester, AppRoutes.librarySection('artists'));
        await flSettle(tester);

        String? activeLetter() {
          final finder = find.byKey(const Key('artistRailActiveLetter'));
          return finder.evaluate().isEmpty
              ? null
              : tester.widget<Text>(finder).data;
        }

        // What the rail should show: the last section whose header box starts
        // within 48 dp of the grid's top, read from the rendered headers (a
        // section header is a one-character Text in a Padding).
        String expectedLetter() {
          final grid = find.byElementPredicate(
            (e) => e == flPageScrollable(tester).context,
          );
          final gridTop = tester.getRect(grid).top;
          final headers =
              find
                  .descendant(
                    of: grid,
                    matching: find.byWidgetPredicate(
                      (w) =>
                          w is Text &&
                          RegExp(r'^[A-Z#]$').hasMatch(w.data ?? ''),
                      skipOffstage: false,
                    ),
                    skipOffstage: false,
                  )
                  .evaluate()
                  .map(
                    (e) => (
                      (e.widget as Text).data!,
                      ((e.renderObject!.parent! as RenderBox)
                              .localToGlobal(Offset.zero)
                              .dy -
                          gridTop),
                    ),
                  )
                  .where((h) => h.$2 <= 48)
                  .map((h) => h.$1)
                  .toList()
                ..sort();
          return headers.last;
        }

        // Small steps, so the rail is checked at many section boundaries.
        for (var i = 0; i < 14; i++) {
          await tester.dragFrom(const Offset(200, 500), const Offset(0, -130));
          await flSettle(tester, 2);
          expect(activeLetter(), expectedLetter(), reason: 'folded, step $i');
        }
        expect(activeLetter(), isNot('A'));

        await flResize(tester, flDuoLandscapeStrip);
        expect(tester.takeException(), isNull);
        expect(activeLetter(), expectedLetter(), reason: 'after the resize');
      },
    );
  });

  group('A1 rail jump', () {
    flTestApp('tapping a letter on the rail still scrolls the grid there', (
      tester,
    ) async {
      // The alphabet rail runs under a Floating tablet card until the tablet
      // page branches are padded (S2c phase 3): pin the strip it was written
      // for (Docked is no longer stored, so in memory; Artists default grid).
      await flPumpApp(
        tester,
        flDuoPortrait,
        extraOverrides: [
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                miniPlayerStyle: 'docked',
              ),
            ),
          ),
        ],
      );
      await flGo(tester, AppRoutes.librarySection('artists'));
      await flSettle(tester);

      final rail = tester.getRect(find.byKey(const Key('artistAlphabetRail')));
      await tester.tapAt(Offset(rail.center.dx, rail.bottom - 4));
      await flSettle(tester, 4);

      expect(tester.takeException(), isNull);
      expect(flPageScrollable(tester).position.pixels, greaterThan(500));
    });
  });

  group('I33 grids keep their first visible item across a fold', () {
    for (final (name, section, card) in <(String, String, Type)>[
      ('albums', 'albums', AlbumCard),
      ('artists', 'artists', ArtistCard),
    ]) {
      flTestApp('$name grid keeps its first visible $name across a fold', (
        tester,
      ) async {
        final container = await flPumpApp(tester, flDuoFolded);
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateArtistViewMode('grid');
        await flGo(tester, AppRoutes.librarySection(section));
        final position = flPageScrollable(tester).position;
        expect(position.maxScrollExtent, greaterThan(600), reason: name);
        position.jumpTo(position.maxScrollExtent * 0.6);
        await flSettle(tester, 4);
        final before = flFirstVisibleCard(tester, card);
        expect(before, isNotNull);
        // Where it sits now: an artist right under a letter header keeps that
        // distance, a card cut off by the top edge moves to it.
        final rawTop =
            tester
                .getTopLeft(
                  find.byWidgetPredicate(
                    (w) => w.runtimeType == card && w.key == before,
                  ),
                )
                .dy -
            flPageViewportRect(tester).top;
        final topBefore = rawTop < 0 ? 0.0 : rawTop;

        await flResize(tester, flDuoPortrait);
        expect(tester.takeException(), isNull);
        flExpectInFirstRow(
          tester,
          card,
          before,
          reason: '$name, unfolded',
          atTop: true,
          top: topBefore,
        );

        await flResize(tester, flDuoFolded);
        flExpectInFirstRow(
          tester,
          card,
          before,
          reason: '$name, folded again',
          atTop: true,
          top: topBefore,
        );
      });
    }
  });

  group('I33 grids at the top stay at the top across a fold', () {
    for (final (name, section) in <(String, String)>[
      ('albums', 'albums'),
      ('artists', 'artists'),
    ]) {
      flTestApp('$name grid at the top keeps its header visible', (
        tester,
      ) async {
        final container = await flPumpApp(tester, flDuoFolded);
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateArtistViewMode('grid');
        await flGo(tester, AppRoutes.librarySection(section));
        expect(flPageScrollable(tester).position.pixels, 0);

        await flResize(tester, flDuoPortrait);
        expect(tester.takeException(), isNull);
        expect(flPageScrollable(tester).position.pixels, 0, reason: 'unfolded');

        await flResize(tester, flDuoFolded);
        expect(flPageScrollable(tester).position.pixels, 0, reason: 'folded');
      });
    }
  });

  group('A2 scroll offset survives a layout class change', () {
    // Each keyed scroll view of the Library: a fold rebuilds its subtree. The
    // albums and artists grids keep their first visible item instead (I33).
    for (final (name, section, mode) in <(String, String, String)>[
      ('liked', 'liked', 'grid'),
      ('playlists', 'playlists', 'grid'),
    ]) {
      flTestApp('library $name keeps its offset across a fold', (tester) async {
        final container = await flPumpApp(tester, flDuoFolded);
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateArtistViewMode(mode);
        await flGo(tester, AppRoutes.librarySection(section));
        final position = flPageScrollable(tester).position;
        expect(position.maxScrollExtent, greaterThan(300), reason: name);
        position.jumpTo(250);
        await flSettle(tester, 4);

        await flResize(tester, flDuoPortrait);
        expect(tester.takeException(), isNull);
        expect(flPageScrollable(tester).position.pixels, closeTo(250, 1));

        await flResize(tester, flDuoFolded);
        expect(flPageScrollable(tester).position.pixels, closeTo(250, 1));
      });
    }

    // Jumps into the middle of the list: near its end a taller pane
    // legitimately shows earlier artists, and a PageStorageKey restored the
    // wrong artist after a jump (Jon Hopkins became Massive Attack).
    for (final jump in <double>[0.3, 0.5]) {
      flTestApp(
        'library artists list keeps its artist after a rail jump $jump',
        (tester) async {
          final container = await flPumpApp(tester, flDuoFolded);
          await container
              .read(navisDatabaseProvider)
              .appSettingsDao
              .updateArtistViewMode('list');
          await flGo(tester, AppRoutes.librarySection('artists'));

          // Jump with the alphabet rail, then drag a little.
          final rail = tester.getRect(
            find.byKey(const Key('artistAlphabetRail')),
          );
          await tester.tapAt(
            Offset(rail.center.dx, rail.top + rail.height * jump),
          );
          await flSettle(tester, 4);
          await tester.dragFrom(const Offset(200, 380), const Offset(0, -130));
          await flSettle(tester, 4);

          String firstVisibleArtist() {
            final cards = find
                .byType(ArtistCard)
                .evaluate()
                .map((e) => e.widget)
                .cast<ArtistCard>();
            // The rail spans the list's height, 8 dp inside it.
            final listTop =
                tester
                    .getRect(find.byKey(const Key('artistAlphabetRail')))
                    .top -
                8;
            final onScreen = cards.where(
              (c) => tester.getRect(find.byWidget(c)).top >= listTop - 1,
            );
            return onScreen
                .reduce(
                  (a, b) =>
                      tester.getRect(find.byWidget(a)).top <=
                          tester.getRect(find.byWidget(b)).top
                      ? a
                      : b,
                )
                .artist
                .name;
          }

          final before = firstVisibleArtist();
          expect(before, isNot('Aphex Twin'));
          await flResize(tester, flDuoPortrait);
          expect(tester.takeException(), isNull);
          expect(firstVisibleArtist(), before);

          await flResize(tester, flDuoFolded);
          expect(firstVisibleArtist(), before);
        },
      );
    }
  });

  group('A3/B2 Now Playing fits its pane', () {
    for (final (name, viewport) in <(String, FlViewport)>[
      ('unfolded portrait 669x951', flDuoPortrait),
      ('unfolded landscape 951x669 with the rail', flDuoLandscape),
    ]) {
      flTestApp('transport and actions are on screen: $name', (tester) async {
        final container = await flPumpApp(tester, viewport);
        await flOpenNowPlaying(tester, container);

        expect(tester.takeException(), isNull);
        flExpectNowPlayingControlsFit(tester, viewport);
      });
    }

    flTestApp('text scale 1.3 keeps the controls on screen', (tester) async {
      final container = await flPumpApp(tester, flDuoLandscape, textScale: 1.3);
      await flOpenNowPlaying(tester, container);

      expect(tester.takeException(), isNull);
      flExpectNowPlayingControlsFit(tester, flDuoLandscape);
    });

    // N2a: Classic never scrolls; at extreme text it shrinks to fit.
    for (final (name, viewport, scale) in <(String, FlViewport, double)>[
      ('Duo landscape with a 34 px band', flDuoLandscapeBand, 1),
      ('Duo landscape', flDuoLandscape, 2),
      ('1280x800 rail window', flTabletLandscape, 1),
      ('1280x800 rail window', flTabletLandscape, 1.3),
      ('1280x800 rail window', flTabletLandscape, 2),
    ]) {
      flTestApp('text scale $scale keeps the controls on screen: $name', (
        tester,
      ) async {
        final container = await flPumpApp(tester, viewport, textScale: scale);
        await flOpenNowPlaying(tester, container);

        expect(tester.takeException(), isNull);
        flExpectNowPlayingControlsFit(tester, viewport);
      });
    }

    for (final (name, viewport) in <(String, FlViewport)>[
      ('phone 393x852', flPhone),
      ('iPad split view 507 pt', flIpadSplitNarrow),
      ('iPad split view 678 pt', flIpadSplitWide),
      ('Duo folded 466x678', flDuoFolded),
      ('iPad landscape 1024x768', flIpadLandscape),
    ]) {
      flTestApp('controls stay on screen: $name', (tester) async {
        final container = await flPumpApp(tester, viewport);
        await flOpenNowPlaying(tester, container);

        expect(tester.takeException(), isNull);
        flExpectNowPlayingControlsFit(tester, viewport);
      });
    }

    flTestApp('iPad landscape 1180x820: the transport and actions are on '
        'screen', (tester) async {
      final container = await flPumpApp(tester, flIpadLandscapeLarge);
      await flOpenNowPlaying(tester, container);

      expect(tester.takeException(), isNull);
      final screen = Offset.zero & flIpadLandscapeLarge.size;
      final pause = find.byIcon(Icons.pause);
      expect(pause, findsOneWidget);
      expect(screen.contains(tester.getCenter(pause)), isTrue);
      expect(pause.hitTestable(), findsOneWidget);
      // N2a removed the touch split, so its info-grid queue cell is gone: the
      // action row holds the only queue control.
      flExpectNowPlayingControlsFit(tester, flIpadLandscapeLarge);
      expect(
        find.byIcon(Icons.queue_music_outlined).hitTestable(),
        findsOneWidget,
      );
    });

    flTestApp('compact wide landscape phone still shows its transport', (
      tester,
    ) async {
      final container = await flPumpApp(tester, flPhoneLandscape);
      await flOpenNowPlaying(tester, container);

      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.pause), findsOneWidget);
    });
  });

  group('A4 right system strip on the Duo cover', () {
    const stripLeft = 466.0 - 84;

    flTestApp('artist alphabet rail stays left of the strip', (tester) async {
      await flPumpApp(tester, flDuoFolded);
      await flGo(tester, AppRoutes.librarySection('artists'));

      final rail = tester.getRect(find.byKey(const Key('artistAlphabetRail')));
      expect(rail.right, lessThanOrEqualTo(stripLeft));
    });

    flTestApp('artist alphabet rail in grid mode stays left of the strip', (
      tester,
    ) async {
      final container = await flPumpApp(tester, flDuoFolded);
      await container
          .read(navisDatabaseProvider)
          .appSettingsDao
          .updateArtistViewMode('grid');
      await flGo(tester, AppRoutes.librarySection('artists'));

      final rail = tester.getRect(find.byKey(const Key('artistAlphabetRail')));
      expect(rail.right, lessThanOrEqualTo(stripLeft));
    });

    flTestApp('mini player buttons stay left of the strip', (tester) async {
      await flPumpApp(tester, flDuoFolded);

      final like = tester.getRect(find.byIcon(Icons.favorite_border));
      expect(like.right, lessThanOrEqualTo(stripLeft));
      // The floating card keeps its 12 px margin clear of the strip too.
      expect(tester.getRect(flMiniPlayerStrip()).right, stripLeft - 12);
    });

    flTestApp('Playlists plus stays left of the strip', (tester) async {
      await flPumpApp(tester, flDuoFolded);
      await flGo(tester, AppRoutes.librarySection('playlists'));

      final plus = tester.getRect(
        find.byKey(const ValueKey<String>('libraryPlaylistsAdd')),
      );
      expect(plus.right, lessThanOrEqualTo(stripLeft));
    });

    flTestApp('Radio button stays left of the strip', (tester) async {
      // With no stations the empty state carries the Add Station button, so
      // the toolbar's plus only exists beside a list.
      await flPumpApp(
        tester,
        flDuoFolded,
        radioStations: <InternetRadioStation>[
          InternetRadioStation(
            id: 'st-0',
            name: 'Late Night Station',
            streamUrl: 'https://radio.example.com/0',
          ),
        ],
      );
      await flGo(tester, AppRoutes.librarySection('radio'));

      final fab = tester.getRect(find.byKey(const ValueKey('radioAddFab')));
      expect(fab.right, lessThanOrEqualTo(stripLeft));
    });

    flTestApp('compact wide landscape phone keeps its single inset', (
      tester,
    ) async {
      await flPumpApp(tester, flPhoneLandscape);
      await flGo(tester, AppRoutes.librarySection('artists'));
      await flGo(tester, AppRoutes.librarySection('playlists'));

      // The shell already pads this layout by the system inset; the toolbar
      // and rail must not add it a second time.
      final plus = tester.getRect(
        find.byKey(const ValueKey<String>('libraryPlaylistsAdd')),
      );
      // The toolbar pads its trailing edge by the page inset less the icon button's own 12.
      expect(plus.right, 844 - 47 - 12);
    });

    flTestApp('phone without a right inset: the plus sits on the page edge', (
      tester,
    ) async {
      await flPumpApp(tester, flPhone);
      await flGo(tester, AppRoutes.librarySection('playlists'));

      final plus = tester.getRect(
        find.byKey(const ValueKey<String>('libraryPlaylistsAdd')),
      );
      // 393 dp is narrow, so the list rows' 16 inset applies: the toolbar pads
      // its trailing edge by 16 less the icon button's own 12.
      expect(plus.right, 393 - 4);
    });
  });
}
