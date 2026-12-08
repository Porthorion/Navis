import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/empty_state.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/features/casting/presentation/cast_status_line.dart';
import 'package:navis/src/features/player/presentation/queue_current_row_centering.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/queue_track_row.dart';
import 'package:navis/src/features/player/presentation/queue_unavailable_tracks.dart';
import 'package:navis/src/features/playlists/presentation/create_playlist_dialog.dart';
import 'package:navis/src/providers/app_providers.dart'
    show playerStateProvider;
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';
import 'package:navis/src/routing/desktop_layout.dart'
    show resolveAdaptiveContextFor;

class QueueScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final queueIds = ref.watch(queueProvider);
    final retained = ref.watch(retainedArtistQueueProvider);
    final playback = ref.watch(playerStateProvider);
    final playingIndex = queuePlayingIndex(playback, queueIds);
    // Same guard as QueueSheet: the logical queue is still being replaced.
    final actionsDisabled = queueActionsDisabled(playback);

    return Scaffold(
      appBar: AppBar(
        title: CastTitleWithStatus(title: l10n.queueTitle),
        actions: [
          IconButton(
            icon: const Icon(Icons.playlist_add),
            tooltip: l10n.queueSaveAsPlaylist,
            onPressed: queueIds.isEmpty
                ? null
                : () =>
                      showCreatePlaylistDialog(context, ref, songIds: queueIds),
          ),
          IconButton(
            icon: const Icon(Icons.clear_all),
            tooltip: l10n.queueClearAction,
            onPressed: queueIds.isEmpty
                ? null
                : () => confirmAndClearQueue(context, ref),
          ),
        ],
      ),
      body: queueIds.isEmpty && retained.isEmpty
          ? EmptyState(
              title: l10n.queueEmptyTitle,
              subtitle: l10n.queueEmptySubtitle,
              icon: Icons.queue_music_outlined,
            )
          : QueueCurrentRowCentering(
              currentIndex: queueCurrentIndex(playback, queueIds),
              child: DockInsetBuilder(
                builder: (context, dockInset) => ReorderableListView.builder(
                  footer: const QueueUnavailableTracks(),
                  padding:
                      const EdgeInsets.only(bottom: 80) +
                      EdgeInsets.only(bottom: dockInset),
                  itemCount: queueIds.length,
                  // The row draws its own handle on desktop; phones keep long-press drag.
                  buildDefaultDragHandles: !resolveAdaptiveContextFor(context)
                      .desktopRuntime,
                  onReorderStart: (_) =>
                      NavisHaptics.dragStart(HapticCategory.listsAndMenus),
                  onReorderEnd: (_) =>
                      NavisHaptics.dragEnd(HapticCategory.listsAndMenus),
                  onReorderItem: (oldIndex, newIndex) async {
                    if (actionsDisabled) return;
                    await reorderQueueItem(ref, oldIndex, newIndex);
                  },
                  itemBuilder: (context, index) {
                    return QueueTrackRow(
                      key: queueRowKey(queueIds, index),
                      songId: queueIds[index],
                      index: index,
                      indicatorState: queueRowIndicatorState(
                        playback,
                        queueIds,
                        index,
                        playingIndex,
                      ),
                      actionsDisabled: actionsDisabled,
                      onRemove: () => actionsDisabled
                          ? Future.value(false)
                          : removeQueueRowWithUndo(
                              context,
                              ref,
                              index,
                              queueIds[index],
                            ),
                      onTap: () async {
                        if (actionsDisabled) return;
                        await ref
                            .read(queueProvider.notifier)
                            .playFromIndex(index);
                      },
                    );
                  },
                ),
              ),
            ),
    );
  }
}
