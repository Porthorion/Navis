import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';

bool _allowed({
  String type = 'normal',
  LoopMode loop = LoopMode.off,
  int fadeSec = 5,
  int durationSec = 200,
  String? cur,
  String? next,
  int offsetSec = 0,
}) => crossfadePairAllowed(
  fade: Duration(seconds: fadeSec),
  type: type,
  loopMode: loop,
  currentDuration: Duration(seconds: durationSec),
  currentAlbumId: cur,
  nextAlbumId: next,
  nextOffset: Duration(seconds: offsetSec),
);

void main() {
  group('crossfadePairAllowed', () {
    test('plain pair is allowed in normal and smart', () {
      expect(_allowed(), isTrue);
      expect(_allowed(type: 'smart', cur: 'a', next: 'b'), isTrue);
    });

    test('current track must be at least 2x the fade', () {
      expect(_allowed(durationSec: 9), isFalse);
      expect(_allowed(durationSec: 10), isTrue);
      expect(_allowed(fadeSec: 12, durationSec: 23), isFalse);
      expect(_allowed(fadeSec: 12, durationSec: 24), isTrue);
    });

    test('smart skips same-album neighbours only when both ids are known', () {
      expect(_allowed(type: 'smart', cur: 'a', next: 'a'), isFalse);
      expect(_allowed(type: 'smart', cur: null, next: 'a'), isTrue);
      expect(_allowed(type: 'smart', cur: 'a', next: null), isTrue);
      expect(_allowed(type: 'smart', cur: null, next: null), isTrue);
      expect(_allowed(cur: 'a', next: 'a'), isTrue); // normal ignores albums
    });

    test('repeat-one overlaps in normal mode only', () {
      expect(_allowed(loop: LoopMode.one), isTrue);
      expect(_allowed(loop: LoopMode.one, type: 'smart'), isFalse);
      expect(_allowed(loop: LoopMode.all, type: 'smart'), isTrue);
    });

    test('a next track left as an offset stream is not faded into', () {
      expect(_allowed(offsetSec: 1), isFalse);
      expect(_allowed(offsetSec: 0), isTrue);
    });
  });
}
