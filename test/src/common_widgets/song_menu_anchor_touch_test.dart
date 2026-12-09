import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/rating_widget.dart';
import 'package:navis/src/common_widgets/song_context_menu.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/common_widgets/song_sheet_header.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/downloads/presentation/downloads_screen.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/playlists/presentation/playlist_detail_screen.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/features/search/presentation/search_song_menu.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../helpers/adaptive_test_harness.dart';
import '../../helpers/test_database.dart';
import '../../helpers/test_theme.dart';

// N6 P2: on wide touch (tablets) every song menu opens as an anchored popover
// holding the full sheet content; phones keep the bottom sheet; a desktop
// right-click keeps the Material popup menu.

const _tablet = Size(1024, 1366);
const _phone = Size(390, 844);
const _desktop = Size(1280, 800);

final _popover = find.byKey(const ValueKey<String>('desktopAnchoredPopover'));
final _more = find.byKey(const ValueKey<String>('probe-more'));
final _row = find.byKey(const ValueKey<String>('probe-row'));

const _tableSong = SongsTableData(
  id: 's1',
  title: 'Midnight Drive',
  artistName: 'The Night Owls',
  albumName: 'City Lights',
  isProvisional: false,
  isExternal: false,
);

/// Wraps [child] the way the app does: adaptive context and input policy for
/// a [size] window.
Widget _adaptive(Size size, bool desktop, Widget child) {
  final adaptive = resolveAdaptiveContext(
    desktopRuntime: desktop,
    viewportSize: size,
    safePadding: EdgeInsets.zero,
  );
  return AdaptiveContextScope(
    adaptiveContext: adaptive,
    child: AdaptiveInputPolicyScope(
      policy: resolveAdaptiveInputPolicy(adaptiveContext: adaptive),
      child: child,
    ),
  );
}

