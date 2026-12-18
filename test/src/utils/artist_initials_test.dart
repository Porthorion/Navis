import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/utils/search_text.dart';

void main() {
  test('initials of ordinary names', () {
    expect(artistInitials('Cigarettes After Sex'), 'cas');
    expect(artistInitials('Red Hot Chili Peppers'), 'rhcp');
    expect(artistInitials('Édith Piaf Quartet'), 'epq');
  });

  test('articles, and, & and N\' are handled', () {
    expect(artistInitials('The Red Hot Chili Peppers'), 'rhcp');
    expect(artistInitials("Guns N' Roses"), 'gnr');
    expect(artistInitials('Simon & Garfunkel Duo'), 'sgd');
    expect(artistInitials('Simon and Garfunkel Duo'), 'sgd');
    expect(artistInitials('Jay-Z Big Pimp'), 'jzbp');
    expect(artistInitials('A.B.C. Choir Boys'), 'abccb');
  });

  test('single-word and non-Latin names have no initials', () {
    expect(artistInitials('Adele'), '');
    expect(artistInitials('The Who'), '');
    expect(artistInitials(''), '');
    expect(artistInitials('أم كلثوم'), '');
    expect(artistInitials('東京 事変'), '');
    expect(artistInitials('Björk 東京'), '');
  });

  test('initials query: single word, 3+ characters', () {
    expect(initialsQuery('CAS'), 'cas');
    expect(initialsQuery(' rhcp '), 'rhcp');
    expect(initialsQuery('ca'), isNull);
    expect(initialsQuery('red hot'), isNull);
    expect(initialsQuery('the'), 'the');
    expect(initialsQuery('東京事'), isNull);
    expect(initialsQuery('c-a-s'), isNull);
  });
}
