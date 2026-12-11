import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/rating_widget.dart';
import 'package:navis/src/features/player/presentation/now_playing_view_model.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/theme/navis_tokens.dart';

/// The phone info chip: one detail line at a time (quality, queue position,
/// rating, and so on) with page dots. A tap cycles the pages, a hold opens
/// what [openFor] returns for the shown page, or, on the rating page, edits
/// the rating in place. Provider-free: pages, rating and callbacks come from
/// the connector.
class NowPlayingInfoChip extends StatefulWidget {
  const new({
    super.key,
    required this.vm,
    required this.pages,
    required this.openFor,
    this.rating,
    this.onRate,
  });

  /// Casting starting ([NowPlayingViewModel.castDeviceName] going from null
  /// to a device) brings the chip to the cast page.
  final NowPlayingViewModel vm;

  /// The lines to cycle through; never empty.
  final List<NowPlayingInfoPage> pages;

  /// What holding [NowPlayingInfoPage] opens; null for a line with nothing to
  /// open.
  final Future<void> Function()? Function(NowPlayingInfoPage page) openFor;

  /// The song's rating, for the in-place editor.
  final int? rating;

  /// Saves a rating picked in the in-place editor; null when there is no song
  /// to rate, which leaves the rating line without an editor.
  final ValueChanged<int>? onRate;

  @override
  State<NowPlayingInfoChip> createState() => _NowPlayingInfoChipState();
}

/// The widest the value gets on a wide host; a narrow one gets what is left
/// of its width after the icon (14 + 6) and the gap and dots (8 + 8 per page
/// but the active one's 16), so a 320 px phone still fits every page.
const double _valueCap = 210;

class _NowPlayingInfoChipState extends State<NowPlayingInfoChip> {
  int _pageIndex = 0;
  // The page shown, by label: the ReplayGain page can come or go mid-song,
  // and a raw index would then land on a neighbour.
  String? _pageLabel;
  bool _showInlineRatingEditor = false;

