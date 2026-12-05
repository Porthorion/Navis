import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _dir = 'lib/src/features/player/data';

void main() {
  test('handler disables automatic interruptions on every native deck', () {
    final source = File('$_dir/navis_audio_handler.dart').readAsStringSync();
    final builder = source.substring(
      source.indexOf('  static LocalNavisPlayer buildBaseAudioPlayer('),
      source.indexOf('  Future<void> _initialize()'),
    );
    expect(builder, contains('handleInterruptions: false'));
    expect(RegExp(r'\bAudioPlayer\(').allMatches(source), isEmpty);
    // `LocalNavisPlayer()` with empty parens is a debug-fault type pattern.
    expect(
      RegExp(r'\bLocalNavisPlayer\((?!\))').allMatches(source),
      hasLength(1),
    );
  });

  test('the handler never downcasts a deck to just_audio AudioPlayer', () {
    final files = [
      for (final f in Directory(_dir).listSync().whereType<File>())
        if (RegExp(r'navis_audio_handler[\w]*\.dart$').hasMatch(f.path) ||
            f.path.endsWith('radio_metadata_service.dart'))
          f,
    ];
    expect(files.length, greaterThan(10));
    final offenders = <String>[];
    for (final file in files) {
      // `///` and `//` comments may still name the type.
      final code = file
          .readAsStringSync()
          .split('\n')
          .map((line) => line.replaceFirst(RegExp(r'//.*'), ''))
          .join('\n');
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
