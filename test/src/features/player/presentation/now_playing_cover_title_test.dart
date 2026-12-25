import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/cover_art_source.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_backdrop.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/artwork_shape.dart';

import '../../../../helpers/failing_cover_cache_manager.dart';
import '../../../../helpers/fake_playback_handler.dart';
import '../../../../helpers/now_playing_harness.dart';
import '../../../../helpers/test_database.dart';

/// Characterization of the Now Playing cover, title block and backdrop feed:
/// what the parts extraction (N1b) must keep. Phone size throughout, the
/// layouts differ only in geometry.
class _Handler extends InertPlaybackHandler {
  int skipNextCalls = 0;

  @override
  Future<void> skipToNext() async => skipNextCalls++;
}

const _playback = PlaybackSnapshot(
  queueSongIds: <String>['song-1', 'song-2'],
  currentSongId: 'song-1',
  currentIndex: 0,
  playing: true,
  processingState: AudioProcessingState.ready,
  position: Duration(seconds: 42),
  duration: Duration(minutes: 3, seconds: 30),
  bufferedPosition: Duration(minutes: 1),
  shuffleMode: AudioServiceShuffleMode.none,
  repeatMode: AudioServiceRepeatMode.none,
);

PlaybackSnapshot _radio({
  String? title = 'Midnight Drive',
  String? artist = 'The Night Owls',
  String? art,
}) => _playback.copyWith(
  radioStation: RadioStationMetadata(
    stationId: 'radio-1',
    stationName: 'Night Drive FM',
    streamUrl: 'https://example.com/radio',
    nowPlayingTitle: title,
    nowPlayingArtist: artist,
    nowPlayingArtUrl: art,
  ),
);

SongsTableData _song({
  String title = 'Midnight Drive',
  String? coverArt,
  int? coverArtRevision,
  bool external = false,
}) => SongsTableData(
  id: 'song-1',
  title: title,
  artistName: 'The Night Owls',
  albumName: 'City Lights',
  coverArt: coverArt,
  coverArtRevision: coverArtRevision,
  suffix: 'flac',
  bitRate: 900,
  duration: 210,
  isProvisional: false,
  isExternal: external,
);

const _mediaArt = 'https://example.test/media-art.jpg';
const _stationArt = 'https://example.test/station-art.png';

MediaItem _item({
  String title = 'Midnight Drive',
  String? artUrl,
  String artist = 'The Night Owls',
  String album = 'City Lights',
}) => MediaItem(
  id: 'song-1',
  title: title,
  artist: artist,
  album: album,
  artUri: artUrl == null ? null : Uri.parse(artUrl),
);

/// Pumps the screen at phone size with the song row, media item and playback
/// given. No network and no database path is reachable from the artwork.
Future<({ProviderContainer container, _Handler handler})> _pump(
  WidgetTester tester, {
  required PlaybackSnapshot playback,
  SongsTableData? song,
  MediaItem? item,
}) async {
  final handler = _Handler();
  final container = createNowPlayingContainer(
    overrides: <Override>[
      audioHandlerProvider.overrideWithValue(handler),
      connectivityProvider.overrideWith((_) => const Stream.empty()),
      currentMediaItemProvider.overrideWithValue(AsyncData(item)),
      songByIdProvider.overrideWith((ref, id) => Stream.value(song)),
      coverArtImageSourceProvider.overrideWith((ref, key) async => null),
      coverArtCacheManagerProvider.overrideWithValue(
        FailingCoverCacheManager(),
      ),
    ],
  );
  emitNowPlayingPlayback(container, playback);
  await pumpPlainNowPlayingScreen(
    tester,
    container,
    viewport: const Size(390, 844),
  );
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(tester.takeException(), isNull);
  return (container: container, handler: handler);
}

NowPlayingBackdrop _backdrop(WidgetTester tester) =>
    tester.widget<NowPlayingBackdrop>(find.byType(NowPlayingBackdrop));

/// The private cover widgets are found by name: they are the contract the
/// phone-layout test already relies on.
Finder _named(String name) =>
    find.byWidgetPredicate((w) => w.runtimeType.toString() == name);

Finder get _radioCover => _named('_RadioCoverArt');
Finder get _trackInfo => _named('_TrackInfo');

Finder _songCover(String id) => find.byWidgetPredicate(
  (w) =>
      w is CoverArtImage &&
      w.coverArtId == id &&
      w.shape == ArtworkShapeRole.nowPlaying,
);

Finder get _swipeCover => find.byWidgetPredicate((w) {
  final key = w.key;
  return w is GestureDetector &&
      key is ValueKey<String> &&
      key.value.startsWith('cover-');
});

AppLocalizations _l10n(WidgetTester tester) =>
    AppLocalizations.of(tester.element(find.byType(NowPlayingScreen)))!;