  @override
  void didUpdateWidget(NowPlayingInfoChip oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Casting starting brings the chip to "Playing on {device}", wherever the
    // user had paged to.
    final device = widget.vm.castDeviceName;
    if (oldWidget.vm.castDeviceName == null && device != null) {
      _pageLabel = AppLocalizations.of(context)!.castPlayingOn(device);
      // The cast page is always first; keep the index on it, so a device
      // switch or the end of casting falls back to a valid page, not a
      // neighbour of the old index.
      _pageIndex = 0;
      _showInlineRatingEditor = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final pages = widget.pages;
    final labelIndex = pages.indexWhere((p) => p.semanticLabel == _pageLabel);
    final activeIndex = labelIndex >= 0
        ? labelIndex
        : _pageIndex % pages.length;
    final page = pages[activeIndex];
    final colors = Theme.of(context).colorScheme;
    final onRate = widget.onRate;
    final isRatingPage = page.isRatingPage;
    final showInlineEditor =
        isRatingPage && _showInlineRatingEditor && onRate != null;
    final reduceMotion = MotionPolicy.of(context).reduceMotion;
    final open = widget.openFor(page);
    // The hold is the whole chip's, like the tap: a hold anywhere on it never
    // pages.
    final onHold = open != null
        ? () => unawaited(open())
        : isRatingPage && onRate != null
        ? () => setState(() => _showInlineRatingEditor = true)
        : null;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: NavisShapeData.of(context).xlAll,
        // A no-op while the editor is open, so a hold there never pages. It
        // stays silent too: nothing happens.
        enableFeedback: false,
        onLongPress: showInlineEditor ? () {} : withLongPressHaptic(onHold),
        onTap: () => setState(() {
          _pageIndex = (activeIndex + 1) % pages.length;
          _pageLabel = pages[_pageIndex].semanticLabel;
          _showInlineRatingEditor = false;
        }),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          // The dots share the value's row, so the chip is one line tall.
          child: LayoutBuilder(
            builder: (context, box) {
              final dotsW = pages.length > 1
                  ? 8 + 8 * (pages.length - 1) + 16
                  : 0;
              final cap = box.hasBoundedWidth
                  ? math.min(
                      _valueCap,
                      math.max(0.0, box.maxWidth - 20 - dotsW),
                    )
                  : _valueCap;
              return Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  AnimatedSwitcher(
                    key: const ValueKey<String>('nowPlayingInfoSwitcher'),
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 220),
                    switchInCurve: Curves.easeOut,
                    switchOutCurve: Curves.easeIn,
                    child: Row(
                      key: ValueKey<String>(
                        '${page.semanticLabel}:${page.value}:$showInlineEditor',
                      ),
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          page.icon,
                          size: 14,
                          color: colors.onSurfaceVariant.withValues(
                            alpha: 0.72,
                          ),
                        ),
                        const SizedBox(width: 6),
                        AnimatedSize(
                          key: const ValueKey<String>('nowPlayingInfoSize'),
                          duration: reduceMotion
                              ? Duration.zero
                              : const Duration(milliseconds: 180),
                          curve: Curves.easeOut,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: showInlineEditor ? 132 : cap,
                            ),
                            child: showInlineEditor
                                ? RatingWidget(
                                    rating: widget.rating,
                                    compact: true,
                                    dense: true,
                                    onChanged: (next) {
                                      setState(
                                        () => _showInlineRatingEditor = false,
                                      );
                                      onRate(next);
                                    },
                                  )
                                : withNowPlayingHoldHint(
                                    nowPlayingInfoPageHold(l10n, page),
                                    open,
                                    NowPlayingInfoValue(
                                      page: page,
                                      maxLines: 1,
                                      textAlign: TextAlign.center,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: colors.onSurfaceVariant
                                                .withValues(alpha: 0.82),
                                          ),
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (pages.length > 1) ...<Widget>[
                    const SizedBox(width: 8),
                    // Shows that tapping cycles through more details.
                    ExcludeSemantics(
                      child: Row(
                        key: const ValueKey<String>('nowPlayingInfoPageDots'),
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          for (var i = 0; i < pages.length; i++)
                            AnimatedContainer(
                              duration: reduceMotion
                                  ? Duration.zero
                                  : const Duration(milliseconds: 180),
                              margin: const EdgeInsets.symmetric(horizontal: 2),
                              width: i == activeIndex ? 12 : 4,
                              height: 4,
                              decoration: BoxDecoration(
                                borderRadius: NavisRadius.pillAll,
                                color: colors.onSurfaceVariant.withValues(
                                  alpha: i == activeIndex ? 0.8 : 0.3,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The screen-reader hint and action label of a held line.
({String hint, String action}) nowPlayingInfoPageHold(
  AppLocalizations l10n,
  NowPlayingInfoPage page,
) {
  if (page.isCastPage) {
    return (hint: l10n.castButtonTooltip, action: l10n.castPickerTitle);
  }
  if (page.isQualityPage) {
    return (
      hint: l10n.nowPlayingHoldForTrackInfo,
      action: l10n.mediaInfoTrackInfoAction,
    );
  }
  if (page.isQueuePage) {
    return (hint: l10n.nowPlayingHoldForQueue, action: l10n.nowPlayingQueue);
  }
  if (page.isSpeedPitchPage) {
    return (
      hint: l10n.nowPlayingHoldForSpeedPitch,
      action: l10n.playbackSpeedPitchTitle,
    );
  }
  return (
    hint: l10n.nowPlayingHoldForReplayGainSettings,
    action: l10n.nowPlayingReplayGainSettingsAction,
  );
}

/// Gives a line that opens something on long press a screen-reader hint and
/// action (a tooltip would never show: the long press opens it).
Widget withNowPlayingHoldHint(
  ({String hint, String action}) label,
  Future<void> Function()? open,
  Widget child,
) {
  if (open == null) return child;
  return Semantics(
    hint: label.hint,
    customSemanticsActions: <CustomSemanticsAction, VoidCallback>{
      CustomSemanticsAction(label: label.action): () => unawaited(open()),
    },
    child: child,
  );
}

/// One line of the Now Playing info chip (and a cell of the wide grid): an
/// icon, a label for screen readers, a value and what holding it opens.
class NowPlayingInfoPage {
  const new({
    required this.icon,
    required this.semanticLabel,
    required this.value,
    this.valueLeadingIcon,
    this.valueLeadingIconSemanticLabel,
    this.isRatingPage = false,
    this.isQualityPage = false,
    this.isReplayGainPage = false,
    this.isQueuePage = false,
    this.isSpeedPitchPage = false,
    this.isCastPage = false,
  });

  final IconData icon;
  final String semanticLabel;
  final String value;
  final IconData? valueLeadingIcon;
  final String? valueLeadingIconSemanticLabel;
  final bool isRatingPage;

  /// The audio-quality line; holding it opens the track info.
  final bool isQualityPage;

  /// What ReplayGain applies to the song; holding it opens Playback settings.
  final bool isReplayGainPage;

  /// "Playing X of Y"; holding it opens the queue.
  final bool isQueuePage;

  /// The speed and pitch summary; holding it opens the Speed & Pitch panel.
  final bool isSpeedPitchPage;

  /// "Playing on {device}"; opens the device picker.
  final bool isCastPage;
}

/// A page's value text, with its leading icon (transcoding) when it has one.
class NowPlayingInfoValue extends StatelessWidget {
  const new({
    super.key,
    required this.page,
    required this.maxLines,
    required this.style,
    this.textAlign,
  });

  final NowPlayingInfoPage page;
  final int maxLines;
  final TextStyle? style;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final leadingIcon = page.valueLeadingIcon;
    if (leadingIcon == null) {
      return Text(
        page.value,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        textAlign: textAlign,
        style: style,
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Semantics(
          label: page.valueLeadingIconSemanticLabel,
          child: ExcludeSemantics(
            child: Icon(
              leadingIcon,
              size: 14,
              color: Theme.of(context).colorScheme.onSurfaceVariant
                  .withValues(alpha: 0.72),
            ),
          ),
        ),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            page.value,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            textAlign: textAlign,
            style: style,
          ),
        ),
      ],
    );
  }
}
