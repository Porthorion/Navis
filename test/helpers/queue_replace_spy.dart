import 'package:flutter/foundation.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';

/// Records the last queue replacement, whichever replace method a screen
/// uses, so Album Queue tests can assert the queued ids and start index.
@visibleForTesting
class QueueReplaceSpy extends QueueController {
  List<String>? lastReplaceIds;
  int? lastStartIndex;
  bool? lastExpandMatchFlows;

  @override
  List<String> build() => const <String>[];

  void _record(List<String> ids, int startIndex, bool expandMatchFlows) {
    lastExpandMatchFlows = expandMatchFlows;
    lastReplaceIds = List<String>.unmodifiable(ids);
    lastStartIndex = startIndex;
    state = lastReplaceIds!;
  }

  @override
  Future<void> replace(
    List<String> ids, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    bool notifyMixSessionReset = true,
    List<String>? originalOrder,
  }) async => _record(ids, startIndex, expandMatchFlows);

  @override
  Future<void> replaceWithTableData(
    List<SongsTableData> songs, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    bool notifyMixSessionReset = true,
    List<String>? originalOrder,
  }) async =>
      _record(songs.map((s) => s.id).toList(), startIndex, expandMatchFlows);

  @override
  Future<void> replaceWithSongs(
    List<Song> songs, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    bool notifyMixSessionReset = true,
    List<String>? originalOrder,
  }) async {
    ref.read(regularQueueReplacementEpochProvider.notifier).bump();
    _record(songs.map((s) => s.id).toList(), startIndex, expandMatchFlows);
  }
}
