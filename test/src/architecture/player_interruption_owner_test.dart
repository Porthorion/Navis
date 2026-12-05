import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _dir = 'lib/src/features/player/data';
const _library = 'navis_audio_handler.dart';

/// The handler library: the main file plus every `part of` it.
List<File> _handlerFiles() => [
  for (final f in Directory(_dir).listSync().whereType<File>())
    if (f.path.endsWith('/$_library') ||
        f.readAsStringSync().contains("part of '$_library'"))
      f,
];

/// Source with `//` comments removed (`///` too), which may still name types.
String _code(File file) => file
    .readAsStringSync()
    .split('\n')
    .map((line) => line.replaceFirst(RegExp(r'//.*'), ''))
    .join('\n');

void main() {
  test('handler disables automatic interruptions on every native deck', () {
    final source = File('$_dir/$_library').readAsStringSync();
    final builder = source.substring(
      source.indexOf('  static LocalNavisPlayer buildBaseAudioPlayer('),
      source.indexOf('  Future<void> _initialize()'),
    );
    expect(builder, contains('handleInterruptions: false'));
    expect(RegExp(r'\bAudioPlayer\(').allMatches(source), isEmpty);
    // Any `LocalNavisPlayer(` in the handler library is a construction, even
    // with no arguments (interruptions default on), except the debug type
    // patterns `case LocalNavisPlayer(` and `LocalNavisPlayer() =>`.
    final constructions = <String>[];
    for (final file in _handlerFiles()) {
      final code = _code(file);
      for (final m in RegExp(r'\bLocalNavisPlayer\(').allMatches(code)) {
        final isPattern =
            RegExp(r'\bcase\s+$').hasMatch(code.substring(0, m.start)) ||
            RegExp(r'^\)\s*=>').hasMatch(code.substring(m.end));
        if (!isPattern) constructions.add(file.path);
      }
    }
    expect(constructions, ['$_dir/$_library']);
    expect(builder, contains('LocalNavisPlayer('));
  });

  test('the handler never downcasts a deck to just_audio AudioPlayer', () {
    final files = [
      ..._handlerFiles(),
      File('$_dir/radio_metadata_service.dart'),
    ];
    expect(files.length, greaterThan(10));
    final offenders = <String>[];
    for (final file in files) {
      final code = _code(file);
      for (final m in RegExp(r'\bAudioPlayer\b').allMatches(code)) {
        offenders.add(
          '${file.path}: ...${code.substring(m.start, m.end + 12)}',
        );
      }
    }
    expect(
      offenders,
      isEmpty,
      reason: 'use NavisPlayer; debug faults match LocalNavisPlayer',
    );
  });
}
