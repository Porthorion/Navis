import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/navis_tooltip.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/library/presentation/library_sync_status.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/theme/navis_tokens.dart';

/// The desktop sidebar's sync status: a 48 dp pill under the destinations
/// while a sync runs or after a failure, nothing otherwise. The 72 px
/// icons-only sidebar shows the ring alone. Opens [showLibrarySyncDetails].
class LibrarySyncSidebarRow extends ConsumerWidget {
  const new({this.iconsOnly = false, this.peekStrip = false, super.key});

  /// The 72 px sidebar: only the ring, in a 48 dp target with a tooltip.
  final bool iconsOnly;

  /// Auto-hide: the label starts at the strip's edge (x 72), like a nav label.
  final bool peekStrip;

  static const Key rowKey = ValueKey<String>('library-sync-sidebar-row');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(librarySyncControllerProvider);
    final failed =
        sync.status == LibrarySyncStatus.failed && !sync.isSilentFailure;
    if (!sync.isRunning && !failed) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final progress = failed ? null : librarySyncProgress(sync);
    final label = failed
        ? l10n.syncSettingsStatusFailed
        : librarySyncLabel(l10n, sync);
    // ponytail: a 10-line ring copy; `_SyncSpinner` in library_sync_status.dart
    // is private, make it public and reuse it once that file is free.
    final ring = failed
        ? Icon(
            Icons.error_outline_rounded,
            size: 18,
            color: NavisTokens.of(context).quietWarningAccent,
          )
        : progress == null && MotionPolicy.of(context).reduceMotion
        ? Icon(Icons.sync_rounded, size: 18, color: primary)
        : SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(
              value: progress,
              strokeWidth: 2,
              color: primary,
              backgroundColor: primary.withValues(alpha: 0.16),
            ),
          );
    final radius = NavisShapeData.of(context).controlAll;
    final ink = theme.colorScheme.onSurfaceVariant;
    final Widget content = iconsOnly
        ? Center(child: ring)
        : Row(
            children: <Widget>[
              // Ring centre x 24, like the nav icons; the label starts at 48.
              const SizedBox(width: 15),
              ring,
              SizedBox(width: peekStrip ? 27 : 15),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
              ),
              if (progress != null) ...<Widget>[
                const SizedBox(width: 8),
                Text(
                  '${(progress * 100).round()}%',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: ink,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ],
              const SizedBox(width: 16),
            ],
          );
    final row = Padding(
      padding: const EdgeInsets.only(top: 2),
      child: SizedBox(
        height: 48,
        child: Material(
          key: rowKey,
          color: Colors.transparent,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            borderRadius: radius,
            onTap: () => showLibrarySyncDetails(context),
            child: content,
          ),
        ),
      ),
    );
    return iconsOnly ? NavisTooltip(message: label, child: row) : row;
  }
}
