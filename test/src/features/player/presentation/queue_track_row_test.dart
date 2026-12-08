import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/marquee_text.dart';
import 'package:navis/src/common_widgets/song_playback_indicator.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/queue_track_row.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/now_playing_harness.dart';
import '../../../../helpers/test_database.dart';

SongsTableData _song(
  String id,
  String title, {
  String artist = 'The Night Owls',
  bool external = false,
}) => SongsTableData(
  id: id,
  title: title,
  artistName: artist,
  albumName: 'City Lights',
  suffix: 'flac',
  bitRate: 900,
  duration: 210,
  isProvisional: false,
  isExternal: external,
);

const _ids = <String>[
  's-playing',
  's-normal',
  's-external',
  's-disabled',
  's-missing',
  's-error',
];

final _songs = <String, SongsTableData>{
  's-playing': _song('s-playing', 'Midnight Drive'),
  's-normal': _song(
    's-normal',
    'A Considerably Longer Title That Needs A Second Line To Fit',
    artist: 'Moon Crew',
  ),
  's-external': _song('s-external', 'Harbour Lights', external: true),
  's-disabled': _song('s-disabled', 'Greyed Out'),
};

const _playback = PlaybackSnapshot(
  queueSongIds: _ids,
  currentSongId: 's-playing',
  currentIndex: 0,
  playing: true,
  processingState: AudioProcessingState.ready,
  position: Duration.zero,
  duration: Duration(minutes: 3, seconds: 30),
  bufferedPosition: Duration.zero,
  shuffleMode: AudioServiceShuffleMode.none,
  repeatMode: AudioServiceRepeatMode.none,
);

/// Records the row taps so a disabled row can be told from a live one.
final _taps = <String>[];

Future<void> _pumpRows(
  WidgetTester tester, {
  required Size size,
  bool compact = true,
  bool desktop = false,
  TextDirection? direction,
  TextScaler? textScaler,
}) async {
  setAdaptiveTestViewport(tester, size);
  _taps.clear();
  final container = createNowPlayingContainer(
    overrides: [
      songByIdProvider.overrideWith(
        (ref, id) => id == 's-error'
            ? Stream<SongsTableData?>.error(StateError('boom'))
            : Stream<SongsTableData?>.value(_songs[id]),
      ),
    ],
  );
  emitNowPlayingPlayback(container, _playback);
  final playingIndex = queuePlayingIndex(_playback, _ids);
  Widget list = ReorderableListView.builder(
    buildDefaultDragHandles: false,
    itemCount: _ids.length,
    onReorderItem: (_, _) {},
    itemBuilder: (context, index) => QueueTrackRow(
      key: queueRowKey(_ids, index),
      songId: _ids[index],
      index: index,
      indicatorState: queueRowIndicatorState(
        _playback,
        _ids,
        index,
        playingIndex,
      ),
      actionsDisabled: _ids[index] == 's-disabled',
      onRemove: () async => true,
      onTap: () => _taps.add(_ids[index]),
      compact: compact,
    ),
  );
  if (desktop) {
    list = AdaptiveContextScope(
      adaptiveContext: resolveAdaptiveContext(
        desktopRuntime: true,
        viewportSize: size,
        safePadding: EdgeInsets.zero,
      ),
      child: list,
    );
  }
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: textScaler),
          child: direction == null
              ? child!
              : Directionality(textDirection: direction, child: child!),
        ),
        home: Scaffold(body: list),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _pumpTile(
  WidgetTester tester, {
  bool desktop = false,
  SongPlaybackIndicatorState state = SongPlaybackIndicatorState.inactive,
  bool disabled = false,
  VoidCallback? onTap,
  Widget? trailing,
}) async {
  const size = Size(390, 844);
  setAdaptiveTestViewport(tester, size);
  Widget tile = Scaffold(
    body: QueueTrackTile(
      song: _song('t', 'Midnight Drive'),
      indicatorState: state,
      actionsDisabled: disabled,
      onTap: onTap,
      trailing: trailing,
    ),
  );
  if (desktop) {
    tile = AdaptiveContextScope(
      adaptiveContext: resolveAdaptiveContext(
        desktopRuntime: true,
        viewportSize: size,
        safePadding: EdgeInsets.zero,
      ),
      child: tile,
    );
  }
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: createNowPlayingContainer(),
      child: MaterialApp(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: tile,
      ),
    ),
  );
  await tester.pump();
}

Future<void> _golden(WidgetTester tester, String name) =>
    expectLater(find.byType(Scaffold), matchesGoldenFile('goldens/$name.png'));