Future<void> _pumpApp(
  WidgetTester tester,
  NavisDatabase db, {
  required Size size,
  bool desktop = false,
  List<Override> overrides = const <Override>[],
  required Widget home,
}) async {
  setAdaptiveTestViewport(tester, size);
  debugDesktopRuntimeOverride = desktop;
  addTearDown(() => debugDesktopRuntimeOverride = null);
  await tester.pumpWidget(
    ProviderScope(
      overrides: withTestDatabase(db, overrides: overrides),
      child: MaterialApp(
        theme: testTheme(),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => _adaptive(size, desktop, child!),
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// A ⋯ button and a long-press / right-click row, both opening the menu under
/// test with their own context as the anchor.
Widget _probe(
  void Function(
    BuildContext context,
    WidgetRef ref,
    BuildContext anchorContext,
    Offset? at,
  )
  open, {
  Alignment align = Alignment.center,
}) {
  return Consumer(
    builder: (context, ref, _) => Scaffold(
      body: Align(
        alignment: align,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Builder(
              builder: (buttonContext) => IconButton(
                key: const ValueKey<String>('probe-more'),
                icon: const Icon(Icons.more_vert),
                onPressed: () => open(context, ref, buttonContext, null),
              ),
            ),
            Builder(
              builder: (rowContext) => GestureDetector(
                key: const ValueKey<String>('probe-row'),
                behavior: HitTestBehavior.opaque,
                onLongPress: () => open(context, ref, rowContext, null),
                onSecondaryTapDown: (d) =>
                    open(context, ref, rowContext, d.globalPosition),
                child: const SizedBox(width: 200, height: 56),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

void _menuGroup(
  String name, {
  required void Function(
    BuildContext context,
    WidgetRef ref,
    BuildContext anchorContext,
    Offset? at,
  )
  open,
  required bool hasRating,
}) {
  group(name, () {
    late NavisDatabase db;
    setUp(() {
      db = createTestDatabase();
      addTearDown(db.close);
    });

    Future<void> pump(
      WidgetTester tester,
      Size size, {
      bool desktop = false,
      Alignment align = Alignment.center,
    }) => _pumpApp(
      tester,
      db,
      size: size,
      desktop: desktop,
      home: _probe(open, align: align),
    );

    void expectFullContentPopover(WidgetTester tester) {
      expect(_popover, findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        find.descendant(of: _popover, matching: find.byType(SongSheetHeader)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: _popover, matching: find.byType(RatingWidget)),
        hasRating ? findsOneWidget : findsNothing,
      );
    }

    testWidgets('tablet: the ⋯ button opens the full menu as a popover', (
      tester,
    ) async {
      await pump(tester, _tablet);
      await tester.tap(_more);
      await tester.pumpAndSettle();
      expectFullContentPopover(tester);
    });

    testWidgets('tablet: long-press opens the popover next to the row', (
      tester,
    ) async {
      await pump(tester, _tablet);
      await tester.longPress(_row);
      await tester.pumpAndSettle();
      expectFullContentPopover(tester);
      // Anchored to the row, not to the whole page behind it.
      final card = tester.getRect(_popover);
      final row = tester.getRect(_row);
      expect(
        (card.center.dx - row.center.dx).abs() < _tablet.width / 2,
        isTrue,
      );
    });

    testWidgets('tablet: a menu at the bottom-right edge stays on screen', (
      tester,
    ) async {
      await pump(tester, _tablet, align: Alignment.bottomRight);
      await tester.tap(_more);
      await tester.pumpAndSettle();
      expectFullContentPopover(tester);
      final card = tester.getRect(_popover);
      expect(card.left, greaterThanOrEqualTo(0));
      expect(card.top, greaterThanOrEqualTo(0));
      expect(card.right, lessThanOrEqualTo(_tablet.width));
      expect(card.bottom, lessThanOrEqualTo(_tablet.height));
    });

    testWidgets('phone: the ⋯ button and long-press keep the bottom sheet', (
      tester,
    ) async {
      await pump(tester, _phone);
      for (final open in <Future<void> Function()>[
        () => tester.tap(_more),
        () => tester.longPress(_row),
      ]) {
        await open();
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsOneWidget);
        expect(_popover, findsNothing);
        expect(find.byType(SongSheetHeader), findsOneWidget);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsNothing);
      }
    });

    testWidgets('desktop: right-click keeps the Material popup menu', (
      tester,
    ) async {
      await pump(tester, _desktop, desktop: true);
      await tester.tap(_row, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect(find.byWidgetPredicate((w) => w is PopupMenuItem), findsWidgets);
      expect(_popover, findsNothing);
      expect(find.byType(BottomSheet), findsNothing);
    });
  });
}

// ---- playlist detail and downloads: through the real screens ---------------

const _playlist = PlaylistsTableData(
  isLocal: false,
  id: 'pl',
  name: 'Mix',
  owner: 'Navis',
);
const _plSongs = <SongsTableData>[
  SongsTableData(
    id: 's1',
    title: 'First song',
    artistId: 'ar1',
    artistName: 'Artist',
    albumId: 'al1',
    albumName: 'Album',
    isProvisional: false,
    isExternal: false,
  ),
];

class _Sync extends LibrarySyncController {
  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> requestTarget(
    LibrarySyncTarget target, {
    bool requireFresh = false,
  }) async => const LibrarySyncState.idle();
}

void main() {
  _menuGroup(
    'showSongContextMenu',
    hasRating: true,
    open: (context, ref, anchorContext, at) => showSongContextMenu(
      context,
      ref,
      _tableSong,
      anchor: at,
      anchorContext: anchorContext,
    ),
  );

  _menuGroup(
    'showSearchSongMenu',
    hasRating: false,
    open: (context, ref, anchorContext, at) => showSearchSongMenu(
      context,
      ref,
      const Song(id: 's1', title: 'Midnight Drive', artist: 'The Night Owls'),
      anchor: at,
      anchorContext: anchorContext,
    ),
  );

  group('playlist detail song menu', () {
    late NavisDatabase db;
    setUp(() {
      db = createTestDatabase();
      addTearDown(db.close);
    });

    Future<void> pump(WidgetTester tester, Size size) => _pumpApp(
      tester,
      db,
      size: size,
      overrides: [
        librarySyncControllerProvider.overrideWith(_Sync.new),
        playlistViewerProvider.overrideWithValue('navis'),
        playlistByIdProvider('pl')
            .overrideWith((ref) => Stream.value(_playlist)),
        playlistSongsProvider('pl')
            .overrideWith((ref) => Stream.value(_plSongs)),
        playlistDetailSyncProvider('pl').overrideWith((ref) async {}),
        appSettingsProvider.overrideWithValue(
          const AsyncData(AppSettingsModel.defaults()),
        ),
        songDownloadStateProvider.overrideWith(
          (ref, songId) => SongDownloadState.none,
        ),
      ],
      home: const Scaffold(body: PlaylistDetailScreen(playlistId: 'pl')),
    );

    final moreButton = find.byWidgetPredicate(
      (w) =>
          w is IconButton &&
          w.icon is Icon &&
          ((w.icon as Icon).icon == Icons.more_vert ||
              (w.icon as Icon).icon == Icons.more_horiz_rounded),
    );

    void expectPopover() {
      expect(_popover, findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        find.descendant(of: _popover, matching: find.byType(SongSheetHeader)),
        findsOneWidget,
      );
    }

    testWidgets('tablet: the ⋯ button opens the popover', (tester) async {
      await pump(tester, _tablet);
      await tester.tap(moreButton.first);
      await tester.pumpAndSettle();
      expectPopover();
    });

    testWidgets('tablet: long-press opens the popover', (tester) async {
      await pump(tester, _tablet);
      await tester.longPress(find.text('First song'));
      await tester.pumpAndSettle();
      expectPopover();
    });

    testWidgets('phone: long-press keeps the bottom sheet', (tester) async {
      await pump(tester, _phone);
      await tester.longPress(find.text('First song'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(_popover, findsNothing);
    });
  });

  group('downloads track menu', () {
    late NavisDatabase db;
    setUp(() {
      db = createTestDatabase();
      addTearDown(db.close);
    });

    final track = CachedTracksTableData(
      songId: 's1',
      filePath: '/tmp/s1.mp3',
      storageKind: 'filesystem',
      fileSize: 1000000,
      format: 'mp3',
      bitRate: 320,
      lastAccessedAt: DateTime(2026),
      cacheType: CacheType.permanent,
      downloadStatus: DownloadStatus.complete,
    );

    Future<void> pump(WidgetTester tester, Size size) async {
      await _pumpApp(
        tester,
        db,
        size: size,
        overrides: [
          downloadFolderProblemProvider.overrideWithValue(
            const AsyncData(null),
          ),
          downloadQueueProvider.overrideWithValue(
            const AsyncData(<DownloadQueueTableData>[]),
          ),
          permanentCachedTracksProvider.overrideWithValue(
            AsyncData(<CachedTracksTableData>[track]),
          ),
          downloadRelatedSongsProvider.overrideWith(
            (ref) => Stream.value({'s1': _tableSong}),
          ),
          songByIdProvider.overrideWith((ref, id) => Stream.value(_tableSong)),
        ],
        home: const DownloadsScreen(),
      );
      await tester.tap(find.text('Downloaded'));
      await tester.pumpAndSettle();
    }

    testWidgets('tablet: long-press opens the popover with the header', (
      tester,
    ) async {
      await pump(tester, _tablet);
      await tester.longPress(find.text('Midnight Drive'));
      await tester.pumpAndSettle();
      expect(_popover, findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        find.descendant(of: _popover, matching: find.byType(SongSheetHeader)),
        findsOneWidget,
      );
    });

    testWidgets('phone: long-press keeps the bottom sheet', (tester) async {
      await pump(tester, _phone);
      await tester.longPress(find.text('Midnight Drive'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(_popover, findsNothing);
    });
  });
}
