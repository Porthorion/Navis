import 'dart:async';

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/shimmer_placeholder.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/common_widgets/list_filter_field.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/library/presentation/library_list_rows.dart';
import 'package:navis/src/features/library/presentation/library_toolbar.dart';
import 'package:navis/src/features/settings/domain/navis_density.dart';
import 'package:navis/src/theme/navis_density_scope.dart';
import 'package:navis/src/features/library/presentation/downloaded_tab.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/queue_replace_spy.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

SongsTableData _song(String id, String title, {DateTime? serverDeletedAt}) =>
    SongsTableData(
      id: id,
      title: title,
      artistName: 'Artist $id',
      isProvisional: false,
      isExternal: false,
      serverDeletedAt: serverDeletedAt,
    );

CachedTracksTableData _track(String id, {String format = 'flac'}) =>
    CachedTracksTableData(
      songId: id,
      filePath: '/tmp/$id.$format',
      storageKind: 'filesystem',
      fileSize: 2000000,
      format: format,
      bitRate: 320,
      lastAccessedAt: DateTime(2026),
      cacheType: CacheType.permanent,
      downloadStatus: DownloadStatus.complete,
    );

DownloadQueueTableData _queued(
  int id,
  DownloadStatus status, {
  double progress = 0,
}) => DownloadQueueTableData(
  id: id,
  songId: 'q$id',
  status: status,
  progress: progress,
  addedAt: DateTime(2026, 1, id),
  priority: 0,
  retryCount: 0,
);

/// A queue whose replacement always fails, like a playback error.
class _FailingQueue extends QueueReplaceSpy {
  @override
  Future<void> replaceWithTableData(
    List<SongsTableData> songs, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    bool notifyMixSessionReset = true,
    List<String>? originalOrder,
  }) async => throw StateError('no playback');
}

class _AddSpy extends QueueReplaceSpy {
  final List<String> added = <String>[];

  @override
  Future<void> add(String songId) async {
    added.add(songId);
  }
}

