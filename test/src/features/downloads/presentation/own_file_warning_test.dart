import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/downloads/data/download_service.dart';
import 'package:navis/src/features/downloads/data/permanent_download_path_resolver.dart';
import 'package:navis/src/features/downloads/domain/download_preferences.dart';
import 'package:navis/src/features/downloads/presentation/download_settings_screen.dart';
import 'package:navis/src/features/downloads/presentation/downloads_screen.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

const _ownOne =
    'This file is in a folder you can add music to. If you put it there '
    'yourself, your own file is deleted too.';
const _ownOneOfSeveral =
    '1 of these files is in a folder you can add music to. If you put it '
    'there yourself, your own file is deleted too.';
const _ownTwo =
    '2 of these files are in a folder you can add music to. If you put them '
    'there yourself, your own files are deleted too.';
const _removeOne = 'The downloaded file will be permanently deleted.';
const _removeAll = 'Remove all downloaded tracks? This cannot be undone.';
const _replaceBody =
    'It is in a folder you can add music to. If you put it there yourself, '
    'your own file is deleted once the new download is finished.';

class _Service extends Fake implements DownloadService {
  new(this._database);

  final NavisDatabase _database;
  Map<String, String> own = <String, String>{};
  int kept = 0;
  Object? failure;
  bool? changeResult = true;
  Completer<void>? look;
  final List<List<String>> looks = <List<String>>[];
  final List<(List<String>, Map<String, String>)> removed = [];
  final List<Map<String, String>> changed = [];

  @override
  Future<Map<String, String>> ownDownloads(Iterable<String> songIds) async {
    looks.add(songIds.toList());
    await look?.future;
    return own;
  }

  @override
  Future<int> removeDownloadedTracks(
    Iterable<String> songIds, {
    Map<String, String> confirmed = const <String, String>{},
  }) async {
    removed.add((songIds.toList(), confirmed));
    if (failure case final error?) throw error;
    if (kept == 0) {
      await _database.cacheDao.deleteCachedTracksBySongIds(songIds);
    }
    return kept;
  }

  @override
  Future<bool?> changeDownloadQuality(
    String songId, {
    required DownloadQualityChoice from,
    required DownloadQualityChoice to,
    Map<String, String> confirmed = const <String, String>{},
  }) async {
    changed.add(confirmed);
    return changeResult;
  }
}

CachedTracksTableData _track(String id) => CachedTracksTableData(
  songId: id,
  filePath: '/music/$id.mp3',
  storageKind: 'filesystem',
  fileSize: 1000000,
  format: 'mp3',
  bitRate: 320,
  lastAccessedAt: DateTime(2026),
  cacheType: CacheType.permanent,
  downloadStatus: DownloadStatus.complete,
);

