import 'package:navis/src/api/music_source.dart';
import 'package:navis/src/api/subsonic_error.dart';

/// A [MusicSource] that can do nothing: a test overrides the calls it needs,
/// and every other one, including members added later, throws
/// [SourceUnsupportedException].
class FakeMusicSource implements MusicSource {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw const SourceUnsupportedException();
}
