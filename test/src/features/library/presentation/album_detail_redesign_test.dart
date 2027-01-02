import 'dart:ui' show Tristate;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:drift/drift.dart' show Value;
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/library/presentation/library_browse_models.dart';
import 'package:navis/src/common_widgets/album_download_badge.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/album_info.dart';
import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/src/common_widgets/adaptive_track_row.dart';
import 'package:navis/src/common_widgets/hero_cover_art.dart';
import 'package:navis/src/common_widgets/liked_downloaded_filter_button.dart';
import 'package:navis/src/common_widgets/song_sheet_header.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/library/presentation/album_detail_screen.dart';
import 'package:navis/src/features/library/presentation/artist_deezer_providers.dart';
import 'package:navis/src/features/library/presentation/artist_top_tracks_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/fake_url_launcher.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

const _phone = AdaptiveContext(
  desktopRuntime: false,
  desktopWide: false,
  desktopLayoutClass: DesktopLayoutClass.compactDesktop,
  adaptiveLayoutClass: AdaptiveLayoutClass.phoneCompact,
  adaptiveShellMode: AdaptiveShellMode.phoneBottomNav,
  isPhoneFormFactor: true,
  useDesktopShell: false,
  useStandardRailNavigation: false,
  useCompactWideLandscape: false,
  useRailNavigation: false,
);

const _touch = AdaptiveContext(
  desktopRuntime: false,
  desktopWide: false,
  desktopLayoutClass: DesktopLayoutClass.compactDesktop,
  adaptiveLayoutClass: AdaptiveLayoutClass.tabletExpanded,
  adaptiveShellMode: AdaptiveShellMode.standardRail,
  isPhoneFormFactor: false,
  useDesktopShell: false,
  useStandardRailNavigation: true,
  useCompactWideLandscape: false,
  useRailNavigation: true,
);

const _desktop = AdaptiveContext(
  desktopRuntime: true,
  desktopWide: true,
  desktopLayoutClass: DesktopLayoutClass.standardDesktop,
  adaptiveLayoutClass: AdaptiveLayoutClass.tabletExpanded,
  adaptiveShellMode: AdaptiveShellMode.standardRail,
  isPhoneFormFactor: false,
  useDesktopShell: true,
  useStandardRailNavigation: false,
  useCompactWideLandscape: false,
  useRailNavigation: false,
);

const _notes =
    'Recorded over one winter in a converted harbour office, pairing slow '
    'drum machines with field recordings of the quay.';
const _musicBrainzId = '2f3b1a0e-1111-4222-8333-444455556666';
const _aboutHeader = ValueKey<String>('album-about-header');
const _aboutCard = ValueKey<String>('album-about-card');
const _credit = 'Notes from your server. Links open in the browser.';

final _songs = <SongsTableData>[
  for (var i = 1; i <= 30; i++)
    SongsTableData(
      isProvisional: false,
      isExternal: false,
      id: 'song-$i',
      title: 'Wide Track $i',
      artistName: 'Artist 1',
      albumId: 'album-1',
      discNumber: 1,
      track: i,
      duration: 200,
      starred: i == 3 ? DateTime(2025) : null,
    ),
];

AlbumWithSongs _album([List<SongsTableData>? songs]) => AlbumWithSongs(
  album: const AlbumsTableData(
    isProvisional: false,
    isExternal: false,
    id: 'album-1',
    name: 'Low Tide Signals',
    artistName: 'Artist 1',
    artistId: 'artist-1',
    year: 2025,
    songsHydrated: true,
    artists: <ArtistRef>[],
  ),
  songs: songs ?? _songs,
);