void main() {
  late NavisDatabase database;
  setUp(() => database = createTestDatabase());
  tearDown(() async => database.close());

  Future<QueueReplaceSpy> pump(
    WidgetTester tester, {
    List<SongsTableData> songs = const [],
    List<CachedTracksTableData>? tracks,
    List<DownloadQueueTableData> queue = const [],
    double scale = 1,
    Size size = const Size(390, 844),
    bool desktop = false,
    Stream<Map<String, SongsTableData>>? songsStream,
    Stream<List<CachedTracksTableData>>? tracksStream,
    List<LibrarySection>? visibleSections,
    AppNoticeController? notices,
    QueueReplaceSpy Function()? queueFactory,
    NavisDensity density = NavisDensity.comfortable,
  }) async {
    setAdaptiveTestViewport(tester, size);
    final cached = tracks ?? songs.map((s) => _track(s.id)).toList();
    await tester.pumpWidget(
      ProviderScope(
        overrides: withTestDatabase(
          database,
          overrides: [
            albumQueueEnabledProvider.overrideWithValue(false),
            downloadFreeBytesProvider.overrideWith((ref) async => 41000000000),
            queueProvider.overrideWith(queueFactory ?? QueueReplaceSpy.new),
            downloadQueueProvider.overrideWithValue(AsyncData(queue)),
            permanentCachedTracksProvider.overrideWith(
              (ref) => tracksStream ?? Stream.value(cached),
            ),
            permanentCacheStatsProvider.overrideWithValue(
              AsyncData(
                CacheStats(
                  trackCount: cached.length,
                  totalBytes: cached.length * 2000000,
                ),
              ),
            ),
            downloadRelatedSongsProvider.overrideWith(
              (ref) =>
                  songsStream ?? Stream.value({for (final s in songs) s.id: s}),
            ),
            if (visibleSections != null)
              visibleLibrarySectionsProvider.overrideWithValue(visibleSections),
            songByIdProvider.overrideWith(
              (ref, id) =>
                  Stream.value(songs.where((s) => s.id == id).firstOrNull),
            ),
          ],
        ),
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(scale),
            ),
            child: AdaptiveContextScope(
              adaptiveContext: resolveAdaptiveContext(
                desktopRuntime: desktop,
                viewportSize: size,
                safePadding: EdgeInsets.zero,
              ),
              child: AppNoticeScope(
                notifier: notices ?? AppNoticeController(),
                child: NavisDensityScope(
                  density: density,
                  child: const Scaffold(body: DownloadedTabContent()),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // A still-loading page shimmers forever.
    if (songsStream == null) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump(const Duration(milliseconds: 50));
    }
    return ProviderScope.containerOf(
      tester.element(find.byType(DownloadedTabContent)),
    ).read(queueProvider.notifier) as QueueReplaceSpy;
  }

  group('summarizeDownloading', () {
    test('shows at most two rows and counts the rest as waiting', () {
      final s = summarizeDownloading([
        _queued(1, DownloadStatus.queued),
        _queued(2, DownloadStatus.downloading, progress: 0.5),
        _queued(3, DownloadStatus.queued),
        _queued(4, DownloadStatus.queued),
        _queued(5, DownloadStatus.failed),
        _queued(6, DownloadStatus.complete),
      ]);
      expect(s.rows.map((i) => i.id), <int>[2, 1]);
      expect(s.waiting, 2);
      expect(s.collapsed, isFalse);
    });

    test('collapses to one line past three running transfers', () {
      final three = summarizeDownloading([
        for (var i = 1; i <= 3; i++)
          _queued(i, DownloadStatus.downloading, progress: 0.4),
      ]);
      expect(three.collapsed, isFalse);
      final four = summarizeDownloading([
        for (var i = 1; i <= 4; i++)
          _queued(i, DownloadStatus.downloading, progress: 0.4),
      ]);
      expect(four.collapsed, isTrue);
      expect(four.active, 4);
      expect(four.percent, 40);
    });

    test('an idle queue has nothing to show', () {
      expect(summarizeDownloading(const []).isEmpty, isTrue);
      expect(
        summarizeDownloading([_queued(1, DownloadStatus.failed)]).isEmpty,
        isTrue,
      );
    });
  });

  testWidgets(
    'toolbar carries the count line, Play and Shuffle; no filter field',
    (tester) async {
      await pump(tester, songs: [_song('a', 'Nights'), _song('b', 'Redbone')]);
      expect(find.byType(LibraryToolbar), findsOneWidget);
      expect(find.text('2 songs · 3.8 MB'), findsOneWidget);
      expect(find.byTooltip('Play'), findsOneWidget);
      expect(find.byTooltip('Shuffle'), findsOneWidget);
      expect(find.byTooltip('Search'), findsOneWidget);
      expect(find.byType(ListFilterField), findsNothing);
      expect(
        find.byKey(const ValueKey('downloadedStoragePanel')),
        findsNothing,
      );
      // No Songs header while no download runs.
      expect(find.text('Songs'), findsNothing);
    },
  );

  testWidgets('rows are 64 px with a 40 px cover and a more button', (
    tester,
  ) async {
    await pump(tester, songs: [_song('a', 'Nights')]);
    expect(find.text('Nights'), findsOneWidget);
    expect(find.text('Artist a · FLAC · 1.9 MB'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('downloaded-a'))).height,
      64,
    );
    expect(find.byType(LibraryMoreButton), findsOneWidget);
    expect(find.byIcon(Icons.more_vert), findsNothing);
  });

  testWidgets('the search icon filters the rows', (tester) async {
    await pump(tester, songs: [_song('a', 'Nights'), _song('b', 'Redbone')]);
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'redb');
    await tester.pumpAndSettle();
    expect(find.text('Nights'), findsNothing);
    expect(find.text('Redbone'), findsOneWidget);
  });

  testWidgets('compact density keeps the rows and toolbar working', (
    tester,
  ) async {
    await pump(
      tester,
      songs: [_song('a', 'Nights')],
      density: NavisDensity.compact,
    );
    expect(find.text('Nights'), findsOneWidget);
    expect(find.byTooltip('Play'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('toolbar fits a narrow phone at text scale 1.3', (tester) async {
    await pump(
      tester,
      songs: [_song('a', 'Nights')],
      scale: 1.3,
      size: const Size(320, 640),
    );
    await tester.tap(find.byKey(const ValueKey('downloadedStorageToggle')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Shuffle'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Downloading section shows two rows and the waiting count', (
    tester,
  ) async {
    await pump(
      tester,
      songs: [_song('a', 'Nights')],
      queue: [
        _queued(1, DownloadStatus.downloading, progress: 0.6),
        _queued(2, DownloadStatus.downloading, progress: 0.2),
        _queued(3, DownloadStatus.queued),
        _queued(4, DownloadStatus.queued),
      ],
    );
    expect(find.text('Downloading'), findsOneWidget);
    // Both lists show, so the second gets a header.
    expect(find.text('Songs'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNWidgets(2));
    expect(find.text('+ 2 More Waiting'), findsOneWidget);
  });

  testWidgets('more than three running transfers collapse to one line', (
    tester,
  ) async {
    await pump(
      tester,
      songs: [_song('a', 'Nights')],
      queue: [
        for (var i = 1; i <= 4; i++)
          _queued(i, DownloadStatus.downloading, progress: 0.4),
      ],
    );
    expect(find.text('Downloading 4 · 40%'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('empty page shows the empty state with Browse Albums', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Download Your First Track'), findsOneWidget);
    expect(find.text('Browse Albums'), findsOneWidget);
    expect(find.byTooltip('Play'), findsNothing);
    expect(find.byType(LibraryToolbar), findsNothing);
  });

  testWidgets('nothing downloaded but a queue running keeps both, no toolbar', (
    tester,
  ) async {
    await pump(
      tester,
      queue: [_queued(1, DownloadStatus.downloading, progress: 0.3)],
    );
    expect(find.text('Downloading'), findsOneWidget);
    expect(find.text('Download Your First Track'), findsOneWidget);
    expect(find.byType(LibraryToolbar), findsNothing);
    expect(find.text('Songs'), findsNothing);
    expect(find.byTooltip('Search'), findsNothing);
  });

  testWidgets('no empty state while the songs are still loading', (
    tester,
  ) async {
    final never = StreamController<Map<String, SongsTableData>>();
    addTearDown(never.close);
    await pump(tester, tracks: [_track('a')], songsStream: never.stream);
    expect(find.text('Download Your First Track'), findsNothing);
    expect(find.byType(ShimmerListPage), findsOneWidget);
  });

  testWidgets('a download without a song row is still listed', (tester) async {
    final queue = await pump(
      tester,
      songs: [_song('a', 'Nights')],
      tracks: [_track('a'), _track('orphan')],
    );
    expect(find.text('Download Your First Track'), findsNothing);
    expect(find.text('Nights'), findsOneWidget);
    expect(find.text('orphan'), findsOneWidget);
    // Listed, but not playable: the queue would drop it.
    await tester.tap(find.text('orphan'));
    await tester.pumpAndSettle();
    expect(queue.lastReplaceIds, isNull);
    await tester.tap(find.byTooltip('Play'));
    await tester.pumpAndSettle();
    expect(queue.lastReplaceIds, <String>['a']);
  });

  testWidgets('Browse points at the first visible page, never a hidden one', (
    tester,
  ) async {
    await pump(
      tester,
      visibleSections: const [
        LibrarySection.artists,
        LibrarySection.downloaded,
      ],
    );
    expect(find.text('Browse Artists'), findsOneWidget);
    expect(find.text('Browse Albums'), findsNothing);
  });

  testWidgets('Browse is hidden when no other page is visible', (tester) async {
    await pump(tester, visibleSections: const [LibrarySection.downloaded]);
    expect(find.text('Download Your First Track'), findsOneWidget);
    expect(find.byKey(const ValueKey('downloadedBrowseAlbums')), findsNothing);
    expect(find.textContaining('Browse'), findsNothing);
  });

  testWidgets('Play shows the playback notice when the queue fails', (
    tester,
  ) async {
    final notices = AppNoticeController();
    addTearDown(notices.dispose);
    await pump(
      tester,
      songs: [_song('a', 'Nights')],
      notices: notices,
      queueFactory: _FailingQueue.new,
    );
    await tester.tap(find.byTooltip('Play'));
    await tester.pumpAndSettle();
    expect(notices.notice?.level, AppNoticeLevel.error);
    expect(
      notices.notice?.message,
      lookupAppLocalizations(const Locale('en')).playbackActionFailed,
    );
  });

  testWidgets('a download that is not on the server shows and plays', (
    tester,
  ) async {
    final queue = await pump(
      tester,
      songs: [
        _song('a', 'Nights'),
        _song('gone', 'Retained Song', serverDeletedAt: DateTime(2026, 2)),
      ],
    );
    expect(find.text('Retained Song'), findsOneWidget);
    await tester.tap(find.text('Retained Song'));
    await tester.pumpAndSettle();
    expect(queue.lastReplaceIds, <String>['gone']);
  });

  testWidgets('Play queues the listed downloads', (tester) async {
    final queue = await pump(
      tester,
      songs: [_song('a', 'Nights'), _song('b', 'Redbone')],
    );
    await tester.tap(find.byTooltip('Play'));
    await tester.pumpAndSettle();
    expect(queue.lastReplaceIds, <String>['a', 'b']);
  });

  testWidgets('header does not overflow at text scale 2', (tester) async {
    await pump(tester, songs: [_song('a', 'Nights')], scale: 2);
    await tester.tap(find.byKey(const ValueKey('downloadedStorageToggle')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the desktop table names all of a song\'s artists', (
    tester,
  ) async {
    await pump(
      tester,
      songs: [
        _song('a', 'Nights').copyWith(
          artists: const Value(<ArtistRef>[
            ArtistRef(id: '1', name: 'Alpha'),
            ArtistRef(id: '2', name: 'Beta'),
          ]),
        ),
      ],
      size: const Size(1280, 800),
      desktop: true,
    );
    expect(find.text('Alpha \u2022 Beta'), findsOneWidget);
  });

  testWidgets('wide desktop view is a table with Format, Size and Time', (
    tester,
  ) async {
    await pump(
      tester,
      songs: [_song('a', 'Nights'), _song('b', 'Redbone')],
      size: const Size(1280, 800),
      desktop: true,
    );
    expect(find.byKey(const ValueKey('libraryDesktopPage')), findsOneWidget);
    expect(find.byType(LibraryTableHeader), findsOneWidget);
    for (final label in <String>[
      'Title',
      'Artist',
      'Album',
      'Format',
      'Size',
      'Time',
    ]) {
      expect(
        find.descendant(
          of: find.byType(LibraryTableHeader),
          matching: find.text(label),
        ),
        findsOneWidget,
        reason: label,
      );
    }
    expect(find.text('Nights'), findsOneWidget);
    expect(find.text('Redbone'), findsOneWidget);
    expect(find.text('2 songs · 3.8 MB'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('downloadedStorageToggle')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  // #1821: the row whose menu is open can move or leave the list.
  for (final desktop in <bool>[false, true]) {
    for (final (change, after) in <(String, List<String>)>[
      ('moved down', <String>['c', 'a', 'b']),
      ('was removed', <String>['a']),
      ('was removed and the list is empty', <String>[]),
    ]) {
      testWidgets('menu acts after its row $change, desktop=$desktop', (
        tester,
      ) async {
        final tracks = StreamController<List<CachedTracksTableData>>();
        addTearDown(() => unawaited(tracks.close()));
        tracks.add([_track('a'), _track('b')]);
        final spy = await pump(
          tester,
          songs: [_song('a', 'Alpha'), _song('b', 'Bravo')],
          desktop: desktop,
          size: desktop ? const Size(1400, 900) : const Size(390, 844),
          tracksStream: tracks.stream,
          queueFactory: _AddSpy.new,
        ) as _AddSpy;
        if (desktop) {
          await tester.tap(find.text('Bravo'), buttons: kSecondaryMouseButton);
        } else {
          await tester.longPress(find.text('Bravo'));
        }
        await tester.pumpAndSettle();
        tracks.add([for (final id in after) _track(id)]);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add to Queue'));
        await tester.pumpAndSettle();
        expect(spy.added, ['b']);
        // Let the "added to queue" notice expire.
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();
      });
    }
  }
}
