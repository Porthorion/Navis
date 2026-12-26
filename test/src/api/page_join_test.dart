import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/page_join.dart';
import 'package:navis/src/api/subsonic_error.dart';

void main() {
  final offsets = <int>[];
  setUp(offsets.clear);

  /// Joins what [page] answers for each offset, in pages of three.
  Future<List<String>> join(List<String> Function(int offset) page) =>
      joinPages<String>(
        (size, offset) async {
          expect(size, 3);
          offsets.add(offset);
          return page(offset);
        },
        (item) => item,
        3,
      );

  List<String> slice(String all, int offset) =>
      all.split('').skip(offset).take(3).toList();

  test('ends on an empty page', () async {
    expect(await join((o) => slice('abcde', o)), 'abcde'.split(''));
    expect(offsets, [0, 3, 5]);
    expect(await join((_) => const []), isEmpty);
  });

  test('a server that gives smaller pages does not cut the list', () async {
    expect(
      await join((o) => slice('abcdefg', o).take(2).toList()),
      'abcdefg'.split(''),
    );
    expect(offsets, [0, 2, 4, 6, 7]);
  });

  test('asks once more after exactly one full page', () async {
    expect(await join((o) => slice('abc', o)), 'abc'.split(''));
    expect(offsets, [0, 3]);
  });

  test('drops repeats and counts them in the offset', () async {
    const pages = {0: 'abc', 3: 'cdd', 6: 'e', 7: ''};
    expect(await join((o) => pages[o]!.split('')), 'abcde'.split(''));
    expect(offsets, [0, 3, 6, 7]);
  });

  test('a server that ignores the offset fails the list', () async {
    await expectLater(
      join((_) => 'abc'.split('')),
      throwsA(isA<SubsonicIncompleteResponseException>()),
    );
    expect(offsets, [0, 3]);
  });

  test('an item without an id fails the list', () async {
    await expectLater(
      join((o) => o == 0 ? ['a', ' '] : const []),
      throwsA(isA<SubsonicIncompleteResponseException>()),
    );
  });

  test('takes a server without a cap', () async {
    expect(
      await join((o) => o == 0 ? 'abcde'.split('') : const []),
      'abcde'.split(''),
    );
    expect(offsets, [0, 5]);
  });

  test('a cancel between pages gives no partial list', () async {
    final token = CancelToken();
    await expectLater(
      join((o) {
        if (token.isCancelled) throw token.cancelError!;
        token.cancel();
        return slice('abcdefgh', o);
      }),
      throwsA(isA<DioException>()),
    );
    expect(offsets, [0, 3]);
  });

  test('a failed page fails the whole list', () async {
    await expectLater(
      join((o) => o == 6 ? throw StateError('page 3') : slice('abcdefgh', o)),
      throwsStateError,
    );
    expect(offsets, [0, 3, 6]);
  });
}