void main() {
  group('backdrop feed', () {
    testWidgets('a song feeds its cover id, revision and media art', (
      tester,
    ) async {
      await _pump(
        tester,
        playback: _playback,
        song: _song(coverArt: 'cover-1', coverArtRevision: 7),
        item: _item(artUrl: _mediaArt),
      );
      final backdrop = _backdrop(tester);
      expect(backdrop.coverArtId, 'cover-1');
      expect(backdrop.coverArtRevision, 7);
      expect(backdrop.artUrl, _mediaArt);
      expect(backdrop.hasActivePlayback, isTrue);
    }, skip: !sqliteAvailable);

    testWidgets('radio feeds no cover id and the station art', (tester) async {
      await _pump(
        tester,
        playback: _radio(art: _stationArt),
        song: _song(coverArt: 'cover-1'),
        item: _item(artUrl: _mediaArt),
      );
      final backdrop = _backdrop(tester);
      expect(backdrop.coverArtId, isNull);
      expect(backdrop.artUrl, _stationArt);
    }, skip: !sqliteAvailable);

    testWidgets('an external song without a cover id feeds the media art', (
      tester,
    ) async {
      await _pump(
        tester,
        playback: _playback,
        song: _song(external: true),
        item: _item(artUrl: _mediaArt),
      );
      final backdrop = _backdrop(tester);
      expect(backdrop.coverArtId, isNull);
      expect(backdrop.artUrl, _mediaArt);
    }, skip: !sqliteAvailable);

    testWidgets('nothing playing is not active playback', (tester) async {
      await _pump(tester, playback: const PlaybackSnapshot.idle());
      final backdrop = _backdrop(tester);
      expect(backdrop.hasActivePlayback, isFalse);
      expect(backdrop.coverArtId, isNull);
      expect(backdrop.artUrl, isNull);
    }, skip: !sqliteAvailable);
  });

  group('cover branch', () {
    testWidgets('radio without art shows the quiet no-cover tile', (
      tester,
    ) async {
      await _pump(tester, playback: _radio());
      final tile = find.descendant(
        of: _radioCover,
        matching: find.byType(CoverArtImage),
      );
      expect(tile, findsOneWidget);
      final colors = Theme.of(tester.element(tile)).colorScheme;
      final box = tester.widget<Container>(
        find.descendant(of: tile, matching: find.byType(Container)),
      );
      final decoration = box.decoration! as BoxDecoration;
      expect(
        decoration.color ?? decoration.gradient!.colors.last,
        colors.surfaceContainerHighest,
      );
      final icon = tester.widget<Icon>(
        find.descendant(of: tile, matching: find.byIcon(Icons.radio)),
      );
      expect(icon.color, colors.onSurfaceVariant.withValues(alpha: 0.5));
    }, skip: !sqliteAvailable);

    testWidgets('a cover id shows the Now Playing shaped cover', (
      tester,
    ) async {
      await _pump(
        tester,
        playback: _playback,
        song: _song(coverArt: 'cover-1'),
        item: _item(artUrl: _mediaArt),
      );
      expect(_songCover('cover-1'), findsOneWidget);
      expect(_radioCover, findsNothing);
    }, skip: !sqliteAvailable);

    testWidgets('media art without a cover id shows the external art', (
      tester,
    ) async {
      await _pump(
        tester,
        playback: _playback,
        song: _song(external: true),
        item: _item(artUrl: _mediaArt),
      );
      expect(_radioCover, findsOneWidget);
      expect(_songCover('cover-1'), findsNothing);
      expect(tester.widget(_radioCover), isNotNull);
      expect((tester.widget(_radioCover) as dynamic).artUrl, _mediaArt);
    }, skip: !sqliteAvailable);

    testWidgets('no art at all shows the cover placeholder', (tester) async {
      await _pump(tester, playback: _playback, song: _song(), item: _item());
      expect(_radioCover, findsNothing);
      final placeholder = find.byWidgetPredicate(
        (w) =>
            w is CoverArtImage &&
            w.coverArtId == null &&
            w.shape == ArtworkShapeRole.nowPlaying,
      );
      expect(placeholder, findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('radio shows the station art widget', (tester) async {
      await _pump(
        tester,
        playback: _radio(art: _stationArt),
        item: _item(artUrl: _mediaArt),
      );
      expect(_radioCover, findsOneWidget);
      expect((tester.widget(_radioCover) as dynamic).artUrl, _stationArt);
    }, skip: !sqliteAvailable);
  });

  group('title text chain', () {
    testWidgets('radio prefers the live title, then the station name', (
      tester,
    ) async {
      await _pump(tester, playback: _radio());
      expect(find.text('Midnight Drive'), findsOneWidget);
      expect(find.text('The Night Owls'), findsOneWidget);
      expect(find.text('LIVE'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('radio without live metadata falls back to the station', (
      tester,
    ) async {
      // Not tested: the third step (l10n.radioTitle) is unreachable: radio mode
      // means a station exists, and a station always has a name.
      await _pump(tester, playback: _radio(title: null, artist: null));
      expect(find.text('Night Drive FM'), findsNWidgets(2));
      expect(find.text('LIVE'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('a song row beats the media item', (tester) async {
      await _pump(
        tester,
        playback: _playback,
        song: _song(title: 'Row Title'),
        item: _item(title: 'Item Title', artist: 'Item Artist'),
      );
      expect(find.text('Row Title'), findsOneWidget);
      expect(find.text('Item Title'), findsNothing);
      expect(find.text('The Night Owls'), findsOneWidget);
      expect(find.text('City Lights'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('no song row shows the media item', (tester) async {
      await _pump(
        tester,
        playback: _playback,
        item: _item(
          title: 'Item Title',
          artist: 'Item Artist',
          album: 'Item Album',
        ),
      );
      expect(find.text('Item Title'), findsOneWidget);
      expect(find.text('Item Artist'), findsOneWidget);
      expect(find.text('Item Album'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('neither song nor media item shows the unknown strings', (
      tester,
    ) async {
      await _pump(tester, playback: _playback);
      final l10n = _l10n(tester);
      expect(find.text(l10n.nowPlayingUnknownTrack), findsOneWidget);
      expect(find.text(l10n.nowPlayingUnknownArtist), findsOneWidget);
      expect(find.text(l10n.nowPlayingUnknownAlbum), findsOneWidget);
    }, skip: !sqliteAvailable);
  });

  group('title taps', () {
    testWidgets('a song with a title is tappable', (tester) async {
      await _pump(tester, playback: _playback, song: _song());
      final tappable = tester.widget(_trackInfo) as dynamic;
      expect(tappable.onTitleTap, isNotNull);
      expect(tappable.onArtistTap, isNotNull);
      expect(tappable.onAlbumTap, isNotNull);
      expect(tappable.artistLinks, isNull);
    }, skip: !sqliteAvailable);

    testWidgets('a song with an empty title is not tappable', (tester) async {
      await _pump(
        tester,
        playback: _playback,
        song: _song(title: ''),
      );
      expect((tester.widget(_trackInfo) as dynamic).onTitleTap, isNull);
    }, skip: !sqliteAvailable);

    testWidgets('radio splits a semicolon artist into two links', (
      tester,
    ) async {
      await _pump(tester, playback: _radio(artist: 'A; B'));
      final info = tester.widget(_trackInfo) as dynamic;
      final links = info.artistLinks as List;
      expect(links.map((dynamic l) => l.name), <String>['A', 'B']);
      expect(links.every((dynamic l) => l.onTap != null), isTrue);
      expect(info.onArtistTap, isNull);
      expect(info.onAlbumTap, isNull);
      expect(info.onTitleTap, isNotNull);
      expect(find.text('A'), findsOneWidget);
      expect(find.textContaining('B'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('radio splits a slash artist the same way', (tester) async {
      await _pump(tester, playback: _radio(artist: 'A / B'));
      final links = (tester.widget(_trackInfo) as dynamic).artistLinks as List;
      expect(links.map((dynamic l) => l.name), <String>['A', 'B']);
    }, skip: !sqliteAvailable);

    testWidgets('radio without an artist shows a plain line, no links', (
      tester,
    ) async {
      await _pump(tester, playback: _radio(artist: null));
      final info = tester.widget(_trackInfo) as dynamic;
      expect(info.artistLinks, isNull);
      expect(info.onArtistTap, isNull);
      expect(find.text('Night Drive FM'), findsOneWidget);
    }, skip: !sqliteAvailable);
  });

  group('cover swipe', () {
    testWidgets('a left fling on the cover skips to the next song once', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        playback: _playback,
        song: _song(),
        item: _item(),
      );
      expect(_swipeCover, findsOneWidget);
      await tester.fling(_swipeCover, const Offset(-300, 0), 1500);
      await tester.pumpAndSettle();
      expect(rig.handler.skipNextCalls, 1);
    }, skip: !sqliteAvailable);

    testWidgets('radio has no horizontal drag on the cover', (tester) async {
      final rig = await _pump(tester, playback: _radio());
      expect(_swipeCover, findsNothing);
      expect(
        find.ancestor(
          of: _radioCover,
          matching: find.byWidgetPredicate(
            (w) => w is GestureDetector && w.onHorizontalDragEnd != null,
          ),
        ),
        findsNothing,
      );
      await tester.fling(_radioCover, const Offset(-300, 0), 1500);
      await tester.pumpAndSettle();
      expect(rig.handler.skipNextCalls, 0);
    }, skip: !sqliteAvailable);
  });
}
