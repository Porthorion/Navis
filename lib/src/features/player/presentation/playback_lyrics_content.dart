import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/common_widgets/lyrics_display_widget.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/player/domain/lyrics_resolution.dart';
import 'package:navis/src/features/player/presentation/now_playing_seek_bar.dart';
import 'package:navis/src/providers/app_providers.dart';

/// Lyrics for [songId]: synced or plain lines with tap-to-seek, source and
/// attribution labels, and loading/error states. Shared by the inline, pinned
/// fullscreen, embedded and standalone lyrics surfaces. [maxSize] frames it as
/// a clamped square; leave it null for unframed content.
class PlaybackLyricsContent extends ConsumerStatefulWidget {
  const new({
    super.key,
    required this.songId,
    this.maxSize,
    this.stageStyle,
    this.fadeEdges = false,
    this.scrub,
  });

  final String songId;
  final double? maxSize;

  /// The desktop stage's lyrics look (see [LyricsStageStyle]).
  final LyricsStageStyle? stageStyle;

  /// Fades the top and bottom edges (LY1 inline lyrics band).
  final bool fadeEdges;

  /// The seek drag in flight: the lyrics follow its target, and stay there
  /// until the seek it ends in has landed.
  final ValueListenable<NowPlayingScrub?>? scrub;

  @override
  ConsumerState<PlaybackLyricsContent> createState() =>
      _PlaybackLyricsContentState();
}

/// How long after a seek lands the lyrics wait for playback to report the
/// target's line. After it the next position wins; with none (paused), the
/// target stays rather than a stale line coming back.
const _kScrubHoldCap = Duration(seconds: 1);

class _PlaybackLyricsContentState extends ConsumerState<PlaybackLyricsContent> {
  /// The position shown instead of playback: the drag's target, then the seek
  /// in flight. Null follows playback.
  Duration? _target;
  bool _dragging = false;
  bool _seekSeen = false;
  bool _capExpired = false;
  Timer? _holdCap;

  @override
  void initState() {
    super.initState();
    widget.scrub?.addListener(_onScrub);
    _target = widget.scrub?.value?.target;
    _dragging = _target != null;
    ref
      ..listenManual(
        playerStateProvider.select((s) => s.pendingSeekPosition),
        (_, next) => _onPendingSeek(next),
      )
      ..listenManual(
        playbackPositionProvider,
        (_, next) => _onPosition(next.asData?.value),
      );
  }

