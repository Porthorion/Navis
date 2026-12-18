import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';

import '../../../helpers/test_database.dart';

void main() {
  test('initials search over 30k artists stays well under a second', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    await database.libraryDao.upsertArtists([
      for (var i = 0; i < 30000; i++)
        ArtistsTableCompanion.insert(
          id: 'a$i',
          name: "Artist$i Of The Band's Name ${i % 97}",
        ),
      ArtistsTableCompanion.insert(id: 'target', name: 'Zed Yak Xylo'),
    ]);
    final stopwatch = Stopwatch()..start();
    final rows = await database.libraryDao.searchArtistsLocal(
      'zyx',
      includeInitials: true,
    );
    stopwatch.stop();
    // ignore: avoid_print
    print('initials search, 30k artists: ${stopwatch.elapsedMilliseconds} ms');
    expect([for (final r in rows) r.id], ['target']);
    expect(stopwatch.elapsedMilliseconds, lessThan(1000));
  });
}
