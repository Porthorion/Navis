import 'package:navis/src/database/navis_database.dart';

bool shouldQueueLikedPlayback({
  required bool albumQueueEnabled,
  required bool likedQueueEnabled,
  required int eligibleSongCount,
}) => albumQueueEnabled && likedQueueEnabled && eligibleSongCount > 1;

List<SongsTableData> filterLikedPlaybackToDownloads(
  List<SongsTableData> songs,
  Set<String> downloadedSongIds,
) => List<SongsTableData>.unmodifiable(
  songs.where((song) => downloadedSongIds.contains(song.id)),
);