  @override
  void didUpdateWidget(PlaybackLyricsContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrub != widget.scrub) {
      oldWidget.scrub?.removeListener(_onScrub);
      widget.scrub?.addListener(_onScrub);
    }
    if (oldWidget.songId != widget.songId) {
      _holdCap?.cancel();
      _target = widget.scrub?.value?.target;
      _dragging = _target != null;
    }
  }

  @override
  void dispose() {
    widget.scrub?.removeListener(_onScrub);
    _holdCap?.cancel();
    super.dispose();
  }

  Duration _lineAt(Duration position) => lyricsActiveLinePosition(
    ref.read(lyricsProvider(widget.songId)).asData?.value.lyrics,
    position,
  );

  void _onScrub() {
    final target = widget.scrub!.value?.target;
    if (target != null) {
      _holdCap?.cancel();
      _seekSeen = _capExpired = false;
      final changed = !_dragging || _lineAt(target) != _lineAt(_target!);
      _dragging = true;
      _target = target;
      // Per line, not per drag tick.
      if (changed) setState(() {});
      return;
    }
    setState(() => _dragging = false);
    // A release starts its seek right after clearing the drag; with none by
    // the next frame, the drag was dropped.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _dragging || _seekSeen) return;
      // A seek to the target already in flight changes nothing to listen to.
      final pending = ref.read(playerStateProvider).pendingSeekPosition;
      pending == null ? _endHold() : _onPendingSeek(pending);
    });
  }

  void _onPendingSeek(Duration? pending) {
    if (_target == null || _dragging) return;
    _holdCap?.cancel();
    _capExpired = false;
    if (pending != null) {
      // Also a newer seek made during the hold.
      _seekSeen = true;
      setState(() => _target = pending);
    } else if (_seekSeen) {
      _holdCap = Timer(_kScrubHoldCap, () => _capExpired = true);
    }
  }

  void _onPosition(Duration? position) {
    final target = _target;
    if (target == null || position == null || _dragging || !_seekSeen) return;
    if (ref.read(playerStateProvider).pendingSeekPosition != null) return;
    if (_capExpired || _lineAt(position) == _lineAt(target)) _endHold();
  }

  void _endHold() {
    _holdCap?.cancel();
    if (_target != null && mounted) setState(() => _target = null);
  }

  @override
  Widget build(BuildContext context) {
    final songId = widget.songId;
    final maxSize = widget.maxSize;
    final l10n = AppLocalizations.of(context)!;
    final lyricsAsync = ref.watch(lyricsProvider(songId));
    final castSeekOk = !ref.watch(
      castFeatureUnavailableProvider(CastFeature.seek),
    );
    final lyrics = lyricsAsync.asData?.value.lyrics;
    // Rebuild on active-line changes only, not on every position tick.
    final played = ref.watch(
      playbackPositionProvider.select(
        (value) => lyricsActiveLinePosition(
          lyrics,
          value.asData?.value ?? ref.read(playerStateProvider).position,
        ),
      ),
    );
    final follow = ref.watch(
      appSettingsProvider.select(
        (s) => s.asData?.value.lyricFollowSeeking ?? true,
      ),
    );
    final target = follow ? _target : null;
    final position = target == null
        ? played
        : lyricsActiveLinePosition(lyrics, target);

    Widget buildContent(LyricsResolution resolution) {
      return LyricsDisplayWidget(
        lyrics: resolution.lyrics,
        instrumental: resolution.instrumental,
        stageStyle: widget.stageStyle,
        fadeEdges: widget.fadeEdges,
        currentPosition: position,
        scrubbing: follow && _dragging,
        sourceLabel: _showExternalLyricsMeta(resolution)
            ? _lyricsSourceLabel(context, resolution.source)
            : null,
        attribution: _showExternalLyricsMeta(resolution)
            ? l10n.lyricsAttributionLrclib
            : null,
        // A receiver that cannot seek leaves the lines as plain text.
        onSeek: castSeekOk
            ? (seekPosition) {
                final handler = ref.read(audioHandlerProvider);
                unawaited(handler?.seek(seekPosition));
              }
            : null,
      );
    }

    Widget withOptionalSquareFrame(Widget child) {
      final size = maxSize;
      if (size == null) {
        return child;
      }
      final framedSize = size.clamp(180.0, 680.0);
      return SizedBox(width: framedSize, height: framedSize, child: child);
    }

    return lyricsAsync.when(
      data: (resolution) => withOptionalSquareFrame(buildContent(resolution)),
      loading: () => withOptionalSquareFrame(
        const Center(child: CircularProgressIndicator()),
      ),
      error: (error, _) {
        final l10n = AppLocalizations.of(context)!;
        final String message;
        final VoidCallback? onRetry;

        if (error is LyricsUnsupportedException) {
          message = l10n.lyricsUnsupported;
          onRetry = null;
        } else if (error is LyricsNetworkException) {
          message = l10n.lyricsError;
          onRetry = () => ref.invalidate(lyricsProvider(songId));
        } else {
          message = l10n.lyricsNoneAvailable;
          onRetry = null;
        }

        final errorView = Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                message,
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: Theme.of(context).colorScheme.onSurface
                      .withValues(alpha: 0.6),
                ),
                textAlign: TextAlign.center,
              ),
              if (onRetry != null) ...[
                const SizedBox(height: 12),
                TextButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh),
                  label: Text(l10n.commonRetry),
                ),
              ],
            ],
          ),
        );
        return withOptionalSquareFrame(errorView);
      },
    );
  }
}

String _lyricsSourceLabel(BuildContext context, LyricsSource source) {
  final l10n = AppLocalizations.of(context)!;
  return switch (source) {
    LyricsSource.serverSynced => l10n.lyricsSourceServerSynced,
    LyricsSource.serverPlain => l10n.lyricsSourceServerPlain,
    LyricsSource.lrclibSynced => l10n.lyricsSourceLrclibSynced,
    LyricsSource.lrclibPlain => l10n.lyricsSourceLrclibPlain,
  };
}

bool _showExternalLyricsMeta(LyricsResolution resolution) {
  if (!resolution.isExternal) {
    return false;
  }
  if (resolution.lyrics.structuredLyrics.isNotEmpty) {
    final lines = resolution.lyrics.structuredLyrics.first.line;
    return lines.any((line) => (line.value ?? '').trim().isNotEmpty);
  }
  return (resolution.lyrics.value ?? '').trim().isNotEmpty;
}