void main() {
  late NavisDatabase database;

  setUp(() => database = createTestDatabase());
  tearDown(() => database.close());

  Future<void> pump(
    WidgetTester tester, {
    required Size size,
    required AdaptiveContext context,
    AlbumInfo? info = const AlbumInfo(
      notes: _notes,
      lastFmUrl: 'https://www.last.fm/music/Artist+1/Low+Tide',
      musicBrainzId: _musicBrainzId,
    ),
    double textScale = 1,
    double railInset = 0,
    Set<String> downloaded = const <String>{},
    AlbumTileDownloadState? albumDownload,
    AppNoticeController? notices,
    bool secondaryClicks = false,
  }) async {
    final page = Row(
      children: <Widget>[
        SizedBox(width: railInset),
        const Expanded(child: AlbumDetailScreen(albumId: 'album-1')),
      ],
    );
    setAdaptiveTestViewport(tester, size);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          navisDatabaseProvider.overrideWithValue(database),
          serverConfigStateProvider.overrideWithValue(const AsyncData(null)),
          subsonicApiProvider.overrideWith((_) => null),
          connectivityProvider.overrideWith(
            (_) => Stream.value(const <ConnectivityResult>[
              ConnectivityResult.wifi,
            ]),
          ),
          networkTypeProvider.overrideWithValue(NetworkType.wifi),
          artistTopTrackSeedsProvider.overrideWith(
            (ref, key) async => const <ArtistTopTrackSeed>[],
          ),
          artistDeezerIdProvider.overrideWith((ref, key) async => null),
          albumProvider('album-1').overrideWithValue(AsyncData(_album())),
          albumInfoProvider.overrideWith((ref, id) async => info),
          downloadedSongIdsProvider.overrideWithValue(AsyncData(downloaded)),
          if (albumDownload != null)
            albumTileDownloadStateProvider('album-1')
                .overrideWithValue(albumDownload),
        ],
        child: MaterialApp(
          theme: testTheme(null),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: notices == null
                ? child!
                : AppNoticeScope(notifier: notices, child: child!),
          ),
          // The shell's rail narrows the page without changing the window.
          home: AdaptiveContextScope(
            adaptiveContext: context,
            child: secondaryClicks
                ? AdaptiveInputPolicyScope(
                    policy: resolveAdaptiveInputPolicy(
                      adaptiveContext: context,
                    ),
                    child: page,
                  )
                : page,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
  }

  Future<void> tapAbout(WidgetTester tester) async {
    await tester.ensureVisible(find.byKey(_aboutHeader));
    await tester.pump();
    await tester.tap(find.byKey(_aboutHeader));
    // Let AnimatedSize finish so the expanded links have their final extent.
    await tester.pump(const Duration(milliseconds: 600));
  }

  final notesFinder = find.text(_notes);

  // Opens the Filters menu when it is closed, then taps [key] (the menu
  // closes after a toggle).
  Future<void> toggleFilter(
    WidgetTester tester,
    String button,
    String key,
  ) async {
    final item = find.byKey(ValueKey<String>(key));
    if (item.evaluate().isEmpty) {
      await tester.tap(find.byKey(ValueKey<String>(button)));
      await tester.pump(const Duration(milliseconds: 300));
    }
    await tester.tap(item.first);
    await tester.pump();
    await tester.pump();
  }

  group('About card', () {
    for (final (label, size, context)
        in const <(String, Size, AdaptiveContext)>[
          ('phone', Size(390, 1600), _phone),
          ('split', Size(1366, 1024), _touch),
        ]) {
      testWidgets('$label: collapsed by default, tap expands, tap collapses', (
        tester,
      ) async {
        final launcher = FakeUrlLauncher.install();
        await pump(tester, size: size, context: context);
        expect(find.text('About This Album'), findsOneWidget);
        // One ellipsized preview line; no credit, no links.
        expect(tester.widget<Text>(notesFinder).maxLines, 1);
        expect(find.text(_credit), findsNothing);
        expect(find.text('Last.fm'), findsNothing);
        expect(find.text('MusicBrainz'), findsNothing);

        await tapAbout(tester);
        expect(tester.widget<Text>(notesFinder).maxLines, isNull);
        expect(find.text(_credit), findsOneWidget);
        expect(find.text('Last.fm'), findsOneWidget);
        expect(find.text('MusicBrainz'), findsOneWidget);
        expect(find.byType(ActionChip), findsNothing);
        expect(find.textContaining('Deezer'), findsNothing);

        final musicBrainz = find.text('MusicBrainz');
        // A user drag (not ensureVisible, which jumps the phone hero list)
        // keeps the expanded card mounted; then the link sits on screen.
        await tester.drag(
          find.byType(CustomScrollView).first,
          const Offset(0, -120),
        );
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(musicBrainz);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(launcher.launched, <String>[
          'https://musicbrainz.org/release-group/$_musicBrainzId',
        ]);

        await tapAbout(tester);
        expect(tester.widget<Text>(notesFinder).maxLines, 1);
        expect(find.text(_credit), findsNothing);
        expect(find.text('Last.fm'), findsNothing);
        await dispose(tester);
      });
    }

    testWidgets('links only: card, no preview, no credit', (tester) async {
      await pump(
        tester,
        size: const Size(390, 1600),
        context: _phone,
        info: const AlbumInfo(lastFmUrl: 'https://www.last.fm/music/x'),
      );
      expect(find.byKey(_aboutCard), findsOneWidget);
      await tapAbout(tester);
      expect(find.text(_credit), findsNothing);
      expect(find.text('Last.fm'), findsOneWidget);
      expect(find.text('MusicBrainz'), findsNothing);
      await dispose(tester);
    });

    testWidgets('an invalid MusicBrainz id shows no link', (tester) async {
      await pump(
        tester,
        size: const Size(390, 1600),
        context: _phone,
        info: const AlbumInfo(notes: _notes, musicBrainzId: 'not-a-uuid'),
      );
      await tapAbout(tester);
      expect(find.text('MusicBrainz'), findsNothing);
      expect(find.text('Last.fm'), findsNothing);
      expect(find.text(_credit), findsOneWidget);
      await dispose(tester);
    });

    testWidgets('nothing to show: no card', (tester) async {
      await pump(
        tester,
        size: const Size(390, 1600),
        context: _phone,
        info: const AlbumInfo(notes: '  ', musicBrainzId: 'x'),
      );
      expect(find.byKey(_aboutCard), findsNothing);
      expect(find.text('About This Album'), findsNothing);
      await dispose(tester);
    });

    for (final (size, context) in const <(Size, AdaptiveContext)>[
      (Size(390, 844), _phone),
      (Size(1280, 800), _touch),
      (Size(1280, 800), _desktop),
    ]) {
      testWidgets(
        'long bio expanded at text scale 2.0 does not overflow @$size',
        (tester) async {
          await pump(
            tester,
            size: size,
            context: context,
            textScale: 2,
            info: AlbumInfo(
              notes: List.filled(
                60,
                'A very long biography sentence.',
              ).join(' '),
              lastFmUrl: 'https://www.last.fm/music/x',
              musicBrainzId: _musicBrainzId,
            ),
          );
          await tapAbout(tester);
          expect(tester.takeException(), isNull);
          await dispose(tester);
        },
      );
    }

    testWidgets('header exposes button + expanded semantics', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester, size: const Size(390, 1600), context: _phone);
      SemanticsData data() =>
          tester.getSemantics(find.byKey(_aboutHeader)).getSemanticsData();
      expect(data().flagsCollection.isButton, isTrue);
      expect(data().flagsCollection.isExpanded, Tristate.isFalse);
      await tapAbout(tester);
      expect(data().flagsCollection.isExpanded, Tristate.isTrue);
      handle.dispose();
      await dispose(tester);
    });

    testWidgets('resizing between layouts keeps the expanded state', (
      tester,
    ) async {
      await pump(tester, size: const Size(1366, 1024), context: _touch);
      await tapAbout(tester);
      expect(find.text(_credit), findsOneWidget);
      setAdaptiveTestViewport(tester, const Size(1024, 1366));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(_credit), findsOneWidget);
      await dispose(tester);
    });
  });

  group('LikedDownloadedFilterButton', () {
    testWidgets('badge counts active filters; toggles and keys work', (
      tester,
    ) async {
      var liked = false;
      var downloaded = true;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: Center(
                child: LikedDownloadedFilterButton(
                  buttonKey: const ValueKey<String>('b'),
                  likedKey: const ValueKey<String>('l'),
                  downloadedKey: const ValueKey<String>('d'),
                  likedOnly: liked,
                  downloadedOnly: downloaded,
                  onLikedOnlyChanged: (v) => setState(() => liked = v),
                  onDownloadedOnlyChanged: (v) =>
                      setState(() => downloaded = v),
                ),
              ),
            ),
          ),
        ),
      );
      String? badge() {
        final b = tester.widget<Badge>(find.byType(Badge));
        return b.isLabelVisible ? (b.label! as Text).data : null;
      }

      expect(badge(), '1');
      await toggleFilter(tester, 'b', 'l');
      expect(liked, isTrue);
      expect(badge(), '2');
      await toggleFilter(tester, 'b', 'd');
      expect(downloaded, isFalse);
      expect(badge(), '1');
      await toggleFilter(tester, 'b', 'l');
      expect(badge(), isNull);
    });

    testWidgets('album: a queued download shows the header badge', (
      tester,
    ) async {
      await pump(
        tester,
        size: const Size(390, 1600),
        context: _phone,
        albumDownload: const AlbumTileDownloadState(
          fullyDownloaded: false,
          downloadedTrackCount: 0,
          totalTrackCount: 3,
          queued: true,
          progress: 0,
        ),
      );
      // The header carries the state; there is no "queued" toast to wait for.
      expect(find.byType(AlbumDownloadBadge), findsOneWidget);
      expect(find.text('Queued'), findsOneWidget);
      await dispose(tester);
    });

    testWidgets('album: zero matches explain themselves; Show All restores', (
      tester,
    ) async {
      await pump(
        tester,
        size: const Size(390, 1600),
        context: _phone,
        downloaded: const <String>{'song-1'},
      );
      await toggleFilter(tester, 'album-filter-button', 'album-filter-liked');
      await toggleFilter(
        tester,
        'album-filter-button',
        'album-filter-downloaded',
      );
      // song-3 is liked, song-1 downloaded: both filters match nothing.
      expect(find.text('Wide Track 1'), findsNothing);
      expect(find.text('Wide Track 3'), findsNothing);
      expect(find.text('Show All Tracks'), findsOneWidget);
      await tester.tap(find.text('Show All Tracks'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Wide Track 1'), findsOneWidget);
      expect(find.text('Show All Tracks'), findsNothing);
      await dispose(tester);
    });
  });

  group('wide layout', () {
    final filterButton = find.byKey(
      const ValueKey<String>('album-filter-button'),
    );
    // The header's own More button, not the song rows'.
    final headerMore = find.descendant(
      of: find.byKey(const ValueKey<String>('albumDetailDesktopHeader')),
      matching: find.byIcon(Icons.more_vert),
    );

    testWidgets('1366x1024 touch: info column left, songs beside it', (
      tester,
    ) async {
      await pump(tester, size: const Size(1366, 1024), context: _touch);
      final cover = tester.getRect(find.byType(HeroCoverArt));
      expect(cover.width, 360);
      expect(
        tester.getTopLeft(find.text('Wide Track 1')).dx,
        greaterThan(cover.right),
      );
      expect(
        tester.getSize(find.byType(AdaptiveTrackHeader)).width,
        lessThanOrEqualTo(1200),
      );
      // Songs toolbar owns the filter button.
      final songs = tester.getTopLeft(find.text('Songs'));
      expect(songs.dx, greaterThan(cover.right));
      expect(tester.getTopLeft(filterButton).dx, greaterThan(cover.right));
      // Download and More end at the column edge.
      final card = tester.getRect(find.byKey(_aboutCard));
      final more = tester.getRect(
        find.ancestor(of: headerMore, matching: find.byType(IconButton)).first,
      );
      expect((more.right - card.right).abs(), lessThanOrEqualTo(8));
      expect(card.width, 360);
      expect(tester.takeException(), isNull);
      await dispose(tester);
    });

    testWidgets('1920x1080 desktop: 400 px column and a filter field', (
      tester,
    ) async {
      await pump(tester, size: const Size(1920, 1080), context: _desktop);
      expect(tester.getRect(find.byType(HeroCoverArt)).width, 400);
      expect(find.byType(TextField), findsOneWidget);
      expect(tester.getSize(find.byType(TextField)).width, 200);
      expect(tester.takeException(), isNull);
      await dispose(tester);
    });

    for (final (size, cover) in const <(Size, double)>[
      (Size(1024, 1366), 240),
      (Size(834, 1194), 200),
    ]) {
      testWidgets('touch portrait $size: cover-left header, cover $cover', (
        tester,
      ) async {
        await pump(
          tester,
          size: size,
          context: _touch,
          railInset: size.width == 834 ? 80 : 0,
        );
        final coverRect = tester.getRect(find.byType(HeroCoverArt));
        expect(coverRect.width, cover);
        expect(
          coverRect.bottom,
          lessThanOrEqualTo(tester.getTopLeft(find.text('Wide Track 1')).dy),
        );
        expect(
          tester.getRect(find.text('Low Tide Signals')).left,
          greaterThanOrEqualTo(coverRect.right),
        );
        // Filter lives in the Songs toolbar, not the action row.
        expect(
          tester.getTopLeft(filterButton).dy,
          greaterThan(tester.getBottomLeft(headerMore).dy),
        );
        expect(tester.takeException(), isNull);
        await dispose(tester);
      });
    }

    testWidgets('960x720 desktop splits; last song scrolls into view', (
      tester,
    ) async {
      await pump(tester, size: const Size(960, 720), context: _desktop);
      expect(
        tester.getTopLeft(find.text('Wide Track 1')).dx,
        greaterThan(tester.getRect(find.byType(HeroCoverArt)).right),
      );
      await tester.scrollUntilVisible(
        find.text('Wide Track 30'),
        300,
        scrollable: find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('Wide Track 30'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await dispose(tester);
    });

    for (final context in const <AdaptiveContext>[_touch, _desktop]) {
      testWidgets('1280x800 at text scale 2.0 has no overflow', (tester) async {
        await pump(
          tester,
          size: const Size(1280, 800),
          context: context,
          textScale: 2,
        );
        expect(tester.takeException(), isNull);
        await dispose(tester);
      });
    }
  });

  // #1852: on a portrait phone Rate opens a dialog; expanding in the row ran
  // past the screen edge.
  group('phone album rating', () {
    final rate = find.byTooltip('Rating');
    final dialog = find.byType(AlertDialog);
    Finder star(int i) => find.descendant(
      of: dialog,
      matching: find.bySemanticsLabel(RegExp('^Rate $i star')),
    );

    Future<void> seed(int? rating) async {
      await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
        // No artist row in this database, so no foreign key to it.
        _album().album.toCompanion(true).copyWith(artistId: const Value(null)),
      ]);
      await database.libraryDao.setEntityRating('album', 'album-1', rating);
    }

    Future<int?> stored() async =>
        (await database.select(database.albumsTable).getSingle()).userRating;

    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      // Long enough for a page transition to leave the old page offstage.
      await tester.pump(const Duration(milliseconds: 600));
    }

    Future<void> open(WidgetTester tester) async {
      await tester.tap(rate);
      await settle(tester);
    }

    for (final width in const <double>[320, 360, 390, 430]) {
      for (final scale in const <double>[1, 1.3, 2]) {
        testWidgets('$width at text scale $scale: dialog, nothing past edge', (
          tester,
        ) async {
          await seed(3);
          await pump(
            tester,
            size: Size(width, 844),
            context: _phone,
            textScale: scale,
          );
          await tester.pump();
          for (final button in <Finder>[
            rate,
            find.byTooltip('Show menu').first,
          ]) {
            expect(tester.getRect(button).right, lessThanOrEqualTo(width));
          }
          await open(tester);
          expect(dialog, findsOneWidget);
          for (var i = 1; i <= 5; i++) {
            expect(tester.getRect(star(i)).right, lessThanOrEqualTo(width));
          }
          expect(tester.takeException(), isNull);
          await dispose(tester);
        });
      }
    }

    testWidgets('320: icon-only, 48 px, name and rating announced', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await seed(3);
      await pump(tester, size: const Size(320, 844), context: _phone);
      await tester.pump();
      expect(find.text('3/5'), findsNothing);
      // The tap target, which is larger than the drawn button.
      final target = tester.getSize(
        find.ancestor(of: rate, matching: find.byType(IconButton)),
      );
      expect(target.width, greaterThanOrEqualTo(48));
      expect(target.height, greaterThanOrEqualTo(48));
      final data = tester
          .getSemantics(find.byIcon(Icons.star_rounded).first)
          .getSemanticsData();
      expect(data.label, 'Rating');
      expect(data.value, '3/5');
      handle.dispose();
      await dispose(tester);
    });

    testWidgets('a choice saves and closes; the same star clears', (
      tester,
    ) async {
      await seed(null);
      await pump(tester, size: const Size(390, 844), context: _phone);
      await open(tester);
      await tester.tap(star(4));
      await settle(tester);
      expect(dialog, findsNothing);
      expect(await stored(), 4);
      expect(find.text('4/5'), findsOneWidget);

      await open(tester);
      await tester.tap(star(4));
      await settle(tester);
      expect(await stored(), isNull);
      await dispose(tester);
    });

    testWidgets('Cancel and back leave the rating alone', (tester) async {
      await seed(2);
      await pump(tester, size: const Size(390, 844), context: _phone);
      await open(tester);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(dialog, findsNothing);

      await open(tester);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(dialog, findsNothing);
      expect(find.byType(AlbumDetailScreen), findsOneWidget);
      expect(await stored(), 2);
      await dispose(tester);
    });

    testWidgets('a double tap neither pops the page nor clears', (
      tester,
    ) async {
      await seed(null);
      await pump(tester, size: const Size(390, 844), context: _phone);
      // The page must be poppable for a stray second pop to show.
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const AdaptiveContextScope(
            adaptiveContext: _phone,
            child: AlbumDetailScreen(albumId: 'album-1'),
          ),
        ),
      );
      await settle(tester);
      await open(tester);
      await tester.tap(star(4));
      // The dialog is leaving, so this one lands on nothing.
      await tester.tap(star(4), warnIfMissed: false);
      await settle(tester);
      expect(dialog, findsNothing);
      expect(navigator.canPop(), isTrue);
      expect(await stored(), 4);
      await dispose(tester);
    });

    testWidgets('a change while the dialog is open shows in it', (
      tester,
    ) async {
      await seed(1);
      await pump(tester, size: const Size(390, 844), context: _phone);
      await open(tester);
      await database.libraryDao.setEntityRating('album', 'album-1', 5);
      await settle(tester);
      expect(
        find.descendant(of: dialog, matching: find.byIcon(Icons.star)),
        findsNWidgets(5),
      );
      await dispose(tester);
    });

    testWidgets('a choice after the page closed still saves', (tester) async {
      await seed(null);
      await pump(tester, size: const Size(390, 844), context: _phone);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      final page = MaterialPageRoute<void>(
        builder: (_) => const AdaptiveContextScope(
          adaptiveContext: _phone,
          child: AlbumDetailScreen(albumId: 'album-1'),
        ),
      );
      navigator.push(page);
      await settle(tester);
      await open(tester);
      navigator.removeRoute(page);
      await settle(tester);
      await tester.tap(star(3));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(dialog, findsNothing);
      expect(await stored(), 3);
      await dispose(tester);
    });

    for (final (label, size, context)
        in const <(String, Size, AdaptiveContext)>[
          ('portrait tablet', Size(600, 960), _touch),
          ('landscape phone', Size(568, 320), _phone),
        ]) {
      testWidgets('$label still rates in the row', (tester) async {
        await seed(null);
        await pump(tester, size: size, context: context);
        // Below the fold in a short window, so not built yet.
        await tester.dragUntilVisible(
          rate,
          find.byType(CustomScrollView).first,
          const Offset(0, -80),
        );
        await tester.pump(const Duration(milliseconds: 600));
        await tester.tap(rate);
        await settle(tester);
        expect(dialog, findsNothing);
        expect(find.byIcon(Icons.close), findsOneWidget);
        await dispose(tester);
      });
    }

    for (final (label, start, end) in const <(String, Size, Size)>[
      ('a split screen wider than tall', Size(390, 380), Size(390, 380)),
      ('turning with the stars open', Size(590, 380), Size(380, 590)),
    ]) {
      testWidgets('$label ends in a row that fits', (tester) async {
        await seed(null);
        await pump(tester, size: start, context: _phone);
        await tester.dragUntilVisible(
          rate,
          find.byType(CustomScrollView).first,
          const Offset(0, -80),
        );
        await tester.pump(const Duration(milliseconds: 600));
        if (start != end) {
          await tester.tap(rate);
          await settle(tester);
          expect(find.byIcon(Icons.close), findsOneWidget);
          tester.view.physicalSize = end * tester.view.devicePixelRatio;
          await settle(tester);
        }
        expect(find.byIcon(Icons.close), findsNothing);
        await tester.ensureVisible(rate);
        await settle(tester);
        await tester.tap(rate);
        await settle(tester);
        expect(dialog, findsOneWidget);
        expect(tester.takeException(), isNull);
        await dispose(tester);
      });
    }

    testWidgets('a rating cleared elsewhere shows cleared and can be set', (
      tester,
    ) async {
      await seed(3);
      await pump(tester, size: const Size(390, 844), context: _phone);
      await open(tester);
      await database.libraryDao.setEntityRating('album', 'album-1', null);
      await settle(tester);
      expect(
        find.descendant(of: dialog, matching: find.byIcon(Icons.star)),
        findsNothing,
      );
      await tester.tap(star(3));
      await settle(tester);
      expect(await stored(), 3);
      await dispose(tester);
    });

    testWidgets('a failed save says so', (tester) async {
      await seed(2);
      await database.customStatement(
        'CREATE TRIGGER no_rating BEFORE UPDATE ON albums '
        "BEGIN SELECT RAISE(ABORT, 'no'); END",
      );
      final notices = AppNoticeController();
      addTearDown(notices.dispose);
      await pump(
        tester,
        size: const Size(390, 844),
        context: _phone,
        notices: notices,
      );
      await open(tester);
      await tester.tap(star(4));
      await settle(tester);
      expect(dialog, findsNothing);
      expect(notices.notice?.message, 'Could not update rating.');
      expect(await stored(), 2);
      await dispose(tester);
    });

    testWidgets('wide layout still rates in the row', (tester) async {
      await seed(null);
      await pump(tester, size: const Size(1280, 800), context: _desktop);
      await tester.tap(rate);
      await settle(tester);
      expect(dialog, findsNothing);
      expect(find.byIcon(Icons.close), findsOneWidget);
      await dispose(tester);
    });
  });

  // N6 P2b: the song menu opens as an anchored popover on tablets, the bottom
  // sheet on phones.
  group('song menu', () {
    final popover = find.byKey(
      const ValueKey<String>('desktopAnchoredPopover'),
    );

    // The host may be a desktop; these are touch devices.
    setUp(() {
      debugDesktopRuntimeOverride = false;
      addTearDown(() => debugDesktopRuntimeOverride = null);
    });

    void expectPopover() {
      expect(popover, findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        find.descendant(of: popover, matching: find.byType(SongSheetHeader)),
        findsOneWidget,
      );
    }

    testWidgets('tablet: the more button opens the popover', (tester) async {
      await pump(tester, size: const Size(1024, 1366), context: _touch);
      // Index 0 is the header's More button, 1 the first song's.
      final more = find.byIcon(Icons.more_vert).at(1);
      await tester.ensureVisible(more);
      await tester.tap(more);
      await tester.pump(const Duration(seconds: 1));
      expectPopover();
      await dispose(tester);
    });

    testWidgets('tablet: long-press opens the popover', (tester) async {
      await pump(tester, size: const Size(1024, 1366), context: _touch);
      await tester.longPress(find.text('Wide Track 1'));
      await tester.pump(const Duration(seconds: 1));
      expectPopover();
      await dispose(tester);
    });

    Future<void> settleDialog(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
    }

    Future<void> openSongRating(
      WidgetTester tester, {
      int? rating,
      AppNoticeController? notices,
    }) async {
      // The song row alone: no album row here for its foreign key.
      await database
          .into(database.songsTable)
          .insert(
            _songs.first
                .toCompanion(true)
                .copyWith(
                  albumId: const Value(null),
                  userRating: Value(rating),
                ),
          );
      // The desktop context menu is the song route that opens the dialog;
      // the tablet popover and phone sheet have inline stars.
      await pump(
        tester,
        size: const Size(1280, 800),
        context: _desktop,
        notices: notices,
        secondaryClicks: true,
      );
      await tester.tap(find.text('Wide Track 1'), buttons: kSecondaryButton);
      await settleDialog(tester);
      await tester.tap(find.text('Rating'));
      await settleDialog(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      // One more frame so the stars are in the semantics tree.
      await settleDialog(tester);
    }

    Future<int?> songRating() async =>
        (await database.select(database.songsTable).getSingle()).userRating;

    Finder star3() => find.bySemanticsLabel('Rate 3 stars');

    testWidgets(
      'desktop: Rating opens the dialog; a star saves and closes it',
      (tester) async {
        await openSongRating(tester);
        await tester.tap(star3());
        // The dialog is leaving, so this one lands on nothing.
        await tester.tap(star3(), warnIfMissed: false);
        await settleDialog(tester);
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.byType(AlbumDetailScreen), findsOneWidget);
        expect(await songRating(), 3);
        await dispose(tester);
      },
    );

    testWidgets('song rating: Cancel keeps it', (tester) async {
      await openSongRating(tester, rating: 2);
      await tester.tap(find.text('Cancel'));
      await settleDialog(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(await songRating(), 2);
      await dispose(tester);
    });

    testWidgets('song rating cleared elsewhere can be set again', (
      tester,
    ) async {
      await openSongRating(tester, rating: 3);
      await database.libraryDao.setEntityRating('song', 'song-1', null);
      await settleDialog(tester);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byIcon(Icons.star),
        ),
        findsNothing,
      );
      await tester.tap(star3());
      await settleDialog(tester);
      expect(await songRating(), 3);
      await dispose(tester);
    });

    testWidgets('a failed song rating says so', (tester) async {
      await database.customStatement(
        'CREATE TRIGGER no_rating BEFORE UPDATE ON songs '
        "BEGIN SELECT RAISE(ABORT, 'no'); END",
      );
      final notices = AppNoticeController();
      addTearDown(notices.dispose);
      await openSongRating(tester, rating: 2, notices: notices);
      await tester.tap(star3());
      await settleDialog(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(notices.notice?.message, 'Could not update rating.');
      expect(await songRating(), 2);
      await dispose(tester);
    });

    testWidgets('phone: long-press keeps the bottom sheet', (tester) async {
      await pump(tester, size: const Size(390, 844), context: _phone);
      await tester.longPress(find.text('Wide Track 1'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(popover, findsNothing);
      await dispose(tester);
    });
  });
}
