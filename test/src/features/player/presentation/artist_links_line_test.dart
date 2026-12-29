import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/src/features/player/presentation/artist_links_line.dart';

final _names = <String>[for (var i = 0; i < 24; i++) 'Name $i'];

void main() {
  group('fitArtistNames', () {
    // 10 per character; the separator is 30.
    ({List<int> perLine, int hidden}) fit(
      List<String> names,
      double width, [
      int lines = 1,
    ]) => fitArtistNames(
      names,
      measure: (s) => s.length * 10,
      maxWidth: width,
      maxLines: lines,
    );

    void expectFit(
      ({List<int> perLine, int hidden}) got,
      List<int> perLine,
      int hidden,
    ) {
      expect(got.perLine, perLine);
      expect(got.hidden, hidden);
    }

    test('all names when they fit', () {
      expectFit(fit(['Alpha', 'Gamma', 'Delta'], 210), [3], 0);
    });

    test('a second line before "+N"', () {
      final names = ['Alpha', 'Gamma', 'Delta'];
      expectFit(fit(names, 170), [1], 2);
      expectFit(fit(names, 170, 2), [2, 1], 0);
    });

    test('24 names fill the lines and count the rest', () {
      final many = fit(_names, 400, 2);
      expect(many.perLine, hasLength(2));
      expect(many.hidden, greaterThan(0));
      expect(many.perLine.fold(0, (a, b) => a + b) + many.hidden, 24);
    });

    test('a short name counts only its own width', () {
      expect(fit(['a', 'b'], 50).hidden, 0);
      expect(fit(['a', 'b'], 49).hidden, 1);
    });

    test('an overlong first name still shows, with the rest counted', () {
      expectFit(fit(['x' * 80, 'Beta', 'Gamma'], 200), [1], 2);
    });
  });

  testWidgets('a name, its separator and "+N" are tapped; no id, no tap', (
    tester,
  ) async {
    final tapped = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Center(
          child: SizedBox(
            // The test font draws every character 10 wide.
            width: 180,
            child: ArtistLinksLine(
              artists: const <ArtistRef>[
                ArtistRef(id: 'a', name: 'Ann'),
                ArtistRef(id: '', name: 'Bo'),
                ArtistRef(id: 'c', name: 'Christopher'),
              ],
              style: const TextStyle(fontSize: 10),
              onArtistTap: (artist) => tapped.add(artist.name),
              onMore: () => tapped.add('+'),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Christopher'), findsNothing);

    await tester.tap(find.text('Ann'));
    await tester.tap(find.text(' \u2022 ').first);
    await tester.tap(find.text('Bo'), warnIfMissed: false);
    await tester.tap(find.text('+1'));

    expect(tapped, <String>['Ann', 'Ann', '+']);
  });
}
