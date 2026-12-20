import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';

import '../../../helpers/test_database.dart';

void main() {
  late NavisDatabase database;

  setUp(() => database = createTestDatabase());
  tearDown(() => database.close());

  Future<void> artists(List<String> names) =>
      database.libraryDao.upsertArtists([
        for (final (i, name) in names.indexed)
          ArtistsTableCompanion.insert(id: 'a$i-$name', name: name),
      ]);

  Future<void> albums(List<(String, String?, int?)> rows) =>
      database.libraryDao.upsertAlbums([
        for (final (i, r) in rows.indexed)
          AlbumsTableCompanion.insert(
            id: 'b$i-${r.$1}',
            name: r.$1,
            artistName: Value(r.$2),
            year: Value(r.$3),
          ),
      ]);

  Future<List<String>> artistNames(String q, {int limit = 20}) async => [
    for (final a in await database.libraryDao.searchArtistsLocal(
      q,
      limit: limit,
    ))
      a.name,
  ];

  Future<List<String>> albumNames(String q, {int limit = 20}) async => [
    for (final a in await database.libraryDao.searchAlbumsLocal(
      q,
      limit: limit,
    ))
      a.name,
  ];

  test('folds accents in both directions', () async {
    await artists(['Beyoncé', 'Édith Piaf', 'Other']);
    await albums([('Beyoncé', 'Beyoncé', 2013), ('Lemonade', 'Beyoncé', 2016)]);
    expect(await artistNames('beyonce'), ['Beyoncé']);
    expect(await artistNames('Beyoncé'), ['Beyoncé']);
    expect(await artistNames('edith'), ['Édith Piaf']);
    expect(await artistNames('ÉDITH'), ['Édith Piaf']);
    expect(await albumNames('beyonce'), ['Beyoncé', 'Lemonade']);
  });

  test('percent and underscore are literals', () async {
    await artists(['100% Pure', 'Plain', 'a_b', 'axb']);
    await albums([('100% Pure', null, 2000), ('Plain', null, 2001)]);
    expect(await artistNames('100%'), ['100% Pure']);
    expect(await artistNames('%'), ['100% Pure']);
    expect(await artistNames('a_b'), ['a_b']);
    expect(await artistNames('_'), ['a_b']);
    expect(await albumNames('%'), ['100% Pure']);
  });

  test('ranks before limiting', () async {
    // 30 artists containing "the" sort before "The" is not guaranteed, so
    // name them so that the exact match is alphabetically last.
    await artists([for (var i = 0; i < 30; i++) 'A the $i', 'The', 'The Who']);
    final top = await artistNames('the');
    expect(top, hasLength(20));
    expect(top.take(2), ['The', 'The Who']);

    await albums([
      for (var i = 0; i < 30; i++) ('Best of Love $i', null, 2020),
      ('Love', null, 1970),
    ]);
    expect((await albumNames('love')).first, 'Love');
  });

  test('album name matches rank ahead of artist name matches', () async {
    await albums([('Zed', 'Queen', 2020), ('Queen', 'Someone', 1990)]);
    expect(await albumNames('queen'), ['Queen', 'Zed']);
  });

  test('a query that folds to nothing returns no rows', () async {
    await artists(['Alpha', 'Beta']);
    await albums([('Gamma', 'Alpha', 2000)]);
    expect(await artistNames(''), isEmpty);
    expect(await artistNames('   '), isEmpty);
    expect(await albumNames(''), isEmpty);
  });

  test(
    'navis_fold exists on test connections and folds, NULL stays NULL',
    () async {
      final row = await database
          .customSelect(
            "SELECT navis_fold('Édith ÉCOLE') AS a, navis_fold(NULL) AS b",
          )
          .getSingle();
      expect(row.read<String>('a'), 'edith ecole');
      expect(row.data['b'], isNull);
    },
  );

  group('initials', () {
    Future<List<String>> withInitials(String q, {int limit = 20}) async => [
      for (final a in await database.libraryDao.searchArtistsLocal(
        q,
        limit: limit,
        includeInitials: true,
      ))
        a.name,
    ];

    test('albums and songs of initials-matched artists come along', () async {
      await artists(['Red Hot Chili Peppers', 'Other Band Name']);
      const rhcpId = 'a0-Red Hot Chili Peppers';
      await database.libraryDao.upsertAlbums([
        AlbumsTableCompanion.insert(
          id: 'al1',
          name: 'Californication',
          artistId: Value(rhcpId),
          artistName: const Value('Red Hot Chili Peppers'),
        ),
        AlbumsTableCompanion.insert(
          id: 'al2',
          name: 'Elsewhere',
          artistId: const Value('a1-Other Band Name'),
          artistName: const Value('Other Band Name'),
        ),
      ]);
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(
          id: 's1',
          title: 'Snow',
          artistId: Value(rhcpId),
          artistName: const Value('Red Hot Chili Peppers'),
        ),
        SongsTableCompanion.insert(
          id: 's2',
          title: 'Elsewhere Song',
          artistId: const Value('a1-Other Band Name'),
          artistName: const Value('Other Band Name'),
        ),
      ]);
      final dao = database.libraryDao;
      expect(
        [
          for (final a in await dao.searchAlbumsLocal(
            'rhcp',
            initialsArtistIds: [rhcpId],
          ))
            a.id,
        ],
        ['al1'],
      );
      expect(
        [
          for (final s in await dao.searchSongsLocal(
            'rhcp',
            initialsArtistIds: [rhcpId],
          ))
            s.id,
        ],
        ['s1'],
      );
      // Off without artist ids.
      expect(await dao.searchAlbumsLocal('rhcp'), isEmpty);
      // (Songs also match fuzzily on the artist name; no duplicates.)
      expect(
        [
          for (final s in await dao.searchSongsLocal(
            'rhcp',
            initialsArtistIds: [rhcpId],
          ))
            s.id,
        ].toSet().length,
        1,
      );
    });

    test('initials songs: most played first, total within the limit', () async {
      await artists(['Red Hot Chili Peppers']);
      const rhcpId = 'a0-Red Hot Chili Peppers';
      await database.libraryDao.upsertSongs([
        for (var i = 0; i < 12; i++)
          SongsTableCompanion.insert(
            id: 's$i',
            title: 'Song ${String.fromCharCode(97 + i)}',
            artistId: const Value(rhcpId),
            artistName: const Value('Red Hot Chili Peppers'),
            playCount: Value(i == 11 ? 500 : null),
          ),
      ]);
      final rows = await database.libraryDao.searchSongsLocal(
        'rhcp',
        limit: 4,
        initialsArtistIds: [rhcpId],
      );
      expect(rows.length, lessThanOrEqualTo(4));
      expect([for (final r in rows) r.id], contains('s11'));
    });

    test('a cut name match that is a top initials song is kept', () async {
      await artists(['Red Hot Chili Peppers', 'Other Band Name']);
      const rhcpId = 'a0-Red Hot Chili Peppers';
      await database.libraryDao.upsertSongs([
        for (var i = 0; i < 6; i++)
          SongsTableCompanion.insert(
            id: 'n$i',
            title: 'rhcp song $i',
            artistId: const Value('a1-Other Band Name'),
            artistName: const Value('Other Band Name'),
          ),
        for (var i = 0; i < 6; i++)
          SongsTableCompanion.insert(
            id: 'y$i',
            title: 'Track $i',
            artistId: const Value(rhcpId),
            artistName: const Value('Red Hot Chili Peppers'),
            playCount: Value(100 - i),
          ),
      ]);
      final ids = [
        for (final s in await database.libraryDao.searchSongsLocal(
          'rhcp',
          limit: 7,
          initialsArtistIds: [rhcpId],
        ))
          s.id,
      ];
      expect(ids.length, 7);
      expect(ids.toSet().length, 7);
      expect(ids, contains('y0'));
    });

    test('initials songs skip unsearchable provisional rows', () async {
      await artists(['Red Hot Chili Peppers']);
      const rhcpId = 'a0-Red Hot Chili Peppers';
      // upsertSongs stores server rows as non-provisional: insert directly.
      await database
          .into(database.songsTable)
          .insert(
            SongsTableCompanion.insert(
              id: 'prov',
              title: 'Ghost',
              artistId: const Value(rhcpId),
              artistName: const Value('Red Hot Chili Peppers'),
              isProvisional: const Value(true),
              catalogAvailability: const Value('pendingRebuild'),
            ),
          );
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(
          id: 'real',
          title: 'Snow',
          artistId: const Value(rhcpId),
          artistName: const Value('Red Hot Chili Peppers'),
        ),
      ]);
      final ids = [
        for (final s in await database.libraryDao.searchSongsLocal(
          'rhcp',
          initialsArtistIds: [rhcpId],
        ))
          s.id,
      ];
      expect(ids, isNot(contains('prov')));
      expect(ids, contains('real'));
    });

    test('finds an artist by its initials, below name matches', () async {
      await artists([
        'Cigarettes After Sex',
        'Cascada',
        'Cas',
        'Other Band Name',
        'Red Hot Chili Peppers',
        "Guns N' Roses",
      ]);
      expect(await withInitials('cas'), [
        'Cas',
        'Cascada',
        'Cigarettes After Sex',
      ]);
      expect(await withInitials('RHCP'), ['Red Hot Chili Peppers']);
      expect(await withInitials('gnr'), ["Guns N' Roses"]);
    });

    test('off by default and under three characters', () async {
      await artists(['Cigarettes After Sex', 'Alice Cooper']);
      expect(await artistNames('cas'), isEmpty);
      expect(await withInitials('ac'), isEmpty);
    });

    test('initials survive a full name-match limit', () async {
      await artists([
        for (var i = 0; i < 30; i++) 'Cas $i',
        'Cigarettes After Sex',
      ]);
      expect(
        await withInitials('cas', limit: 5),
        contains('Cigarettes After Sex'),
      );
    });

    test('no duplicate when the name also matches', () async {
      await artists(['Cas Ann Sam']);
      expect(await withInitials('cas'), ['Cas Ann Sam']);
    });

    test('non-Latin names do not crash or match', () async {
      await artists(['أم كلثوم', '東京 事変 好き', 'Plain']);
      expect(await withInitials('abc'), isEmpty);
      expect(await withInitials('東京事'), isEmpty);
    });

    test('a common short word gives no false top result', () async {
      await artists([
        'The Who',
        'Tom Hanks Orchestra',
        'Alice Lee Lane',
        'Nine Elf Workers',
        'Yellow Orange Umbrella',
        'Ann Nora Dee',
      ]);
      expect((await withInitials('the')).first, 'The Who');
      expect(await withInitials('and'), isEmpty);
      for (final q in ['all', 'new', 'you', 'the']) {
        // Only real name matches; no initials guess ("Tom Hanks Orchestra").
        expect(await withInitials(q), isNot(contains('Tom Hanks Orchestra')));
      }
      expect(await withInitials('all'), isNot(contains('Alice Lee Lane')));
      expect(await withInitials('new'), isNot(contains('Nine Elf Workers')));
      expect(
        await withInitials('you'),
        isNot(contains('Yellow Orange Umbrella')),
      );
    });

    test('fan abbreviations with the, and, apostrophes, digits', () async {
      await artists([
        'Rage Against the Machine',
        'Of Monsters and Men',
        "Sam's Town Band",
        '5 Seconds of Summer',
        'Twenty One Pilots',
      ]);
      expect(await withInitials('ratm'), ['Rage Against the Machine']);
      expect(await withInitials('omam'), ['Of Monsters and Men']);
      expect(await withInitials('omm'), ['Of Monsters and Men']);
      expect(await withInitials('stb'), ["Sam's Town Band"]);
      expect(await withInitials('5sos'), ['5 Seconds of Summer']);
      expect(await withInitials('top'), ['Twenty One Pilots']);
    });

    test('names starting with punctuation or an article match', () async {
      await artists([
        '(G)I-DLE Group',
        'The Red Hot Chili Peppers',
        'Jay-Z Big',
      ]);
      expect(await withInitials('gidg'), ['(G)I-DLE Group']);
      expect(await withInitials('rhcp'), ['The Red Hot Chili Peppers']);
      expect(await withInitials('jzb'), ['Jay-Z Big']);
    });
  });
}