void main() {
  group('Up Next row goldens', () {
    testWidgets('phone 390x844', (tester) async {
      await _pumpRows(tester, size: const Size(390, 844));
      await _golden(tester, 'queue_track_rows_phone_390x844');
    }, skip: !sqliteAvailable);

    testWidgets('desktop 1280x800 compact', (tester) async {
      await _pumpRows(tester, size: const Size(1280, 800), desktop: true);
      await _golden(tester, 'queue_track_rows_desktop_1280x800_compact_true');
    }, skip: !sqliteAvailable);

    testWidgets('desktop 1280x800 plain', (tester) async {
      await _pumpRows(
        tester,
        size: const Size(1280, 800),
        desktop: true,
        compact: false,
      );
      await _golden(tester, 'queue_track_rows_desktop_1280x800_compact_false');
    }, skip: !sqliteAvailable);

    testWidgets('phone 390x844 rtl', (tester) async {
      await _pumpRows(
        tester,
        size: const Size(390, 844),
        direction: TextDirection.rtl,
      );
      await _golden(tester, 'queue_track_rows_phone_390x844_rtl');
    }, skip: !sqliteAvailable);

    testWidgets('phone 390x844 text 200%', (tester) async {
      await _pumpRows(
        tester,
        size: const Size(390, 844),
        textScaler: const TextScaler.linear(2),
      );
      await _golden(tester, 'queue_track_rows_phone_390x844_text_200');
    }, skip: !sqliteAvailable);
  });

  group('Up Next row behaviour', () {
    testWidgets('only the playing row is selected', (tester) async {
      await _pumpRows(tester, size: const Size(390, 844));
      final tiles = tester.widgetList<ListTile>(find.byType(ListTile)).toList();
      expect(tiles.where((t) => t.selected), hasLength(1));
      expect(tiles.first.selected, isTrue);
    }, skip: !sqliteAvailable);

    testWidgets('a live row taps through, a disabled row does not', (
      tester,
    ) async {
      await _pumpRows(tester, size: const Size(390, 844));
      await tester.tap(find.text('Harbour Lights'));
      await tester.tap(find.text('Greyed Out'), warnIfMissed: false);
      expect(_taps, <String>['s-external']);
      final disabled = tester.widget<ListTile>(
        find.ancestor(
          of: find.text('Greyed Out'),
          matching: find.byType(ListTile),
        ),
      );
      expect(disabled.enabled, isFalse);
      expect(disabled.onTap, isNull);
    }, skip: !sqliteAvailable);

    testWidgets('a missing song and a load error render their rows', (
      tester,
    ) async {
      await _pumpRows(tester, size: const Size(390, 844));
      expect(find.text('Unknown track'), findsOneWidget);
      expect(find.byTooltip('Remove'), findsOneWidget);
    }, skip: !sqliteAvailable);
  });

  group('QueueTrackTile', () {
    testWidgets('touch: two-line w600 title slot, artist inside it', (
      tester,
    ) async {
      await _pumpTile(tester);
      final title = tester.widget<MarqueeText>(find.byType(MarqueeText));
      expect(title.maxLines, 2);
      expect(title.style.fontWeight, FontWeight.w600);
      expect(tester.widget<ListTile>(find.byType(ListTile)).subtitle, isNull);
      expect(find.text('The Night Owls'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('desktop: plain title, artist is the subtitle', (tester) async {
      await _pumpTile(tester, desktop: true);
      expect(find.byType(MarqueeText), findsNothing);
      final tile = tester.widget<ListTile>(find.byType(ListTile));
      expect(tile.subtitle, isNotNull);
      expect(find.text('Midnight Drive'), findsOneWidget);
      expect(find.text('The Night Owls'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('selected paints the title primary', (tester) async {
      await _pumpTile(tester, state: SongPlaybackIndicatorState.current);
      final scheme = Theme.of(tester.element(find.byType(ListTile)))
          .colorScheme;
      expect(
        tester.widget<MarqueeText>(find.byType(MarqueeText)).style.color,
        scheme.primary,
      );
      expect(tester.widget<ListTile>(find.byType(ListTile)).selected, isTrue);
    }, skip: !sqliteAvailable);

    testWidgets('disabled dims the title and drops onTap', (tester) async {
      var taps = 0;
      await _pumpTile(tester, disabled: true, onTap: () => taps++);
      final scheme = Theme.of(tester.element(find.byType(ListTile)))
          .colorScheme;
      final tile = tester.widget<ListTile>(find.byType(ListTile));
      expect(tile.enabled, isFalse);
      expect(tile.onTap, isNull);
      expect(
        tester.widget<MarqueeText>(find.byType(MarqueeText)).style.color,
        scheme.onSurface.withValues(alpha: 0.38),
      );
      await tester.tap(find.text('Midnight Drive'), warnIfMissed: false);
      expect(taps, 0);
    }, skip: !sqliteAvailable);

    testWidgets('onTap fires and trailing is passed through', (tester) async {
      var taps = 0;
      await _pumpTile(
        tester,
        onTap: () => taps++,
        trailing: const Icon(Icons.star, key: ValueKey('trail')),
      );
      expect(find.byKey(const ValueKey('trail')), findsOneWidget);
      await tester.tap(find.text('Midnight Drive'));
      expect(taps, 1);
    }, skip: !sqliteAvailable);

    testWidgets('the 48 px cover sits in an ArtworkPlaybackMarker', (
      tester,
    ) async {
      await _pumpTile(tester);
      final leading = tester.widget<ListTile>(find.byType(ListTile)).leading;
      expect(leading, isA<ArtworkPlaybackMarker>());
      expect(
        tester.getSize(find.byType(ArtworkPlaybackMarker)),
        const Size(48, 48),
      );
    }, skip: !sqliteAvailable);
  });
}
