part of 'app_shell.dart';

class _DesktopLyricsOverlay extends ConsumerWidget {
  const new({
    required this.onClose,
    required this.songTitle,
    required this.songArtist,
  });

  final VoidCallback onClose;
  final String? songTitle;
  final String? songArtist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final colors = Theme.of(context).colorScheme;
    final playback = ref.watch<PlaybackSnapshot>(playerStateProvider);
    final songId = playback.currentSongId;
    final song = songId == null
        ? null
        : ref.watch(songByIdProvider(songId)).asData?.value;
    final mediaArtUrl = ref
        .watch(currentMediaItemProvider)
        .asData
        ?.value
        ?.artUri
        ?.toString();
    final title = (songTitle ?? '').trim().isEmpty
        ? l10n.miniPlayerUnknownTrack
        : songTitle!.trim();
    final artist = (songArtist ?? '').trim().isEmpty
        ? l10n.miniPlayerUnknownArtist
        : songArtist!.trim();

    return NowPlayingBackdrop(
      textAcrossCover: true,
      hasActivePlayback: playback.hasActivePlayback,
      coverArtId: playback.isRadioMode ? null : song?.coverArt,
      coverArtRevision: song?.coverArtRevision ?? 0,
      artUrl: playback.isRadioMode
          ? playback.radioStation?.nowPlayingArtUrl
          : mediaArtUrl,
      child: Column(
        children: <Widget>[
          // ── Header bar ──────────────────────────────────────────────
          // Translucent while the Artwork background shows its cover.
          Builder(
            builder: (context) => DecoratedBox(
              decoration: BoxDecoration(
                color: nowPlayingArtworkPanelFill(context, Colors.transparent),
                border: Border(
                  bottom: BorderSide(
                    color: colors.outlineVariant.withValues(alpha: 0.4),
                  ),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 8, 10),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.lyrics_outlined,
                      color: colors.primary,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      l10n.nowPlayingLyrics,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(width: 16),
                    Container(
                      width: 1,
                      height: 28,
                      color: colors.outlineVariant.withValues(alpha: 0.56),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Semantics(
                        key: const ValueKey<String>(
                          'desktopLyricsTrackContext',
                        ),
                        container: true,
                        label: '$title, $artist',
                        child: ExcludeSemantics(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              MarqueeText(
                                title,
                                passes: 2,
                                style: Theme.of(context).textTheme.labelLarge!,
                              ),
                              const SizedBox(height: 1),
                              Text(
                                artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: MaterialLocalizations.of(context)
                          .closeButtonTooltip,
                      icon: const Icon(Icons.close),
                      onPressed: onClose,
                    ),
                  ],
                ),
              ),
            ),
          ),
          // ── Lyrics content ──────────────────────────────────────────
          Expanded(
            child: songId == null || songId.trim().isEmpty
                ? Center(
                    child: Text(
                      l10n.lyricsNoneAvailable,
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: colors.onSurface.withValues(alpha: 0.6),
                      ),
                    ),
                  )
                : _DesktopLyricsContent(songId: songId),
          ),
        ],
      ),
    );
  }
}

class _DesktopLyricsContent extends ConsumerWidget {
  const new({required this.songId});

  final String songId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final colors = Theme.of(context).colorScheme;
    final lyricsAsync = ref.watch(lyricsProvider(songId));
    final castSeekOk = !ref.watch(
      castFeatureUnavailableProvider(CastFeature.seek),
    );
    final lyrics = lyricsAsync.asData?.value.lyrics;
    // Rebuild on active-line changes only, not on every position tick.
    final position = ref.watch(
      playbackPositionProvider.select(
        (value) => lyricsActiveLinePosition(
          lyrics,
          value.asData?.value ?? ref.read(playerStateProvider).position,
        ),
      ),
    );

    return lyricsAsync.when(
      data: (resolution) => LyricsDisplayWidget(
        lyrics: resolution.lyrics,
        instrumental: resolution.instrumental,
        currentPosition: position,
        onSeek: castSeekOk
            ? (seekPosition) {
                unawaited(ref.read(audioHandlerProvider)?.seek(seekPosition));
              }
            : null,
      ),
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) {
        final message = l10n.lyricsNoneAvailable;
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                message,
                style: Theme.of(context).textTheme.bodyLarge
                    ?.copyWith(color: colors.onSurface.withValues(alpha: 0.6)),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: () => ref.invalidate(lyricsProvider(songId)),
                icon: const Icon(Icons.refresh),
                label: Text(l10n.commonRetry),
              ),
            ],
          ),
        );
      },
    );
  }
}