void main() {
  late NavisDatabase database;
  late _Service service;
  late AppNoticeController notices;

  setUp(() {
    database = createTestDatabase();
    service = _Service(database);
    notices = AppNoticeController();
  });
  // Not awaited: after a failed test the screen is still mounted and drift's
  // close would never finish.
  tearDown(() => unawaited(database.close()));

  Future<void> add(String id) => database.cacheDao.upsertCachedTrack(
    CachedTracksTableCompanion.insert(
      songId: id,
      filePath: '/music/$id.mp3',
      fileSize: 1000000,
      format: 'mp3',
      cacheType: CacheType.permanent,
      downloadStatus: DownloadStatus.complete,
      lastAccessedAt: DateTime(2026),
    ),
  );

  Future<void> pump(
    WidgetTester tester,
    Widget home, {
    Size size = const Size(400, 900),
    double textScale = 1,
    List<Object> overrides = const <Object>[],
  }) async {
    setAdaptiveTestViewport(tester, size);
    await tester.pumpWidget(
      ProviderScope(
        overrides: withTestDatabase(
          database,
          overrides: [
            downloadServiceProvider.overrideWithValue(service),
            ...overrides.cast(),
          ],
        ),
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: AppNoticeScope(notifier: notices, child: child!),
          ),
          home: home,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    notices.dismiss();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
  }

  /// The one-song question, as every menu and status icon asks it.
  Future<void> pumpOne(
    WidgetTester tester, {
    Size size = const Size(400, 900),
    double textScale = 1,
  }) async {
    await pump(
      tester,
      Scaffold(
        body: Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () => confirmAndDeleteDownload(context, ref, 'a'),
            child: const Text('Delete'),
          ),
        ),
      ),
      size: size,
      textScale: textScale,
    );
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
  }

  Future<void> confirm(
    WidgetTester tester, [
    String label = 'Remove Download',
  ]) async {
    await tester.tap(find.widgetWithText(FilledButton, label));
    await tester.pumpAndSettle();
  }

  /// The dialog scrolls rather than cutting the text off.
  void expectWholeText(WidgetTester tester, String text) {
    final box = tester.renderObject<RenderBox>(find.text(text));
    expect(
      box.size.height,
      greaterThanOrEqualTo(box.getMaxIntrinsicHeight(box.size.width)),
    );
    expect(tester.takeException(), isNull);
  }

  group('removing one download', () {
    testWidgets('not your own asks as before', (tester) async {
      await pumpOne(tester);
      expect(find.text(_removeOne), findsOneWidget);
      await confirm(tester);
      expect(service.removed.single.$1, ['a']);
      expect(service.removed.single.$2, isEmpty);
      expect(notices.notice, isNull);
      await close(tester);
    });

    testWidgets('your own warns and confirms that file', (tester) async {
      service.own = {'a': '/music/a.mp3'};
      await pumpOne(tester);
      expect(find.text('$_removeOne\n\n$_ownOne'), findsOneWidget);
      await confirm(tester);
      expect(service.removed.single.$2, {'a': '/music/a.mp3'});
      await close(tester);
    });

    testWidgets('a second tap during a slow look asks once', (tester) async {
      service.look = Completer<void>();
      await pumpOne(tester);
      await tester.tap(find.text('Delete'));
      service.look!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(service.looks, hasLength(1));
      await confirm(tester);
      expect(service.removed, hasLength(1));
      await close(tester);
    });

    testWidgets('Cancel deletes nothing', (tester) async {
      service.own = {'a': '/music/a.mp3'};
      await pumpOne(tester);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(service.removed, isEmpty);
      expect(notices.notice, isNull);
      await close(tester);
    });

    for (final (name, kept, failure, message) in [
      (
        'one that stayed',
        1,
        null,
        '1 download is still on this device. Try again.',
      ),
      (
        'a folder that is away',
        0,
        const DownloadFolderUnavailableException(DownloadFolderProblem.missing),
        'The download folder is unavailable. Reconnect it or choose another '
            'folder.',
      ),
      (
        'a failed delete',
        0,
        const FileSystemException('denied'),
        '1 download is still on this device. Try again.',
      ),
    ]) {
      testWidgets('says so for $name', (tester) async {
        service
          ..kept = kept
          ..failure = failure;
        await pumpOne(tester);
        await confirm(tester);
        expect(notices.notice?.message, message);
        expect(notices.notice?.level, AppNoticeLevel.error);
        expect(tester.takeException(), isNull);
        await close(tester);
      });
    }

    testWidgets('the warning fits a small phone at large text', (tester) async {
      service.own = {'a': '/music/a.mp3'};
      await pumpOne(tester, size: const Size(360, 640), textScale: 2);
      expectWholeText(tester, '$_removeOne\n\n$_ownOne');
      await confirm(tester);
      expect(service.removed, hasLength(1));
      await close(tester);
    });
  });

  group('the Downloads screen', () {
    Future<void> pumpScreen(
      WidgetTester tester, {
      required String tab,
      List<String> ids = const ['a', 'b'],
      Size size = const Size(400, 900),
      double textScale = 1,
    }) async {
      for (final id in ids) {
        await add(id);
      }
      await pump(
        tester,
        tab == 'Settings'
            ? const DownloadSettingsScreen()
            : const DownloadsScreen(),
        size: size,
        textScale: textScale,
        overrides: [
          downloadFolderProblemProvider.overrideWithValue(
            const AsyncData(null),
          ),
          downloadQueueProvider.overrideWithValue(
            const AsyncData(<DownloadQueueTableData>[]),
          ),
          permanentCachedTracksProvider.overrideWithValue(
            AsyncData([for (final id in ids) _track(id)]),
          ),
          downloadRelatedSongsProvider.overrideWith(
            (ref) => Stream.value(<String, SongsTableData>{}),
          ),
          songByIdProvider.overrideWith((ref, id) => Stream.value(null)),
        ],
      );
      // The settings are a page of their own, not a tab.
      if (tab != 'Settings') await tester.tap(find.text(tab));
      await tester.pumpAndSettle();
    }

    final removeAll = find.byKey(
      const ValueKey<String>('downloadsRemoveAllButton'),
    );

    Future<void> tapRemoveAll(WidgetTester tester) async {
      final tile = removeAll;
      await tester.scrollUntilVisible(
        tile,
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(tile);
      await tester.pumpAndSettle();
    }

    testWidgets('Remove All warns about your own files', (tester) async {
      service.own = {'a': '/music/a.mp3', 'b': '/music/b.mp3'};
      await pumpScreen(tester, tab: 'Settings');
      await tapRemoveAll(tester);
      expect(find.text('$_removeAll\n\n$_ownTwo'), findsOneWidget);
      await confirm(tester, 'Remove All Downloads');
      expect(service.removed.single.$2, service.own);
      expect(notices.notice, isNull);
      await close(tester);
    });

    testWidgets('Remove All counts one own file of several', (tester) async {
      service.own = {'a': '/music/a.mp3'};
      await pumpScreen(tester, tab: 'Settings');
      await tapRemoveAll(tester);
      expect(find.text('$_removeAll\n\n$_ownOneOfSeveral'), findsOneWidget);
      // Nothing is removed yet, so the list stays as it is behind the question.
      expect(find.text('Removing downloads…'), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(service.removed, isEmpty);
      expect(removeAll, findsOneWidget);
      await close(tester);
    });

    testWidgets('Remove All says when some stayed, not that all went', (
      tester,
    ) async {
      service.kept = 2;
      await pumpScreen(tester, tab: 'Settings');
      await tapRemoveAll(tester);
      await confirm(tester, 'Remove All Downloads');
      expect(
        notices.notice?.message,
        '2 downloads are still on this device. Try again.',
      );
      await close(tester);
    });

    testWidgets('Remove All says when a delete failed', (tester) async {
      service.failure = const FileSystemException('denied');
      await pumpScreen(tester, tab: 'Settings');
      await tapRemoveAll(tester);
      await confirm(tester, 'Remove All Downloads');
      expect(
        notices.notice?.message,
        'Some downloads are still on this device. Try again.',
      );
      await close(tester);
    });

    testWidgets('Remove All asks once and only removes what it asked about', (
      tester,
    ) async {
      service.look = Completer<void>();
      await pumpScreen(tester, tab: 'Settings');
      await tapRemoveAll(tester);
      // A second tap while it looks at the files.
      await tester.tap(removeAll);
      await tester.pumpAndSettle();
      expect(service.looks, hasLength(1));
      await add('later');
      service.look!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(AlertDialog), findsOneWidget);
      await add('during');
      await tester.tap(
        find.widgetWithText(FilledButton, 'Remove All Downloads'),
      );
      await tester.pumpAndSettle();
      expect(service.removed.single.$1, unorderedEquals(['a', 'b']));
      // Not "all gone": two were not asked about.
      expect(
        notices.notice?.message,
        '2 downloads are still on this device. Try again.',
      );
      await close(tester);
    });

    testWidgets('deleting a row warns about your own file', (tester) async {
      service.own = {'a': '/music/a.mp3'};
      await pumpScreen(tester, tab: 'Downloaded', ids: ['a']);
      await tester.longPress(find.text('a'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove Download'));
      await tester.pumpAndSettle();
      expect(find.text('$_removeOne\n\n$_ownOne'), findsOneWidget);
      await confirm(tester);
      expect(service.removed.single.$2, service.own);
      await close(tester);
    });

    Future<void> pick(
      WidgetTester tester,
      String quality, {
      Size size = const Size(400, 900),
      double textScale = 1,
    }) async {
      await pumpScreen(
        tester,
        tab: 'Downloaded',
        ids: ['a'],
        size: size,
        textScale: textScale,
      );
      await tester.longPress(find.text('a'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Change Download Quality'));
      await tester.tap(find.text('Change Download Quality'));
      await tester.pumpAndSettle();
      final option = find.textContaining(quality).last;
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pumpAndSettle();
    }

    testWidgets('a quality change asks before replacing your own file', (
      tester,
    ) async {
      service.own = {'a': '/music/a.mp3'};
      await pick(tester, '128 kbps');
      expect(find.text('Replace This File?'), findsOneWidget);
      expect(find.text(_replaceBody), findsOneWidget);
      expect(service.changed, isEmpty);
      await confirm(tester, 'Replace');
      expect(service.changed.single, service.own);
      expect(notices.notice?.message, 'Queued for re-download');
      await close(tester);
    });

    testWidgets('a quality change cancelled at that question does nothing', (
      tester,
    ) async {
      service.own = {'a': '/music/a.mp3'};
      await pick(tester, '128 kbps');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(service.changed, isEmpty);
      expect(notices.notice, isNull);
      await close(tester);
    });

    testWidgets('a quality change of a file that is not yours does not ask', (
      tester,
    ) async {
      await pick(tester, '128 kbps');
      expect(find.byType(AlertDialog), findsNothing);
      expect(service.changed.single, isEmpty);
      await close(tester);
    });

    testWidgets('picking the same quality does not look or ask', (
      tester,
    ) async {
      service.own = {'a': '/music/a.mp3'};
      await pick(tester, '320 kbps');
      expect(find.byType(AlertDialog), findsNothing);
      expect(service.looks, isEmpty);
      // Still handed on: it drops a change that is waiting.
      expect(service.changed, hasLength(1));
      await close(tester);
    });

    testWidgets('says when the download changed while asking', (tester) async {
      service.changeResult = null;
      await pick(tester, '128 kbps');
      expect(
        notices.notice?.message,
        'This download changed in the meantime. Try again.',
      );
      expect(notices.notice?.level, AppNoticeLevel.error);
      await close(tester);
    });

    testWidgets('the replace question fits a small phone at large text', (
      tester,
    ) async {
      service.own = {'a': '/music/a.mp3'};
      await pick(tester, '128 kbps', size: const Size(360, 640), textScale: 2);
      expectWholeText(tester, _replaceBody);
      await confirm(tester, 'Replace');
      await close(tester);
    });
  });
}
