import 'package:audio_service/audio_service.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/artist_links_line.dart';
import 'package:navis/src/features/player/presentation/media_info.dart';
import 'package:navis/src/features/player/presentation/now_playing_phone_layout.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/navis_theme.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/now_playing_harness.dart';
import '../../../../helpers/test_database.dart';

const _playback = PlaybackSnapshot(
  queueSongIds: <String>['s1'],
  currentSongId: 's1',
  currentIndex: 0,
  playing: false,
  processingState: AudioProcessingState.ready,
  position: Duration(seconds: 92),
  duration: Duration(minutes: 4, seconds: 36),
  bufferedPosition: Duration.zero,
  shuffleMode: AudioServiceShuffleMode.none,
  repeatMode: AudioServiceRepeatMode.none,
);

const _names = <String>[
  'Gorillaz', 'Tyler, The Creator', 'Little Simz', 'Earth, Wind & Fire', //
  'Kano', 'Popcaan', 'Vince Staples', 'De La Soul', 'Danny Brown', 'Kelela',
  'Mavis Staples', 'Pusha T', 'D.R.A.M.', 'Jehnny Beth', 'Peven Everett',
  'Jamie Principle', 'Zebra Katz', 'Grace Jones', 'Anthony Hamilton',
  'Carly Simon', 'Noel Gallagher', 'Benjamin Clementine', 'Bobby Womack',
  'Lou Reed',
];

List<ArtistRef> _artists(int count) => <ArtistRef>[
  for (var i = 0; i < count; i++) ArtistRef(id: 'a$i', name: _names[i]),
];

Future<void> _pump(
  WidgetTester tester,
  List<ArtistRef> artists, {
  Size size = const Size(390, 844),
  double textScale = 1,
  bool embedded = false,
  TextDirection direction = TextDirection.ltr,
}) async {
  setAdaptiveTestViewport(tester, size);
  final song = SongsTableData(
    id: 's1',
    title: 'Momentary Bliss',
    artistId: artists.first.id,
    artistName: artists.first.name,
    albumName: 'Isolation',
    artists: artists.length > 1 ? artists : null,
    isProvisional: false,
    isExternal: false,
  );
  final container = createNowPlayingContainer(
    overrides: [
      currentMediaItemProvider.overrideWithValue(
        AsyncData(
          MediaItem(
            id: 's1',
            title: song.title,
            artist: song.artistName,
            album: song.albumName,
          ),
        ),
      ),
      songByIdProvider.overrideWith((ref, id) => Stream.value(song)),
      songServerDetailsProvider.overrideWith((ref, id) async => null),
      serverUserIsAdminProvider.overrideWith((ref) async => false),
      songDownloadStateProvider.overrideWith(
        (ref, id) => SongDownloadState.none,
      ),
    ],
  );
  emitNowPlayingPlayback(container, _playback);
  final router = GoRouter(
    routes: <RouteBase>[
      GoRoute(
        path: '/',
        builder: (_, _) =>
            Scaffold(body: NowPlayingScreen(wideEmbeddedMode: embedded)),
      ),
      GoRoute(
        path: '/library/artists/:id',
        builder: (_, state) => Text('artist ${state.pathParameters['id']}'),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        debugShowCheckedModeBanner: false,
        theme: buildDarkTheme(const Color(0xFFFFB4A6)),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: Directionality(textDirection: direction, child: child!),
        ),
      ),
    ),
  );
  await _settle(tester);
}

// A marquee never settles.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

final _links = find.descendant(
  of: find.byType(ArtistLinksLine),
  matching: find.byType(GestureDetector),
);

Set<double> _linkTops(WidgetTester tester) => <double>{
  for (var i = 0; i < _links.evaluate().length; i++)
    tester.getRect(_links.at(i)).top,
};

Rect _transport(WidgetTester tester) => tester.getRect(
  find.byWidgetPredicate(
    (w) => w.runtimeType.toString() == '_TransportControls',
  ),
);

