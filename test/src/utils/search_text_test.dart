import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/utils/search_text.dart';

void main() {
  group('searchFieldScore', () {
    int? score(String field, String query) =>
        searchFieldScore(field, query, query.split(' '));

    test('ranks exact < prefix < contains < tokens < fuzzy', () {
      final exact = score('volume', 'volume')!;
      final prefix = score('volume level', 'volume')!;
      final contains = score('the volume', 'volume')!;
      final tokens = score('volume the level', 'level volume')!;
      final fuzzy = score('volume', 'vlme')!;
      expect(exact, lessThan(prefix));
      expect(prefix, lessThan(contains));
      expect(contains, lessThan(tokens));
      expect(tokens, lessThan(fuzzy));
    });

    test('a query under 3 characters is never fuzzy', () {
      expect(score('volume', 'vl'), isNull);
      expect(score('volume', 'vlm'), isNotNull);
    });

    test('an empty field or a miss is null', () {
      expect(score('', 'a'), isNull);
      expect(score('volume', 'zzz'), isNull);
    });
  });
}
