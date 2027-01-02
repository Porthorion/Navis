import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show QueryExecutor, QueryInterceptor, Value;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/library/data/song_identity_cache_epoch.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/library/presentation/unavailable_review_screen.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/fake_playback_handler.dart';
import '../../../../helpers/test_theme.dart';

import '../../../../helpers/test_database.dart';

void main() {
  testWidgets('review screen lists pending entries and applies dispositions', (
    tester,
  ) async {
    final database = createTestDatabase();
    addTearDown(database.close);
    final serverId = await database
        .into(database.serverConfigTable)
        .insert(
          ServerConfigTableCompanion.insert(
            url: 'https://example.com',
            username: 'alice',
            apiVersion: '1.16.1',
          ),
        );
    await database.librarySyncDao.recordRecoveryReview(
      serverId: serverId,
      entityType: 'song',
      oldId: 'song-gone',
      savedTitle: 'Missing Favorite',
      savedSubtitle: 'An Artist',
      reason: 'missingFromCatalog',
      evidenceGeneration: 3,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          navisDatabaseProvider.overrideWithValue(database),
          serverConfigStateProvider.overrideWithValue(
            AsyncData(
              ServerConfigModel(
                id: serverId,
                url: 'https://example.com',
                username: 'alice',
                password: 'secret',
                apiVersion: '1.16.1',
              ),
            ),
          ),
        ],
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const UnavailableReviewScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Missing Favorite'), findsOneWidget);
    expect(find.text('An Artist'), findsOneWidget);
    expect(find.text('Find Match'), findsOneWidget);
    expect(find.text('Keep for Later'), findsOneWidget);
    // No liked song row behind this entry, so there is nothing to un-like.
    expect(find.byTooltip('Remove from Liked'), findsNothing);

    await tester.tap(find.text('Keep for Later'));
    await tester.pumpAndSettle();

    final rows = await pendingRecoveryReviews(database, serverId);
    expect(rows, isEmpty);

    // Tear the provider tree down before the test binding checks timers.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  }, skip: !sqliteAvailable);

  testWidgets('relink preview shows references and apply remaps the identity', (
    tester,
  ) async {
    final database = createTestDatabase();
    addTearDown(database.close);
    final serverId = await database
        .into(database.serverConfigTable)
        .insert(
          ServerConfigTableCompanion.insert(
            url: 'https://example.com',
            username: 'alice',
            apiVersion: '1.16.1',
          ),
        );
    await database.librarySyncDao.recordRecoveryReview(
      serverId: serverId,
      entityType: 'song',
      oldId: 'song-gone',
      savedTitle: 'Missing Favorite',
      savedSubtitle: 'An Artist',
      reason: 'missingFromCatalog',
      evidenceGeneration: 3,
    );
    await database.libraryDao.upsertSongs([
      SongsTableCompanion.insert(id: 'song-new', title: 'Missing Favorite'),
    ]);
    // A live reference the preview must surface.
    await database
        .into(database.playlistsTable)
        .insert(PlaylistsTableCompanion.insert(id: 'pl-1', name: 'Favorites'));
    await database.libraryDao.upsertProvisionalSongs([
      SongsTableCompanion.insert(id: 'song-gone', title: 'Missing Favorite'),
    ]);
    await database.customStatement(
      'INSERT INTO playlist_songs (playlist_id, song_id, sort_order) '
      "VALUES ('pl-1', 'song-gone', 0);",
    );

    await _pumpScreen(tester, database, serverId);

    await tester.tap(find.text('Find Match'));
    await tester.pumpAndSettle();
    // The candidate sheet lists the matching canonical song.
    await tester.tap(find.text('Missing Favorite').last);
    await tester.pumpAndSettle();

    // The preview shows old and new metadata plus the playlist reference.
    expect(find.text('Relink Item'), findsOneWidget);
    expect(find.text('Selected Replacement'), findsOneWidget);
    expect(find.textContaining('Playlist entries: 1'), findsOneWidget);

    await tester.tap(find.text('Relink'));
    await tester.pumpAndSettle();

    // The remap recorded the alias and resolved the entry.
    final aliases = await database
        .customSelect(
          'SELECT old_id, new_id FROM entity_identity_aliases '
          "WHERE entity_type = 'song';",
        )
        .get();
    expect(aliases, hasLength(1));
    expect(aliases.single.read<String>('old_id'), 'song-gone');
    expect(aliases.single.read<String>('new_id'), 'song-new');
    final pending = await pendingRecoveryReviews(database, serverId);
    expect(pending, isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  }, skip: !sqliteAvailable);

  for (final type in ['album', 'artist']) {
    testWidgets('a provisional $type is not offered as a replacement', (
      tester,
    ) async {
      final (database, serverId) = await _seedServer();
      await _parent(database, type, 'next', provisional: true);
      await _named(database, serverId, type, ['next']);
      final notices = AppNoticeController();
      await _pumpScreen(tester, database, serverId, notices: notices);

      await tester.tap(find.text('Possible Replacements'));
      await tester.pumpAndSettle();

      expect(find.text('Next'), findsNothing);
      expect(notices.notice?.message, isNotNull);
      // Lets the notice dismiss itself.
      await tester.pump(const Duration(seconds: 5));
      await _tearDown(tester);
    }, skip: !sqliteAvailable);

    testWidgets('an $type gone provisional in the preview is not applied', (
      tester,
    ) async {
      final (database, serverId) = await _seedServer();
      await _parent(database, type, 'next');
      await _named(database, serverId, type, ['next']);
      final notices = AppNoticeController();
      await _pumpScreen(tester, database, serverId, notices: notices);

      await tester.tap(find.text('Possible Replacements'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next').last);
      await tester.pumpAndSettle();
      await database.customStatement('UPDATE ${type}s SET is_provisional = 1');
      await tester.tap(find.text('Relink'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));

      expect(notices.notice?.message, contains('no longer current'));
      expect(await pendingRecoveryReviews(database, serverId), hasLength(1));
      await _tearDown(tester);
    }, skip: !sqliteAvailable);
  }

  testWidgets('only live songs are offered as replacements', (tester) async {
    final (database, serverId) = await _seedServer();
    await _song(database, 'gone-copy', 'Removed Copy', tombstoned: true);
    await _song(database, 'live-copy', 'Live Copy');
    await database.libraryDao.upsertProvisionalSongs([
      SongsTableCompanion.insert(id: 'kept-copy', title: 'Kept Copy'),
    ]);
    await _named(database, serverId, 'song', [
      'gone-copy',
      'kept-copy',
      'live-copy',
    ]);
    await _pumpScreen(tester, database, serverId);

    await tester.tap(find.text('Possible Replacements'));
    await tester.pumpAndSettle();

    expect(find.text('Removed Copy'), findsNothing);
    expect(find.text('Kept Copy'), findsNothing);
    expect(find.text('Live Copy'), findsOneWidget);
    await _tearDown(tester);
  }, skip: !sqliteAvailable);

  testWidgets('old copies do not push the live song out of Find Match', (
    tester,
  ) async {
    final (database, serverId) = await _seedServer();
    await _song(database, 'z-live', 'Intro');
    for (var i = 0; i < 25; i++) {
      // Downloaded, so search would offer it.
      await database.libraryDao.upsertProvisionalSongs([
        SongsTableCompanion.insert(id: 'a$i', title: 'Intro'),
      ]);
      await database.customStatement(
        'INSERT INTO cached_tracks (song_id, file_path, file_size, format, '
        'cache_type, download_status, last_accessed_at) '
        "VALUES ('a$i', '/x$i', 1, 'mp3', 'permanent', 'complete', 0)",
      );
    }
    await database.librarySyncDao.recordRecoveryReview(
      serverId: serverId,
      entityType: 'song',
      oldId: 'a0',
      savedTitle: 'Intro',
      reason: 'missingFromCatalog',
    );
    await _pumpScreen(tester, database, serverId);

    await tester.tap(find.text('Find Match'));
    await tester.pumpAndSettle();

    expect(find.byType(ListTile), findsOneWidget);
    await _tearDown(tester);
  }, skip: !sqliteAvailable);

  // A recordings suggestion reads 'missing' again after the next full check.
  for (final reason in ['ambiguousMatch', 'missingFromCatalog']) {
    testWidgets('an album suggestion moves like and rating once, $reason', (
      tester,
    ) async {
      final (database, serverId) = await _seedServer();
      await database.libraryDao.upsertAlbums([
        AlbumsTableCompanion.insert(id: 'new', name: 'Renamed'),
      ]);
      await database.libraryDao.upsertProvisionalAlbums([
        AlbumsTableCompanion.insert(
          id: 'old',
          name: 'Original',
          starred: Value(DateTime(2026)),
          userRating: const Value(4),
        ),
      ]);
      await database.librarySyncDao.recordRecoveryReview(
        serverId: serverId,
        entityType: 'album',
        oldId: 'old',
        savedTitle: 'Original',
        reason: reason,
        candidateJson: '{"candidateIds":["new"],"matchReason":"recordings"}',
      );
      await _pumpScreen(tester, database, serverId);

      await tester.tap(find.text('Possible Replacements'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ListTile).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Relink'));
      await tester.pumpAndSettle();

      final moved = (await database.libraryDao.getAlbumById('new'))!;
      expect(moved.starred, isNotNull);
      expect(moved.userRating, 4);
      expect(
        [
          for (final action in await database.starSyncDao.getPendingActions())
            '${action.itemId}:${action.operation}',
        ]..sort(),
        ['new:rating', 'new:star'],
      );
      expect(await pendingRecoveryReviews(database, serverId), isEmpty);
      await _tearDown(tester);
    }, skip: !sqliteAvailable);
  }

  for (final button in ['Possible Replacements', 'Find Match']) {
    testWidgets('$button moves each old copy onto the live song (#1527)', (
      tester,
    ) async {
      final (database, serverId) = await _seedServer();
      await _song(database, 'live', 'Same Title');
      for (final (id, rating) in [('o1', 0), ('o2', 4)]) {
        await database.libraryDao.upsertProvisionalSongs([
          SongsTableCompanion.insert(
            id: id,
            title: 'Same Title',
            starred: Value(id == 'o1' ? DateTime(2026) : null),
            userRating: Value(rating),
          ),
        ]);
        await database.customStatement(
          "INSERT INTO play_history (song_id, played_at) VALUES ('$id', $rating)",
        );
        await database.librarySyncDao.recordRecoveryReview(
          serverId: serverId,
          entityType: 'song',
          oldId: id,
          savedTitle: 'Same Title',
          reason: 'ambiguousMatch',
          candidateJson: '{"candidateIds":["live"]}',
        );
      }
      await _pumpScreen(tester, database, serverId);

      for (var left = 1; left >= 0; left--) {
        await tester.tap(find.text(button).first);
        await tester.pumpAndSettle();
        await tester.tap(find.byType(ListTile).last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Relink'));
        await tester.pumpAndSettle();
        expect(
          await pendingRecoveryReviews(database, serverId),
          hasLength(left),
        );
      }

      final live = (await database.libraryDao.getSongById('live'))!;
      expect(live.starred, isNotNull);
      expect(live.userRating, 4);
      final plays = await database
          .customSelect('SELECT song_id FROM play_history')
          .get();
      expect(plays.map((r) => r.data['song_id']), ['live', 'live']);
      await tester.pump(const Duration(seconds: 5));
      await _tearDown(tester);
    }, skip: !sqliteAvailable);
  }

  testWidgets('an older entry for a live song cannot be applied', (
    tester,
  ) async {
    final (database, serverId) = await _seedServer();
    // Written by an older build: the entry is for the live song.
    await _song(database, 'was', 'Was', liked: true);
    await database.libraryDao.upsertProvisionalSongs([
      SongsTableCompanion.insert(id: 'old-copy', title: 'Old Copy'),
    ]);
    await _named(database, serverId, 'song', ['old-copy']);
    final notices = AppNoticeController();
    await _pumpScreen(tester, database, serverId, notices: notices);

    await tester.tap(find.text('Possible Replacements'));
    await tester.pumpAndSettle();
    expect(find.text('Old Copy'), findsNothing);

    // Even a live candidate is refused: the listed song is still there.
    await _song(database, 'other', 'Other');
    await database.customStatement(
      "UPDATE library_recovery_review SET candidate_json = "
      "'{\"candidateIds\":[\"other\"]}'",
    );
    await tester.pump(const Duration(seconds: 5));
    await _tearDown(tester);
    await _pumpScreen(tester, database, serverId, notices: notices);
    await tester.tap(find.text('Possible Replacements'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Other').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Relink'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    expect(notices.notice?.message, contains('no longer current'));
    expect(await database.libraryDao.getSongById('was'), isNotNull);
    expect(await pendingRecoveryReviews(database, serverId), hasLength(1));
    await tester.pump(const Duration(seconds: 5));
    await _tearDown(tester);
  }, skip: !sqliteAvailable);

  testWidgets('a song waiting for its rebuild is not moved', (tester) async {
    final (database, serverId) = await _seedServer();
    await _song(database, 'other', 'Other');
    await database.libraryDao.upsertProvisionalSongs([
      SongsTableCompanion.insert(id: 'waiting', title: 'Waiting'),
    ]);
    await database.customStatement(
      "UPDATE songs SET catalog_availability = 'pendingRebuild' "
      "WHERE id = 'waiting'",
    );
    await database.librarySyncDao.recordRecoveryReview(
      serverId: serverId,
      entityType: 'song',
      oldId: 'waiting',
      savedTitle: 'Other',
      reason: 'missingFromCatalog',
    );
    final notices = AppNoticeController();
    await _pumpScreen(tester, database, serverId, notices: notices);
    await tester.tap(find.text('Find Match'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ListTile).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Relink'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    expect(notices.notice?.message, contains('no longer current'));
    expect(await database.libraryDao.getSongById('waiting'), isNotNull);
    expect(await pendingRecoveryReviews(database, serverId), hasLength(1));
    await tester.pump(const Duration(seconds: 5));
    await _tearDown(tester);
  }, skip: !sqliteAvailable);

  testWidgets('a stale replacement is rejected at apply time', (tester) async {
    final database = createTestDatabase();
    addTearDown(database.close);
    final serverId = await database
        .into(database.serverConfigTable)
        .insert(
          ServerConfigTableCompanion.insert(
            url: 'https://example.com',
            username: 'alice',
            apiVersion: '1.16.1',
          ),
        );
    await database.librarySyncDao.recordRecoveryReview(
      serverId: serverId,
      entityType: 'song',
      oldId: 'song-gone',
      savedTitle: 'Missing Favorite',
      savedSubtitle: 'An Artist',
      reason: 'missingFromCatalog',
      evidenceGeneration: 3,
    );
    await database.libraryDao.upsertSongs([
      SongsTableCompanion.insert(id: 'song-new', title: 'Missing Favorite'),
    ]);

    final notices = AppNoticeController();
    await _pumpScreen(tester, database, serverId, notices: notices);

    await tester.tap(find.text('Find Match'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Missing Favorite').last);
    await tester.pumpAndSettle();
    // The replacement disappears while the preview is open.
    await (database.delete(
      database.songsTable,
    )..where((t) => t.id.equals('song-new'))).go();
    await tester.tap(find.text('Relink'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    expect(notices.notice?.message, contains('no longer current'));
    // The stale replacement is rejected: the entry stays pending and no
    // alias was recorded.
    final pending = await pendingRecoveryReviews(database, serverId);
    expect(pending, hasLength(1));
    final aliases = await database
        .customSelect(
          "SELECT old_id FROM entity_identity_aliases WHERE entity_type = 'song';",
        )
        .get();
    expect(aliases, isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  }, skip: !sqliteAvailable);

  testWidgets(
    'a failed remap shows the neutral relink error, not the stale message',
    (tester) async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final serverId = await database
          .into(database.serverConfigTable)
          .insert(
            ServerConfigTableCompanion.insert(
              url: 'https://example.com',
              username: 'alice',
              apiVersion: '1.16.1',
            ),
          );
      await database.librarySyncDao.recordRecoveryReview(
        serverId: serverId,
        entityType: 'song',
        oldId: 'song-gone',
        savedTitle: 'Missing Favorite',
        savedSubtitle: 'An Artist',
        reason: 'missingFromCatalog',
        evidenceGeneration: 3,
      );
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(id: 'song-new', title: 'Missing Favorite'),
      ]);

      final notices = AppNoticeController();
      await _pumpScreen(tester, database, serverId, notices: notices);

      await tester.tap(find.text('Find Match'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Missing Favorite').last);
      await tester.pumpAndSettle();
      // The remap itself fails while the replacement is still current.
      await database.customStatement('DROP TABLE entity_identity_aliases;');
      await tester.tap(find.text('Relink'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));

      expect(notices.notice?.message, 'Couldn’t relink this item. Try again.');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    },
    skip: !sqliteAvailable,
  );

  testWidgets(
    'an entry deleted while Find Match is open shows already resolved',
    (tester) async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final serverId = await database
          .into(database.serverConfigTable)
          .insert(
            ServerConfigTableCompanion.insert(
              url: 'https://example.com',
              username: 'alice',
              apiVersion: '1.16.1',
            ),
          );
      await database.librarySyncDao.recordRecoveryReview(
        serverId: serverId,
        entityType: 'song',
        oldId: 'song-gone',
        savedTitle: 'Missing Favorite',
        savedSubtitle: 'An Artist',
        reason: 'missingFromCatalog',
        evidenceGeneration: 3,
      );
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(id: 'song-new', title: 'Missing Favorite'),
      ]);

      final notices = AppNoticeController();
      await _pumpScreen(tester, database, serverId, notices: notices);

      await tester.tap(find.text('Find Match'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Missing Favorite').last);
      await tester.pumpAndSettle();
      // A sync resolves (deletes) the row while the preview is open.
      await database.customStatement('DELETE FROM library_recovery_review');
      await tester.tap(find.text('Relink'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));

      expect(notices.notice?.message, 'This entry was already resolved.');
      expect(tester.takeException(), isNull);
      final aliases = await database
          .customSelect('SELECT old_id FROM entity_identity_aliases;')
          .get();
      expect(aliases, isEmpty);

      // Let the notice's auto-dismiss timer finish.
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    },
    skip: !sqliteAvailable,
  );

  group('grouped list and bulk actions', () {
    testWidgets('orders albums, artists, then songs under album headers', (
      tester,
    ) async {
      final (database, serverId) = await _seedServer();
      await _review(
        database,
        serverId,
        'album-gone',
        'Lost Album',
        type: 'album',
        subtitle: 'Some Band',
      );
      await _review(
        database,
        serverId,
        'artist-gone',
        'Lost Artist',
        type: 'artist',
      );
      await _song(database, 's1', 'First', album: 'Alpha Album', artist: 'Ann');
      await _song(
        database,
        's2',
        'Second',
        album: 'Alpha Album',
        artist: 'Ann',
      );
      await _song(database, 's3', 'Single', album: '', artist: 'Bo');
      await _review(database, serverId, 's3', 'Single');
      await _review(database, serverId, 's1', 'First');
      await _review(database, serverId, 's2', 'Second');

      await _pumpScreen(tester, database, serverId);

      double y(String text) => tester.getTopLeft(find.text(text)).dy;
      final order = [
        y('Albums'),
        y('Lost Album'),
        y('Artists'),
        y('Lost Artist'),
        y('Alpha Album'),
        y('First'),
        y('Second'),
        y('Other Songs'),
        y('Single'),
      ];
      expect(order, orderedEquals([...order]..sort()));
      expect(order.toSet(), hasLength(order.length));
      await _tearDown(tester);
    }, skip: !sqliteAvailable);

    testWidgets('Keep All marks only pending rows and the list empties', (
      tester,
    ) async {
      final (database, serverId) = await _seedServer();
      await _review(database, serverId, 'a', 'A');
      await _review(database, serverId, 'b', 'B', type: 'album');
      await _review(database, serverId, 'c', 'C');
      final c = (await pendingRecoveryReviews(
        database,
        serverId,
      )).firstWhere((r) => r.oldId == 'c');
      await database.librarySyncDao.setRecoveryReviewDisposition(
        id: c.id,
        disposition: 'removedFromLiked',
      );

      await _pumpScreen(tester, database, serverId);
      await tester.tap(find.text('Keep All'));
      await tester.pumpAndSettle();

      expect(await pendingRecoveryReviews(database, serverId), isEmpty);
      final all = await database
          .select(database.libraryRecoveryReviewTable)
          .get();
      expect(
        {for (final r in all) r.oldId: r.disposition},
        {'a': 'keptForLater', 'b': 'keptForLater', 'c': 'removedFromLiked'},
      );
      expect(find.text('Nothing Unavailable'), findsOneWidget);
      await _tearDown(tester);
    }, skip: !sqliteAvailable);

    testWidgets('Remove from Liked cancel changes nothing', (tester) async {
      final (database, serverId) = await _seedServer();
      await _song(database, 'gone', 'Gone', liked: true, tombstoned: true);
      await _review(database, serverId, 'gone', 'Gone');

      await _pumpScreen(tester, database, serverId);
      await tester.tap(find.byTooltip('Remove from Liked'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(await database.libraryDao.getSongStarred('gone'), isNotNull);
      expect(await pendingRecoveryReviews(database, serverId), hasLength(1));
      expect(await database.starSyncDao.getPendingActions(), isEmpty);
      await _tearDown(tester);
    }, skip: !sqliteAvailable);

    testWidgets('confirm on a tombstoned song unlikes locally only', (
      tester,
    ) async {
      final (database, serverId) = await _seedServer();
      await _song(database, 'gone', 'Gone', liked: true, tombstoned: true);
      // An earlier star that never reached the server.
      await database.starSyncDao.queueStarAction(
        itemId: 'gone',
        itemType: 'song',
        action: 'star',
      );
      await _review(database, serverId, 'gone', 'Gone');

      await _pumpScreen(tester, database, serverId);
      await tester.tap(find.byTooltip('Remove from Liked'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();

      expect(await database.libraryDao.getSongStarred('gone'), isNull);
      expect(await database.starSyncDao.getPendingActions(), isEmpty);
      final all = await database
          .select(database.libraryRecoveryReviewTable)
          .get();
      expect(all.single.disposition, 'removedFromLiked');
      await _tearDown(tester);
    }, skip: !sqliteAvailable);

    testWidgets('confirm on a held song still queues the unstar', (
      tester,
    ) async {
      final (database, serverId) = await _seedServer();
      await _song(database, 'held', 'Held', liked: true);
      await database.customStatement('UPDATE songs SET is_provisional = 1');
      await _review(
        database,
        serverId,
        'held',
        'Held',
        reason: 'ambiguousMatch',
      );

      await _pumpScreen(tester, database, serverId);
      await tester.tap(find.byTooltip('Remove from Liked'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();

      expect(await database.libraryDao.getSongStarred('held'), isNull);
      final queue = await database.starSyncDao.getPendingActions();
      expect(queue.map((q) => (q.itemId, q.action)), [('held', 'unstar')]);
      await _tearDown(tester);
    }, skip: !sqliteAvailable);

    testWidgets('an older entry for a live song cannot take its like', (
      tester,
    ) async {
      final (database, serverId) = await _seedServer();
      await _song(database, 'live', 'Live', liked: true);
      await _review(
        database,
        serverId,
        'live',
        'Live',
        reason: 'ambiguousMatch',
      );

      await _pumpScreen(tester, database, serverId);

      expect(find.text('Live'), findsOneWidget);
      expect(find.byTooltip('Remove from Liked'), findsNothing);
      expect(find.text('Remove All from Liked'), findsNothing);
      await _tearDown(tester);
    }, skip: !sqliteAvailable);

    testWidgets('a song that comes back before the confirm keeps its like', (
      tester,
    ) async {
      final (database, serverId) = await _seedServer();
      await _song(database, 'live', 'Live', liked: true, tombstoned: true);
      await _review(
        database,
        serverId,
        'live',
        'Live',
        reason: 'ambiguousMatch',
      );

      await _pumpScreen(tester, database, serverId);
      await tester.tap(find.byTooltip('Remove from Liked'));
      await tester.pumpAndSettle();
      await database.customStatement(
        'UPDATE songs SET server_deleted_at = NULL',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();

      expect(await database.libraryDao.getSongStarred('live'), isNotNull);
      expect(await database.starSyncDao.getPendingActions(), isEmpty);
      await _tearDown(tester);
    }, skip: !sqliteAvailable);

    testWidgets(
      'a hidden song that a server search found again keeps its like',
      (tester) async {
        final (database, serverId) = await _seedServer();
        final dao = database.libraryDao;
        final song = SongsTableCompanion.insert(
          id: 'back',
          title: 'Back',
          starred: Value(DateTime(2026)),
        );
        // A library reset leaves a provisional row, which the rebuild then hides.
        await dao.upsertProvisionalSongs([song]);
        await database.customStatement(
          "UPDATE songs SET catalog_availability = 'pendingRebuild'",
        );
        await dao.retainOrRemoveServerSongs([(await dao.getSongById('back'))!]);
        expect((await dao.getSongById('back'))!.serverDeletedAt, isNotNull);
        await _review(database, serverId, 'back', 'Back');
        // Older builds then let the search store it again (#1534).
        await database.customStatement(
          'UPDATE songs SET is_provisional = 1, server_deleted_at = NULL',
        );

        await _pumpScreen(tester, database, serverId);

        expect(find.text('Back'), findsOneWidget);
        expect(find.byTooltip('Remove from Liked'), findsNothing);
        expect(find.text('Remove All from Liked'), findsNothing);
        await _tearDown(tester);
      },
      skip: !sqliteAvailable,
    );

    testWidgets('a song waiting for its rebuild keeps its like', (
      tester,
    ) async {
      final (database, serverId) = await _seedServer();
      await _song(database, 'dead', 'Dead', liked: true, tombstoned: true);
      await _song(database, 'waiting', 'Waiting', liked: true);
      await database.customStatement(
        'UPDATE songs SET is_provisional = 1, '
        "catalog_availability = 'pendingRebuild' WHERE id = 'waiting'",
      );
      await _review(database, serverId, 'dead', 'Dead');
      await _review(database, serverId, 'waiting', 'Waiting');

      await _pumpScreen(tester, database, serverId);
      // Only the song that is gone has the button.
      expect(find.byTooltip('Remove from Liked'), findsOneWidget);
      await tester.tap(find.text('Remove All from Liked'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();

      expect(await database.libraryDao.getSongStarred('dead'), isNull);
      expect(await database.libraryDao.getSongStarred('waiting'), isNotNull);
      expect(await database.starSyncDao.getPendingActions(), isEmpty);
      await _tearDown(tester);
    }, skip: !sqliteAvailable);

    testWidgets(
      'Remove from Liked on an album row unlikes it locally and resolves the row',
      (tester) async {
        final (database, serverId) = await _seedServer();
        await database.libraryDao.upsertProvisionalAlbums([
          AlbumsTableCompanion.insert(
            id: 'album-gone',
            name: 'Lost Album',
            starred: Value(DateTime(2026)),
          ),
          AlbumsTableCompanion.insert(id: 'album-plain', name: 'Plain Album'),
        ]);
        await database.libraryDao.upsertProvisionalArtists([
          ArtistsTableCompanion.insert(
            id: 'artist-gone',
            name: 'Lost Artist',
            starred: Value(DateTime(2026)),
          ),
        ]);
        // A star that never reached the server for an id it no longer has.
        await database.starSyncDao.queueStarAction(
          itemId: 'album-gone',
          itemType: 'album',
          action: 'star',
        );
        await _review(
          database,
          serverId,
          'album-gone',
          'Lost Album',
          type: 'album',
        );
        await _review(
          database,
          serverId,
          'artist-gone',
          'Lost Artist',
          type: 'artist',
        );

        await _pumpScreen(tester, database, serverId);
        // Only liked rows offer it: one button per liked row.
        expect(find.byTooltip('Remove from Liked'), findsNWidgets(2));
        await tester.tap(find.byTooltip('Remove from Liked').first);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
        await tester.pumpAndSettle();

        expect(
          (await database.libraryDao.getAlbumById('album-gone'))!.starred,
          isNull,
        );
        expect(await database.starSyncDao.getPendingActions(), isEmpty);
        final dispositions = {
          for (final r
              in await database
                  .select(database.libraryRecoveryReviewTable)
                  .get())
            r.oldId: r.disposition,
        };
        expect(dispositions['album-gone'], 'removedFromLiked');
        expect(dispositions['artist-gone'], 'pending');
        expect(
          (await database.libraryDao.getArtistById('artist-gone'))!.starred,
          isNotNull,
        );
        await _tearDown(tester);
      },
      skip: !sqliteAvailable,
    );

    testWidgets(
      'Keep for Later on an album row keeps the like and the row stays out of Liked',
      (tester) async {
        final (database, serverId) = await _seedServer();
        await database.libraryDao.upsertProvisionalAlbums([
          AlbumsTableCompanion.insert(
            id: 'album-gone',
            name: 'Lost Album',
            starred: Value(DateTime(2026)),
          ),
        ]);
        await _review(
          database,
          serverId,
          'album-gone',
          'Lost Album',
          type: 'album',
        );

        await _pumpScreen(tester, database, serverId);
        await tester.tap(find.text('Keep for Later'));
        await tester.pumpAndSettle();

        final review = await database
            .select(database.libraryRecoveryReviewTable)
            .getSingle();
        expect(review.disposition, 'keptForLater');
        expect(
          (await database.libraryDao.getAlbumById('album-gone'))!.starred,
          isNotNull,
        );
        final liked = await database.libraryDao.watchLikedAlbums().first;
        expect(liked, isEmpty);
        await _tearDown(tester);
      },
      skip: !sqliteAvailable,
    );

    testWidgets('a rated-only album offers Keep, not Remove from Liked', (
      tester,
    ) async {
      final (database, serverId) = await _seedServer();
      await database.libraryDao.upsertProvisionalAlbums([
        AlbumsTableCompanion.insert(
          id: 'album-gone',
          name: 'Lost Album',
          userRating: const Value(4),
        ),
      ]);
      await _review(
        database,
        serverId,
        'album-gone',
        'Lost Album',
        type: 'album',
      );

      await _pumpScreen(tester, database, serverId);

      expect(find.text('Keep for Later'), findsOneWidget);
      expect(find.byTooltip('Remove from Liked'), findsNothing);
      expect(find.text('Remove All from Liked'), findsNothing);
      await _tearDown(tester);
    }, skip: !sqliteAvailable);

    testWidgets('an external row offers no Remove from Liked', (tester) async {
      final (database, serverId) = await _seedServer();
      await _song(database, 'ext-1', 'Remote', liked: true);
      await _song(database, 'flagged', 'Flagged', liked: true, external: true);
      await _review(database, serverId, 'ext-1', 'Remote');
      await _review(database, serverId, 'flagged', 'Flagged');

      await _pumpScreen(tester, database, serverId);

      expect(find.byTooltip('Remove from Liked'), findsNothing);
      expect(find.text('Remove All from Liked'), findsNothing);
      await _tearDown(tester);
    }, skip: !sqliteAvailable);

    testWidgets('empty state shows an icon, a title and the reason', (
      tester,
    ) async {
      final (database, serverId) = await _seedServer();
      await _pumpScreen(tester, database, serverId);

      expect(find.text('Nothing Unavailable'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
      await _tearDown(tester);
    }, skip: !sqliteAvailable);

    testWidgets(
      "per-album Remove All un-likes only that album's removable rows",
      (tester) async {
        final (database, serverId) = await _seedServer();
        await _song(database, 'a1', 'A One', album: 'Alb A', liked: true);
        await _song(
          database,
          'a2',
          'A Two',
          album: 'Alb A',
          liked: true,
          tombstoned: true,
        );
        await _song(database, 'a3', 'A Three', album: 'Alb A');
        await _song(database, 'b1', 'B One', album: 'Alb B', liked: true);
        for (final id in ['a1', 'a2', 'a3', 'b1']) {
          await _review(database, serverId, id, id);
        }

        final semantics = tester.ensureSemantics();
        await _pumpScreen(tester, database, serverId);
        final group = find.byKey(
          const ValueKey<String>('unavailable-album-Alb A\u0000'),
        );
        // The heading stays a heading; Remove All is its own button node.
        expect(
          tester.getSemantics(
            find.descendant(of: group, matching: find.text('Alb A')),
          ),
          isSemantics(isHeader: true, isButton: false),
        );
        semantics.dispose();
        await tester.tap(
          find.descendant(of: group, matching: find.text('Remove All')),
        );
        await tester.pumpAndSettle();
        // One removable row in the group: a1 is still in the library, a3 has no
        // like and b1 is the other album's.
        expect(
          find.text(
            'This song leaves your Liked list. Downloads and playlists keep it.',
          ),
          findsOneWidget,
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
        await tester.pumpAndSettle();

        expect(await database.libraryDao.getSongStarred('a1'), isNotNull);
        expect(await database.libraryDao.getSongStarred('a2'), isNull);
        expect(await database.libraryDao.getSongStarred('b1'), isNotNull);
        expect(await database.starSyncDao.getPendingActions(), isEmpty);
        final dispositions = {
          for (final r
              in await database
                  .select(database.libraryRecoveryReviewTable)
                  .get())
            r.oldId: r.disposition,
        };
        expect(dispositions, {
          'a1': 'pending',
          'a2': 'removedFromLiked',
          'a3': 'pending',
          'b1': 'pending',
        });
        await _tearDown(tester);
      },
      skip: !sqliteAvailable,
    );

    testWidgets(
      'per-album Remove All is hidden when every song is still here',
      (tester) async {
        final (database, serverId) = await _seedServer();
        for (final id in ['a1', 'a2']) {
          await _song(database, id, id, album: 'Alb A', liked: true);
          await _review(database, serverId, id, id);
        }

        await _pumpScreen(tester, database, serverId);

        expect(find.text('Alb A'), findsOneWidget);
        expect(find.text('Remove All'), findsNothing);
        expect(find.text('Remove All from Liked'), findsNothing);
        await _tearDown(tester);
      },
      skip: !sqliteAvailable,
    );

    testWidgets(
      'per-album Remove All spares a song that comes back before the confirm',
      (tester) async {
        final (database, serverId) = await _seedServer();
        for (final id in ['gone', 'back']) {
          await _song(
            database,
            id,
            id,
            album: 'Alb A',
            liked: true,
            tombstoned: true,
          );
          await _review(database, serverId, id, id);
        }

        await _pumpScreen(tester, database, serverId);
        await tester.tap(find.text('Remove All'));
        await tester.pumpAndSettle();
        await database.customStatement(
          "UPDATE songs SET server_deleted_at = NULL WHERE id = 'back'",
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
        await tester.pumpAndSettle();

        expect(await database.libraryDao.getSongStarred('gone'), isNull);
        expect(await database.libraryDao.getSongStarred('back'), isNotNull);
        expect(await database.starSyncDao.getPendingActions(), isEmpty);
        expect(
          {
            for (final r
                in await database
                    .select(database.libraryRecoveryReviewTable)
                    .get())
              r.oldId: r.disposition,
          },
          {'gone': 'removedFromLiked', 'back': 'pending'},
        );
        await _tearDown(tester);
      },
      skip: !sqliteAvailable,
    );

    testWidgets('per-album Remove All is hidden when the album is all remote', (
      tester,
    ) async {
      final (database, serverId) = await _seedServer();
      await _song(
        database,
        'ext-1',
        'Remote',
        album: 'Remote Alb',
        liked: true,
      );
      await _song(
        database,
        'flagged',
        'Flagged',
        album: 'Remote Alb',
        liked: true,
        external: true,
      );
      for (final id in ['ext-1', 'flagged']) {
        await _review(database, serverId, id, id);
      }

      await _pumpScreen(tester, database, serverId);

      expect(find.text('Remote Alb'), findsOneWidget);
      expect(find.text('Remove All'), findsNothing);
      await _tearDown(tester);
    }, skip: !sqliteAvailable);

    testWidgets(
      'a wide pane splits in two columns, even for same-titled albums',
      (tester) async {
        final (database, serverId) = await _seedServer();
        for (final (id, artist) in [('x1', 'Ann'), ('x2', 'Bob')]) {
          await _song(
            database,
            id,
            'Song $id',
            album: 'Greatest Hits',
            artist: artist,
            liked: true,
          );
          await _review(database, serverId, id, id);
        }

        await _pumpScreen(tester, database, serverId, paneColumn: 1700);

        expect(tester.takeException(), isNull);
        expect(find.text('Greatest Hits'), findsNWidgets(2));
        final left = tester.getTopLeft(find.text('x1')).dx;
        final right = tester.getTopLeft(find.text('x2')).dx;
        expect(right - left, greaterThan(500));
        await _tearDown(tester);
      },
      skip: !sqliteAvailable,
    );

    testWidgets(
      'bulk remove covers only gone starred song rows, one confirmation',
      (tester) async {
        final (database, serverId) = await _seedServer();
        await _song(database, 'dead', 'Dead', liked: true, tombstoned: true);
        await _song(database, 'live', 'Live', liked: true);
        await _song(database, 'plain', 'Plain', tombstoned: true);
        await _song(database, 'ext-9', 'Remote', liked: true);
        for (final id in ['dead', 'live', 'plain', 'ext-9']) {
          await _review(database, serverId, id, id);
        }
        await _review(database, serverId, 'alb', 'Album', type: 'album');

        await _pumpScreen(tester, database, serverId);
        await tester.tap(find.text('Remove All from Liked'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
        await tester.pumpAndSettle();

        expect(await database.libraryDao.getSongStarred('dead'), isNull);
        expect(await database.libraryDao.getSongStarred('live'), isNotNull);
        expect(await database.libraryDao.getSongStarred('ext-9'), isNotNull);
        expect(await database.starSyncDao.getPendingActions(), isEmpty);
        final all = await database
            .select(database.libraryRecoveryReviewTable)
            .get();
        expect(
          {for (final r in all) r.oldId: r.disposition},
          {
            'dead': 'removedFromLiked',
            'live': 'pending',
            'plain': 'pending',
            'ext-9': 'pending',
            'alb': 'pending',
          },
        );
        await _tearDown(tester);
      },
      skip: !sqliteAvailable,
    );
  });

  // #1539
  for (final type in ['album', 'artist']) {
    Future<(NavisDatabase, int)> gone() async {
      final (database, serverId) = await _seedServer();
      await _parent(database, type, 'was', provisional: true);
      await database.customStatement('UPDATE ${type}s SET starred = 1');
      return (database, serverId);
    }

    Future<Object?> like(NavisDatabase database, String id) async =>
        (await database
                .customSelect("SELECT starred FROM ${type}s WHERE id = '$id'")
                .getSingleOrNull())
            ?.data['starred'];

    testWidgets('an $type that comes back before the confirm keeps its like', (
      tester,
    ) async {
      final (database, serverId) = await gone();
      await _review(database, serverId, 'was', 'Was', type: type);
      await _pumpScreen(tester, database, serverId);
      await tester.tap(find.byTooltip('Remove from Liked'));
      await tester.pumpAndSettle();
      await database.customStatement('UPDATE ${type}s SET is_provisional = 0');
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(await like(database, 'was'), isNotNull);
      expect(await pendingRecoveryReviews(database, serverId), hasLength(1));
      await _tearDown(tester);
    }, skip: !sqliteAvailable);

    testWidgets('an entry for a live $type offers no removal', (tester) async {
      final (database, serverId) = await gone();
      await database.customStatement('UPDATE ${type}s SET is_provisional = 0');
      await _review(database, serverId, 'was', 'Was', type: type);
      await _pumpScreen(tester, database, serverId);
      expect(find.byTooltip('Remove from Liked'), findsNothing);
      await _tearDown(tester);
    }, skip: !sqliteAvailable);

    testWidgets('an entry for an $type a reset has yet to reconfirm offers '
        'no removal', (tester) async {
      final (database, serverId) = await gone();
      await _review(database, serverId, 'was', 'Was', type: type);
      await database.libraryDao.clearLibraryData();
      await _pumpScreen(tester, database, serverId);
      expect(find.text('Keep for Later'), findsOneWidget);
      expect(find.byTooltip('Remove from Liked'), findsNothing);
      await _tearDown(tester);
    }, skip: !sqliteAvailable);

    for (final (state, change) in [
      ('is back', 'is_provisional = 0'),
      ('waits for a rebuild', "catalog_availability = 'pendingRebuild'"),
    ]) {
      testWidgets('an $type that $state is not moved to a replacement', (
        tester,
      ) async {
        final (database, serverId) = await gone();
        await _parent(database, type, 'next');
        await _named(database, serverId, type, ['next']);
        final notices = AppNoticeController();
        await _pumpScreen(tester, database, serverId, notices: notices);
        await tester.tap(find.text('Possible Replacements'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Next').last);
        await tester.pumpAndSettle();
        await database.customStatement(
          "UPDATE ${type}s SET $change WHERE id = 'was'",
        );
        await tester.tap(find.text('Relink'));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 50));
        expect(notices.notice?.message, contains('no longer current'));
        expect(
          (await like(database, 'was'), await like(database, 'next')),
          (1, null),
        );
        await tester.pump(const Duration(seconds: 5));
        await _tearDown(tester);
      }, skip: !sqliteAvailable);
    }
  }

  testWidgets('Remove All leaves an album that is back alone', (tester) async {
    final (database, serverId) = await _seedServer();
    await _parent(database, 'album', 'gone', provisional: true);
    await _parent(database, 'album', 'back');
    await database.customStatement('UPDATE albums SET starred = 1');
    await _review(database, serverId, 'gone', 'Gone', type: 'album');
    await _review(database, serverId, 'back', 'Back', type: 'album');
    await _pumpScreen(tester, database, serverId);

    await tester.tap(find.text('Remove All from Liked'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();

    expect(
      {
        for (final row in await database.select(database.albumsTable).get())
          if (row.starred != null) row.id,
      },
      {'back'},
    );
    expect(
      (await pendingRecoveryReviews(database, serverId)).map((r) => r.oldId),
      ['back'],
    );
    await _tearDown(tester);
  }, skip: !sqliteAvailable);

  group('relink answers (#1837)', () {
    Future<List<String>> relinked(NavisDatabase database) async => [
      for (final alias in await database.songIdentityDao.getAliases())
        alias.canonicalSongId,
    ];

    Future<void> press(WidgetTester tester, String button) async {
      await tester.tap(find.text(button).last);
      await tester.pumpAndSettle();
    }

    // Two rows; the lower one is asked for its replacement.
    Future<(NavisDatabase, int)> openPicker(
      WidgetTester tester, {
      String button = 'Find Match',
      _Handler? handler,
      AppNoticeController? notices,
      _HeldSearch? search,
    }) async {
      final (database, serverId) = await _seedServer(interceptor: search);
      for (final (id, title) in [('a', 'Alpha'), ('b', 'Beta')]) {
        await _song(database, id, title, tombstoned: true, liked: true);
        await database.librarySyncDao.recordRecoveryReview(
          serverId: serverId,
          entityType: 'song',
          oldId: id,
          savedTitle: title,
          reason: 'missingFromCatalog',
          candidateJson: id == 'b' && button != 'Find Match'
              ? '{"candidateIds":["b-new"]}'
              : null,
        );
      }
      await _song(database, 'b-new', 'Beta');
      await _pumpScreen(
        tester,
        database,
        serverId,
        handler: handler,
        notices: notices,
      );
      search?.gate = Completer<void>();
      await press(tester, button);
      return (database, serverId);
    }

    // The lower row is answered, up to the confirm dialog.
    Future<(NavisDatabase, int)> openDialog(
      WidgetTester tester, {
      _Handler? handler,
      AppNoticeController? notices,
    }) async {
      final opened = await openPicker(
        tester,
        handler: handler,
        notices: notices,
      );
      await press(tester, 'Beta');
      return opened;
    }

    // A sync closes the upper row, which rebuilds the answered one away.
    Future<void> dropUpperRow(
      WidgetTester tester,
      NavisDatabase database,
    ) async {
      await database.customStatement(
        "DELETE FROM library_recovery_review WHERE old_id = 'a'",
      );
      database.markTablesUpdated([database.libraryRecoveryReviewTable]);
      await tester.pumpAndSettle();
      expect(find.text('Alpha'), findsNothing);
    }

    for (final button in ['Find Match', 'Possible Replacements']) {
      testWidgets('a $button choice survives a rebuilt row', (tester) async {
        final (database, _) = await openPicker(tester, button: button);
        await dropUpperRow(tester, database);
        await press(tester, 'Beta');
        await press(tester, 'Relink');
        expect(await relinked(database), ['b-new']);
        await _tearDown(tester);
      });
    }

    testWidgets('a row rebuilt during the search still gets its picker', (
      tester,
    ) async {
      final search = _HeldSearch();
      final (database, _) = await openPicker(tester, search: search);
      await dropUpperRow(tester, database);
      search.gate!.complete();
      await tester.pumpAndSettle();
      await press(tester, 'Beta');
      await press(tester, 'Relink');
      expect(await relinked(database), ['b-new']);
      await _tearDown(tester);
    });

    for (final gone in ['server', 'sign-in', 'database', 'page']) {
      testWidgets('no dialog when the $gone changed under the picker', (
        tester,
      ) async {
        final (database, serverId) = await openPicker(tester);
        final other = gone == 'database' ? createTestDatabase() : database;
        if (other != database) addTearDown(other.close);
        await _pumpScreen(
          tester,
          other,
          gone == 'server' ? serverId + 1 : serverId,
          signedOut: gone == 'sign-in',
          // Another widget around the screen: a new page takes its place.
          paneColumn: gone == 'page' ? 800 : null,
        );
        await press(tester, 'Beta');
        expect(find.text('Relink'), findsNothing);
        expect(await relinked(database), isEmpty);
        expect(await relinked(other), isEmpty);
        await _tearDown(tester);
      });
    }

    testWidgets('the running player is told the new id', (tester) async {
      final handler = _Handler();
      final (database, _) = await openDialog(tester, handler: handler);
      final epoch = SongIdentityCacheEpoch.value;
      await press(tester, 'Relink');
      expect(await relinked(database), ['b-new']);
      expect(handler.told, [
        {'b': 'b-new'},
      ]);
      expect(SongIdentityCacheEpoch.value, greaterThan(epoch));
      await _tearDown(tester);
    });

    testWidgets('a player that started under the dialog is told', (
      tester,
    ) async {
      final (database, serverId) = await openDialog(tester);
      final handler = _Handler();
      await _pumpScreen(tester, database, serverId, handler: handler);
      await press(tester, 'Relink');
      expect(await relinked(database), ['b-new']);
      expect(handler.told, hasLength(1));
      await _tearDown(tester);
    });

    testWidgets('a refusal is shown although the row was rebuilt', (
      tester,
    ) async {
      final notices = AppNoticeController();
      final (database, _) = await openDialog(tester, notices: notices);
      await dropUpperRow(tester, database);
      await database.customStatement(
        "UPDATE songs SET server_deleted_at = NULL WHERE id = 'b'",
      );
      await press(tester, 'Relink');
      expect(await relinked(database), isEmpty);
      expect(notices.notice, isNotNull);
      await _tearDown(tester);
    });

    testWidgets('a player error is not a failed relink', (tester) async {
      final notices = AppNoticeController();
      final (database, _) = await openDialog(
        tester,
        handler: _Handler(fails: true),
        notices: notices,
      );
      await press(tester, 'Relink');
      expect(await relinked(database), ['b-new']);
      expect(notices.notice, isNull);
      await _tearDown(tester);
    });

    testWidgets('a refused answer tells the player nothing', (tester) async {
      final handler = _Handler();
      final (database, _) = await openDialog(tester, handler: handler);
      await database.customStatement(
        "UPDATE songs SET server_deleted_at = NULL WHERE id = 'b'",
      );
      await press(tester, 'Relink');
      expect(await relinked(database), isEmpty);
      expect(handler.told, isEmpty);
      await _tearDown(tester);
    });

    testWidgets('an answer survives another row leaving under the dialog', (
      tester,
    ) async {
      final handler = _Handler();
      final (database, _) = await openDialog(tester, handler: handler);
      await dropUpperRow(tester, database);
      await press(tester, 'Relink');
      expect(await relinked(database), ['b-new']);
      expect(handler.told, hasLength(1));
      await _tearDown(tester);
    });

    testWidgets('Cancel after the row was rebuilt applies nothing', (
      tester,
    ) async {
      final (database, _) = await openDialog(tester);
      await dropUpperRow(tester, database);
      await press(tester, 'Cancel');
      expect(await relinked(database), isEmpty);
      await _tearDown(tester);
    });

    for (final signedOut in [false, true]) {
      testWidgets(
        'no answer after ${signedOut ? 'sign-out' : 'a server change'}',
        (tester) async {
          final (database, serverId) = await openDialog(tester);
          await _pumpScreen(
            tester,
            database,
            serverId + 1,
            signedOut: signedOut,
          );
          await press(tester, 'Relink');
          expect(await relinked(database), isEmpty);
          await _tearDown(tester);
        },
      );
    }

    for (final playing in ['b', 'b-new']) {
      testWidgets('the playing $playing keeps its cache file', (tester) async {
        final directory = Directory.systemTemp.createTempSync('relink-');
        addTearDown(() => directory.deleteSync(recursive: true));
        const paths = MethodChannel('plugins.flutter.io/path_provider');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          paths,
          (_) async => directory.path,
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            paths,
            null,
          ),
        );
        final handler = _Handler(playing: playing);
        final (database, _) = await openDialog(tester, handler: handler);
        final rolling = Directory('${directory.path}/audio/rolling')
          ..createSync(recursive: true);
        final old = File('${rolling.path}/old.audio')..writeAsBytesSync([1]);
        final replacement = File('${rolling.path}/new.audio')
          ..writeAsBytesSync([1, 2]);
        for (final (id, file, type) in [
          // The rolling copy loses to the download, whichever id it has.
          ('b', old, playing == 'b' ? CacheType.rolling : CacheType.permanent),
          (
            'b-new',
            replacement,
            playing == 'b' ? CacheType.permanent : CacheType.rolling,
          ),
        ]) {
          await database.cacheDao.upsertCachedTrack(
            CachedTracksTableCompanion.insert(
              songId: id,
              filePath: file.path,
              fileSize: file.lengthSync(),
              format: 'mp3',
              lastAccessedAt: DateTime(2026),
              cacheType: type,
              downloadStatus: DownloadStatus.complete,
            ),
          );
        }
        await tester.tap(find.text('Relink'));
        // The cleanup looks at real files: let each step finish.
        for (var step = 0; step < 40; step++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(await relinked(database), ['b-new']);
        expect(old.existsSync(), isTrue);
        expect(replacement.existsSync(), isTrue);
        await _tearDown(tester);
      });
    }

    for (final type in ['album', 'artist']) {
      testWidgets('an $type answer tells the player nothing', (tester) async {
        final (database, serverId) = await _seedServer();
        await _parent(database, type, 'next');
        await _named(database, serverId, type, ['next']);
        final handler = _Handler();
        await _pumpScreen(tester, database, serverId, handler: handler);
        await press(tester, 'Possible Replacements');
        await press(tester, 'Next');
        await press(tester, 'Relink');
        final row = await database
            .select(database.libraryRecoveryReviewTable)
            .getSingle();
        expect(row.disposition, 'relinked');
        expect(handler.told, isEmpty);
        await _tearDown(tester);
      });
    }
  });
}

class _Handler extends InertPlaybackHandler {
  new({this.fails = false, this.playing});

  final bool fails;
  final String? playing;
  final told = <Map<String, String>>[];

  @override
  PlaybackSnapshot get snapshot =>
      const PlaybackSnapshot.idle().copyWith(currentSongId: playing);

  @override
  Future<void> applySongIdentityAliases(Map<String, String> aliases) async {
    if (fails) throw StateError('player');
    told.add(aliases);
  }
}

/// Holds the song search until [gate] completes.
class _HeldSearch extends QueryInterceptor {
  Completer<void>? gate;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    if (statement.contains('song_search_text')) await gate?.future;
    return await executor.runSelect(statement, args);
  }
}

Future<(NavisDatabase, int)> _seedServer({
  QueryInterceptor? interceptor,
}) async {
  final database = createTestDatabase(interceptor: interceptor);
  addTearDown(database.close);
  final serverId = await database
      .into(database.serverConfigTable)
      .insert(
        ServerConfigTableCompanion.insert(
          url: 'https://example.com',
          username: 'alice',
          apiVersion: '1.16.1',
        ),
      );
  return (database, serverId);
}

Future<void> _review(
  NavisDatabase database,
  int serverId,
  String oldId,
  String title, {
  String type = 'song',
  String? subtitle,
  String reason = 'missingFromCatalog',
}) => database.librarySyncDao.recordRecoveryReview(
  serverId: serverId,
  entityType: type,
  oldId: oldId,
  savedTitle: title,
  savedSubtitle: subtitle,
  reason: reason,
  evidenceGeneration: 3,
);

Future<void> _song(
  NavisDatabase database,
  String id,
  String title, {
  String? album,
  String? artist,
  bool liked = false,
  bool tombstoned = false,
  bool external = false,
}) async {
  await database.libraryDao.upsertSongs([
    SongsTableCompanion.insert(
      id: id,
      title: title,
      albumName: Value(album),
      artistName: Value(artist),
      starred: liked ? Value(DateTime(2026)) : const Value.absent(),
      isExternal: Value(external),
    ),
  ]);
  if (tombstoned) {
    await database.customStatement(
      'UPDATE songs SET server_deleted_at = 1769904000 '
      "WHERE id = '$id'",
    );
  }
}

Future<void> _parent(
  NavisDatabase database,
  String type,
  String id, {
  bool provisional = false,
}) async {
  if (type == 'album') {
    await database.libraryDao.upsertAlbums([
      AlbumsTableCompanion.insert(id: id, name: 'Next'),
    ]);
  } else {
    await database.libraryDao.upsertArtists([
      ArtistsTableCompanion.insert(id: id, name: 'Next'),
    ]);
  }
  if (provisional) {
    await database.customStatement('UPDATE ${type}s SET is_provisional = 1');
  }
}

Future<void> _named(
  NavisDatabase database,
  int serverId,
  String type,
  List<String> candidates,
) => database.librarySyncDao.recordRecoveryReview(
  serverId: serverId,
  entityType: type,
  oldId: 'was',
  savedTitle: 'Was',
  reason: 'missingFromCatalog',
  candidateJson: '{"candidateIds":["${candidates.join('","')}"]}',
);

Future<void> _tearDown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 1));
}

Future<void> _pumpScreen(
  WidgetTester tester,
  NavisDatabase database,
  int serverId, {
  AppNoticeController? notices,
  double? paneColumn,
  NavisPlaybackHandler? handler,
  bool signedOut = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(paneColumn ?? 800, 2400);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        navisDatabaseProvider.overrideWithValue(database),
        audioHandlerProvider.overrideWithValue(handler),
        serverConfigStateProvider.overrideWithValue(
          AsyncData(
            signedOut
                ? null
                : ServerConfigModel(
                    id: serverId,
                    url: 'https://example.com',
                    username: 'alice',
                    password: 'secret',
                    apiVersion: '1.16.1',
                  ),
          ),
        ),
      ],
      child: AppNoticeScope(
        notifier: notices ?? AppNoticeController(),
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: paneColumn == null
              ? const UnavailableReviewScreen()
              : SettingsPaneScope(
                  pageColumn: paneColumn,
                  previewColumn: null,
                  child: const UnavailableReviewScreen(),
                ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