void main() {
  setUpAll(() async {
    final inter = FontLoader(navisFontFamily)
      ..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'));
    await inter.load();
  });

  group('fitArtistNames', () {
    // 10 per character; the separator is 30.
    ({List<int> perLine, int hidden}) fit(
      List<String> names,
      double width, [
      int lines = 1,
    ]) => fitArtistNames(
      names,
      measure: (s) => s.length * 10,
      maxWidth: width,
      maxLines: lines,
    );

    void expectFit(
      ({List<int> perLine, int hidden}) got,
      List<int> perLine,
      int hidden,
    ) {
      expect(got.perLine, perLine);
      expect(got.hidden, hidden);
    }

    test('all names when they fit', () {
      expectFit(fit(['Alpha', 'Gamma', 'Delta'], 210), [3], 0);
    });

    test('a second line before "+N"', () {
      final names = ['Alpha', 'Gamma', 'Delta'];
      expectFit(fit(names, 170), [1], 2);
      expectFit(fit(names, 170, 2), [2, 1], 0);
    });

    test('24 names fill the lines and count the rest', () {
      final many = fit(_names, 400, 2);
      expect(many.perLine, hasLength(2));
      expect(many.hidden, greaterThan(0));
      expect(many.perLine.fold(0, (a, b) => a + b) + many.hidden, 24);
    });

    test('a short name counts only its own width', () {
      expect(fit(['a', 'b'], 50).hidden, 0);
      expect(fit(['a', 'b'], 49).hidden, 1);
    });

    test('an overlong first name still shows, with the rest counted', () {
      expectFit(fit(['x' * 80, 'Beta', 'Gamma'], 200), [1], 2);
    });
  });

  group('phone layout', () {
    NowPlayingPhoneLayout compute(double width, double height, int lines) =>
        NowPlayingPhoneLayout.compute(
          width: width,
          height: height,
          textScaler: TextScaler.noScaling,
          artistLines: lines,
        );

    test('a second artist line is budgeted, not overflowed', () {
      final one = compute(390, 790, 1);
      final two = compute(390, 790, 2);
      expect(one.artistLines, 1);
      expect(two.artistLines, 2);
      expect(two.titleBlock, greaterThan(one.titleBlock + 20));
      expect(two.artSize, lessThanOrEqualTo(one.artSize));
    });

    test('short phones and a floor-sized cover keep one line', () {
      expect(compute(360, 590, 2).artistLines, 1);
      var refused = 0;
      for (var height = 600.0; height < 900; height += 5) {
        final layout = NowPlayingPhoneLayout.compute(
          width: 390,
          height: height,
          textScaler: const TextScaler.linear(2),
          artistLines: 2,
        );
        expect(layout.artistLines == 2 && layout.scalesUpper, isFalse);
        if (layout.tier != NowPlayingPhoneTier.short &&
            layout.artistLines == 1) {
          refused++;
        }
      }
      expect(refused, greaterThan(0));
    });
  });

  group('Now Playing', () {
    testWidgets('tapping a name opens that artist', (tester) async {
      await _pump(tester, _artists(3));
      expect(find.text(' • '), findsNWidgets(2));
      await tester.tap(find.text('Tyler, The Creator'));
      await _settle(tester);
      expect(find.text('artist a1'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('the folded album keeps the share one artist leaves it', (
      tester,
    ) async {
      const size = Size(320, 568);
      await _pump(tester, _artists(1), size: size, textScale: 2);
      final alone = tester.getSize(find.text('Isolation').first).width;
      await tester.pumpWidget(const SizedBox.shrink());
      await _pump(tester, _artists(24), size: size, textScale: 2);
      expect(
        tester.getSize(find.text('Isolation').first).width,
        greaterThanOrEqualTo(alone),
      );
    }, skip: !sqliteAvailable);

    testWidgets('the bullet sits midway between its names', (tester) async {
      await _pump(tester, _artists(3));
      final separator = tester.renderObject<RenderParagraph>(
        find.text(' • ').first,
      );
      final bullet = separator
          .getBoxesForSelection(
            const TextSelection(baseOffset: 1, extentOffset: 2),
          )
          .single
          .toRect();
      expect(bullet.center.dx, closeTo(separator.size.width / 2, 1));
    }, skip: !sqliteAvailable);

    testWidgets('the gaps between names are exactly the separator', (
      tester,
    ) async {
      await _pump(tester, const <ArtistRef>[
        ArtistRef(id: 'k', name: 'Kano'),
        ArtistRef(id: 'm', name: 'Mo'),
        ArtistRef(id: 'z', name: 'Zed'),
      ]);
      Rect text(Finder finder) => tester.getRect(
        find.descendant(of: find.byType(ArtistLinksLine), matching: finder),
      );
      final separators = find.text(' • ');
      final names = ['Kano', 'Mo', 'Zed'];
      for (var i = 0; i < 2; i++) {
        final separator = text(separators.at(i));
        expect(text(find.text(names[i])).right, separator.left);
        expect(text(find.text(names[i + 1])).left, separator.right);
        // The separator is part of the name before it, up to the next one.
        expect(tester.getRect(_links.at(i)).right, separator.right);
        expect(tester.getRect(_links.at(i + 1)).left, separator.right);
      }
      expect(find.bySemanticsLabel(RegExp('•')), findsNothing);
      expect(find.bySemanticsLabel('Kano'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('the bullet before "+N" belongs to "+N"', (tester) async {
      await _pump(tester, _artists(24));
      final more = find.textContaining('+');
      final bullet = tester.getRect(find.text(' • ').last);
      expect(bullet.right, tester.getRect(more).left);
      await tester.tapAt(bullet.center);
      await tester.pumpAndSettle();
      expect(find.byType(ActionChip), findsNWidgets(25));
    }, skip: !sqliteAvailable);

    testWidgets('"+N" opens Track Info with every chip', (tester) async {
      await _pump(tester, _artists(24));
      expect(_linkTops(tester), hasLength(2));
      await tester.tap(find.textContaining('+'));
      await _settle(tester);
      expect(find.text('Show Less'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('one artist is drawn as before', (tester) async {
      await _pump(tester, _artists(1));
      expect(find.byType(ArtistLinksLine), findsNothing);
    }, skip: !sqliteAvailable);

    testWidgets('names that fit one line do not move the controls', (
      tester,
    ) async {
      await _pump(tester, _artists(1));
      final alone = _transport(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      await _pump(tester, const [
        ArtistRef(id: 'a0', name: 'Kano'),
        ArtistRef(id: 'a1', name: 'Popcaan'),
      ]);
      expect(_linkTops(tester), hasLength(1));
      expect(_transport(tester), alone);
    }, skip: !sqliteAvailable);

    testWidgets('an entry without an id is not a link', (tester) async {
      await _pump(tester, const [
        ArtistRef(id: 'a0', name: 'Kano'),
        ArtistRef(id: '', name: 'Popcaan'),
      ]);
      expect(find.text('Popcaan'), findsOneWidget);
      expect(_links, findsOneWidget);
    }, skip: !sqliteAvailable);

    for (final (name, size, scale, embedded, rtl, lines)
        in <(String, Size, double, bool, bool, int)>[
          ('390x844', const Size(390, 844), 1, false, false, 2),
          ('390x844 RTL', const Size(390, 844), 1, false, true, 2),
          ('360x640', const Size(360, 640), 1, false, false, 1),
          ('320x568 at 200%', const Size(320, 568), 2, false, false, 1),
          ('landscape', const Size(844, 390), 1, false, false, 1),
          ('tablet portrait', const Size(800, 1280), 1, false, false, 2),
          ('tablet landscape', const Size(1280, 800), 1, false, false, 1),
          ('tablet pane', const Size(633, 669), 1, true, false, 0),
        ]) {
      testWidgets('24 artists at $name keep the album and their links', (
        tester,
      ) async {
        await _pump(
          tester,
          _artists(24),
          size: size,
          textScale: scale,
          embedded: embedded,
          direction: rtl ? TextDirection.rtl : TextDirection.ltr,
        );
        expect(tester.takeException(), isNull);
        // 0: the pane's height decides.
        if (lines > 0) expect(_linkTops(tester), hasLength(lines));
        final album = tester.getRect(find.text('Isolation').first);
        expect((Offset.zero & size).overlaps(album), isTrue);
        expect(album.height, greaterThan(0));
        for (var i = 0; i < _links.evaluate().length; i++) {
          final link = tester.getRect(_links.at(i));
          expect(link.overlaps(album), isFalse);
        }
        expect(find.textContaining('+'), findsOneWidget);
        if (lines != 1) return;
        // One line of links leaves the controls where one artist has them.
        final many = _transport(tester);
        await tester.pumpWidget(const SizedBox.shrink());
        await _pump(tester, _artists(1), size: size, textScale: scale);
        expect(_transport(tester), many);
      }, skip: !sqliteAvailable);
    }
  });
}
