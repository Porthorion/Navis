import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/utils/search_text.dart';

void main() {
  test('initials of ordinary names', () {
    expect(artistInitials('Cigarettes After Sex'), {'cas'});
    expect(artistInitials('Red Hot Chili Peppers'), {'rhcp'});
    expect(artistInitials('Édith Piaf Quartet'), {'epq'});
  });

  test('a leading the is skipped, a mid-name the counts', () {
    expect(artistInitials('The Red Hot Chili Peppers'), {'rhcp'});
    expect(artistInitials('Rage Against the Machine'), {'ratm'});
    expect(artistInitials('Bring Me the Horizon'), {'bmth'});
    expect(artistInitials('Panic! at the Disco'), {'patd'});
  });

  test('and and & are optional', () {
    expect(artistInitials('Of Monsters and Men'), {'omam', 'omm'});
    expect(artistInitials('Simon & Garfunkel Duo'), {'sagd', 'sgd'});
    expect(artistInitials('Simon and Garfunkel Duo'), {'sagd', 'sgd'});
  });

  test('apostrophes join, other punctuation separates', () {
    expect(artistInitials("Guns N' Roses"), {'gnr'});
    expect(artistInitials("Sam's Town Band"), {'stb'});
    expect(artistInitials('Sam\u2019s Town Band'), {'stb'});
    expect(artistInitials('Jay-Z Big Pimp'), {'jzbp'});
    expect(artistInitials('A.B.C. Choir Boys'), {'abccb'});
    expect(artistInitials('(G)I-DLE Group'), {'gidg'});
  });

  test('digits count as initials', () {
    expect(artistInitials('5 Seconds of Summer'), {'5sos'});
    expect(artistInitials('Twenty One Pilots'), {'top'});
  });

  test('single-word and non-Latin names have no initials', () {
    expect(artistInitials('Adele'), isEmpty);
    expect(artistInitials('The Who'), isEmpty);
    expect(artistInitials(''), isEmpty);
    expect(artistInitials('أم كلثوم'), isEmpty);
    expect(artistInitials('東京 事変'), isEmpty);
    expect(artistInitials('Björk 東京'), isEmpty);
  });

  test('initials query: single word, 3+ characters, not a common word', () {
    expect(initialsQuery('CAS'), 'cas');
    expect(initialsQuery(' rhcp '), 'rhcp');
    expect(initialsQuery('top'), 'top');
    expect(initialsQuery('ca'), isNull);
    expect(initialsQuery('red hot'), isNull);
    for (final word in ['the', 'and', 'all', 'new', 'you']) {
      expect(initialsQuery(word), isNull, reason: word);
    }
    expect(initialsQuery('東京事'), isNull);
    expect(initialsQuery('c-a-s'), isNull);
  });
}
