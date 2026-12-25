import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/common_widgets/new_feature_tag.dart';
import 'package:navis/src/features/onboarding/domain/setup_highlights.dart';
import 'package:navis/src/features/onboarding/presentation/setup_highlights_provider.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/features/settings/presentation/color_style_selector.dart';
import 'package:navis/src/features/settings/presentation/color_tuning_panel.dart';
import 'package:navis/src/features/settings/domain/appearance_presets.dart';
import 'package:navis/src/features/settings/domain/auto_theme.dart';
import 'package:navis/src/features/settings/domain/flat_areas.dart';
import 'package:navis/src/features/settings/domain/navis_density.dart';
import 'package:navis/src/features/settings/domain/night_schedule.dart';
import 'package:navis/src/features/settings/domain/now_playing_background.dart';
import 'package:navis/src/theme/color_adjustment.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_color_style.dart';
import 'package:navis/src/theme/navis_corner_style.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'package:navis/src/features/settings/presentation/settings_choice_sheet.dart';

/// The setup highlights that were pending when the user entered an
/// Appearance screen (Settings or the setup step).
///
/// Tags render from this snapshot for the whole visit, so a tag stays visible
/// while the user is looking at it even though `markOptionSeen` clears it from
/// `pendingSetupHighlightsProvider` immediately; the next visit starts from the
/// cleared set. Highlights that become pending later in the same visit (the
/// provider loading) join the snapshot; nothing ever leaves it.
class AppearanceVisitScope extends ConsumerStatefulWidget {
  const new({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<AppearanceVisitScope> createState() =>
      _AppearanceVisitScopeState();

  /// The visit's tagged highlights, or null outside a scope.
  static Set<SetupHighlight>? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_AppearanceVisitData>()
      ?.snapshot;

  /// Whether [highlight] is tagged for the current visit. Outside a scope it
  /// follows the live provider.
  static bool isTagged(
    BuildContext context,
    WidgetRef ref,
    SetupHighlight highlight,
  ) {
    final visit = maybeOf(context);
    if (visit != null) return visit.contains(highlight);
    return ref.watch(pendingSetupHighlightsProvider).contains(highlight);
  }
}

class _AppearanceVisitScopeState extends ConsumerState<AppearanceVisitScope> {
  Set<SetupHighlight> _snapshot = const <SetupHighlight>{};

  @override
  Widget build(BuildContext context) {
    final pending = ref.watch(pendingSetupHighlightsProvider);
    if (!_snapshot.containsAll(pending)) {
      _snapshot = Set<SetupHighlight>.unmodifiable(<SetupHighlight>{
        ..._snapshot,
        ...pending,
      });
    }
    return _AppearanceVisitData(snapshot: _snapshot, child: widget.child);
  }
}

class _AppearanceVisitData extends InheritedWidget {
  const new({required this.snapshot, required super.child});

  final Set<SetupHighlight> snapshot;

  @override
  bool updateShouldNotify(_AppearanceVisitData oldWidget) =>
      !identical(snapshot, oldWidget.snapshot);
}

/// Wraps one setup-highlighted option: supplies its "New" tag for the visit
/// ([AppearanceVisitScope]) and records it with `markOptionSeen` once the
/// option has actually been on screen (at least half visible, once per visit).
///
/// Untagged options render [builder]'s result untouched, so only options that
/// can still clear carry a visibility detector.
class HighlightedAppearanceOption extends ConsumerStatefulWidget {
  const new({required this.highlight, required this.builder, super.key});

  final SetupHighlight highlight;
  final Widget Function(BuildContext context, Widget? adornment) builder;

  @override
  ConsumerState<HighlightedAppearanceOption> createState() =>
      _HighlightedAppearanceOptionState();
}

class _HighlightedAppearanceOptionState
    extends ConsumerState<HighlightedAppearanceOption> {
  var _marked = false;

  void _onVisibility(VisibilityInfo info) {
    if (_marked || !mounted || info.visibleFraction < 0.5) return;
    if (!ref.read(pendingSetupHighlightsProvider).contains(widget.highlight)) {
      return;
    }
    _marked = true;
    unawaited(
      ref
          .read(setupHighlightsServiceProvider)
          .markOptionSeen(widget.highlight)
          .catchError((Object error) {
            AppLogger.warning(
              'Could not clear the ${widget.highlight.name} tag: $error',
            );
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tagged = AppearanceVisitScope.isTagged(
      context,
      ref,
      widget.highlight,
    );
    final child = widget.builder(
      context,
      tagged ? const NewFeatureTag() : null,
    );
    if (!tagged) return child;
    return VisibilityDetector(
      key: ValueKey<String>('setupHighlight-${widget.highlight.storageKey}'),
      onVisibilityChanged: _onVisibility,
      child: child,
    );
  }
}

/// A switch title with an optional [adornment] (such as a "New" tag) beside
/// it. Without an adornment it is the plain title, so rows keep their height.
Widget titleWithAdornment(String text, Widget? adornment, {TextStyle? style}) {
  if (adornment == null) return Text(text, style: style);
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: <Widget>[
      Flexible(child: Text(text, style: style)),
      const SizedBox(width: NavisSpace.xs),
      adornment,
    ],
  );
}

/// Shows [child] under its parent control, animating the height change
/// unless the platform asks for reduced motion.
class AppearanceSubOptionReveal extends StatelessWidget {
  const new({required this.visible, required this.child, super.key});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: MotionPolicy.of(context).surface,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: visible ? child : const SizedBox(width: double.infinity),
    );
  }
}

/// "Use OLED when dark" for Auto mode, revealed under the theme mode picker
/// while [visible]. Shared by Themes settings and setup.
class OledForAutoOption extends StatelessWidget {
  const new({
    required this.visible,
    required this.value,
    required this.onChanged,
    this.adornment,
    super.key,
  });

  final bool visible;
  final bool value;
  final ValueChanged<bool> onChanged;

  /// Shown beside the title, for example a "New" tag.
  final Widget? adornment;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AppearanceSubOptionReveal(
      visible: visible,
      child: NavisSwitchListTile(
        contentPadding: EdgeInsetsDirectional.only(
          start: AppearanceLayout.subOptionInsetOf(context),
          end: AppearanceLayout.gutterOf(context),
        ),
        title: titleWithAdornment(l10n.appearanceOledForAutoLabel, adornment),
        subtitle: Text(l10n.appearanceOledForAutoSub),
        value: value,
        onChanged: onChanged,
      ),
    );
  }
}

/// "Auto follows": the device or a daily dark window, revealed under the OLED
/// switch while [visible] (Auto). Scheduled shows the window with the same
/// time pickers as Night Schedule. Settings only: setup keeps following the
/// device.
class AutoThemeSourceOption extends StatelessWidget {
  const new({
    required this.visible,
    required this.source,
    required this.window,
    required this.onSourceChanged,
    required this.onWindowChanged,
    super.key,
  });

  final bool visible;

  /// An [AutoThemeSource] value.
  final String source;

  /// The dark window; equal start and end mean never dark.
  final NightSchedule window;
  final ValueChanged<String> onSourceChanged;
  final ValueChanged<NightSchedule> onWindowChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final inset = AppearanceLayout.subOptionInsetOf(context);
    final gutter = AppearanceLayout.gutterOf(context);
    final scheduled = source == AutoThemeSource.schedule;
    final start = _formatMinutes(context, window.startMinutes);
    final end = _formatMinutes(context, window.endMinutes);

    Future<void> pick({required bool isStart}) async {
      final current = isStart ? window.startMinutes : window.endMinutes;
      final picked = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(hour: current ~/ 60, minute: current % 60),
      );
      if (picked == null) return;
      final minutes = picked.hour * 60 + picked.minute;
      onWindowChanged(
        NightSchedule(
          enabled: true,
          startMinutes: isStart ? minutes : window.startMinutes,
          endMinutes: isStart ? window.endMinutes : minutes,
        ),
      );
    }

    return AppearanceSubOptionReveal(
      visible: visible,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              inset,
              NavisSpace.xs,
              gutter,
              NavisSpace.xs,
            ),
            child: SegmentedButton<String>(
              key: const ValueKey<String>('autoThemeSourceChoice'),
              segments: <ButtonSegment<String>>[
                ButtonSegment<String>(
                  value: AutoThemeSource.device,
                  label: Text(l10n.appearanceAutoSourceDevice, maxLines: 1),
                ),
                ButtonSegment<String>(
                  value: AutoThemeSource.schedule,
                  label: Text(l10n.appearanceAutoSourceSchedule, maxLines: 1),
                ),
              ],
              selected: <String>{source},
              onSelectionChanged: (selection) {
                if (selection.isNotEmpty) onSourceChanged(selection.first);
              },
              expandedInsets: EdgeInsets.zero,
              showSelectedIcon: false,
            ),
          ),
          AppearanceSubOptionReveal(
            visible: scheduled,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _ScheduleWindowRow(
                  startLabel: start,
                  endLabel: end,
                  startSemantics: l10n.appearanceAutoDarkStartsAt(start),
                  endSemantics: l10n.appearanceAutoDarkEndsAt(end),
                  onPickStart: () => pick(isStart: true),
                  onPickEnd: () => pick(isStart: false),
                ),
                Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    inset,
                    0,
                    gutter,
                    NavisSpace.xs,
                  ),
                  child: Text(
                    window.startMinutes == window.endMinutes
                        ? l10n.appearanceAutoDarkNever
                        : l10n.appearanceAutoDarkWindow(start, end),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "Use Different Presets for Auto": a Look for light and one for dark,
/// revealed under the Auto source while [visible]. Disabled until a Look is
/// saved. A Look id that no longer exists reads as None.
class AutoLooksOption extends StatelessWidget {
  const new({
    required this.visible,
    required this.looks,
    required this.enabled,
    required this.lightId,
    required this.darkId,
    required this.onEnabledChanged,
    required this.onLightChanged,
    required this.onDarkChanged,
    super.key,
  });

  final bool visible;
  final List<AppearanceLook> looks;
  final bool enabled;
  final String? lightId;
  final String? darkId;
  final ValueChanged<bool> onEnabledChanged;

  /// Null means None.
  final ValueChanged<String?> onLightChanged;
  final ValueChanged<String?> onDarkChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final inset = AppearanceLayout.subOptionInsetOf(context);
    final gutter = AppearanceLayout.gutterOf(context);
    // None is the empty id: the sheet's choices are non-null.
    Widget lookRow(
      String key,
      String label,
      String? id,
      ValueChanged<String?> onChanged,
    ) {
      final shown = looks.any((look) => look.id == id) ? id : null;
      return SettingsChoiceRow<String>(
        searchItem: null,
        key: ValueKey<String>(key),
        keyPrefix: key,
        contentPadding: EdgeInsetsDirectional.only(start: inset, end: gutter),
        title: label,
        current: shown ?? '',
        choices: <SettingsChoice<String>>[
          SettingsChoice<String>('', l10n.appearanceAutoLooksNone),
          for (final look in looks) SettingsChoice<String>(look.id, look.name),
        ],
        onChanged: (picked) => onChanged(picked.isEmpty ? null : picked),
      );
    }

    return AppearanceSubOptionReveal(
      visible: visible,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          NavisSwitchListTile(
            key: const ValueKey<String>('autoLooksSwitch'),
            contentPadding: EdgeInsetsDirectional.only(
              start: inset,
              end: gutter,
            ),
            title: Text(l10n.appearanceAutoLooksLabel),
            subtitle: Text(
              looks.isEmpty
                  ? l10n.appearanceAutoLooksSaveFirst
                  : l10n.appearanceAutoLooksSub,
            ),
            value: enabled,
            // Already on with every Look deleted: it can still be turned off.
            onChanged: looks.isEmpty && !enabled ? null : onEnabledChanged,
          ),
          AppearanceSubOptionReveal(
            visible: enabled,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                lookRow(
                  'autoLightLookDropdown',
                  l10n.appearanceAutoLooksLight,
                  lightId,
                  onLightChanged,
                ),
                lookRow(
                  'autoDarkLookDropdown',
                  l10n.appearanceAutoLooksDark,
                  darkId,
                  onDarkChanged,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _formatMinutes(BuildContext context, int minutes) =>
    MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );

/// Flat Surfaces switch. Shared by Themes settings and setup.
class FlatSurfacesOption extends StatelessWidget {
  const new({
    required this.value,
    required this.onChanged,
    this.adornment,
    super.key,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  /// Shown beside the title, for example a "New" tag.
  final Widget? adornment;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return NavisSwitchListTile(
      contentPadding: appearanceSwitchPadding(context),
      title: titleWithAdornment(l10n.appearanceFlatSurfacesLabel, adornment),
      subtitle: Text(l10n.appearanceFlatSurfacesSub),
      value: value,
      onChanged: onChanged,
    );
  }
}

/// The areas Flat Surfaces applies to, revealed under the Flat Surfaces
/// switch while [visible]. The tag, if any, sits on the first switch. Shared
/// by Themes settings and setup.
class FlatAreasOption extends StatelessWidget {
  const new({
    required this.visible,
    required this.value,
    required this.onChanged,
    this.adornment,
    super.key,
  });

  final bool visible;
  final FlatAreas value;
  final ValueChanged<FlatAreas> onChanged;

  /// Shown beside the first title, for example a "New" tag.
  final Widget? adornment;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    Widget area({
      required Key key,
      required String title,
      required String subtitle,
      required bool selected,
      required ValueChanged<bool> onChanged,
      Widget? adornment,
    }) => NavisSwitchListTile(
      key: key,
      contentPadding: EdgeInsetsDirectional.only(
        start: AppearanceLayout.subOptionInsetOf(context),
        end: AppearanceLayout.gutterOf(context),
      ),
      title: titleWithAdornment(title, adornment),
      subtitle: Text(subtitle),
      value: selected,
      onChanged: onChanged,
    );
    return AppearanceSubOptionReveal(
      visible: visible,
      child: Column(
        children: <Widget>[
          area(
            key: const ValueKey<String>('flatAreaSurfaces'),
            title: l10n.appearanceFlatAreaSurfacesLabel,
            subtitle: l10n.appearanceFlatAreaSurfacesSub,
            selected: value.surfaces,
            adornment: adornment,
            onChanged: (selected) =>
                onChanged(value.copyWith(surfaces: selected)),
          ),
          area(
            key: const ValueKey<String>('flatAreaNowPlaying'),
            title: l10n.appearanceFlatAreaNowPlayingLabel,
            subtitle: l10n.appearanceFlatAreaNowPlayingSub,
            selected: value.nowPlaying,
            onChanged: (selected) =>
                onChanged(value.copyWith(nowPlaying: selected)),
          ),
          area(
            key: const ValueKey<String>('flatAreaArtworkText'),
            title: l10n.appearanceFlatAreaArtworkTextLabel,
            subtitle: l10n.appearanceFlatAreaArtworkTextSub,
            selected: value.artworkText,
            onChanged: (selected) =>
                onChanged(value.copyWith(artworkText: selected)),
          ),
        ],
      ),
    );
  }
}

/// Controls: White (default) or Accent fills for Play, sliders and selected
/// controls. Shared by Color settings and setup.
class ControlColorOption extends StatelessWidget {
  const new({required this.value, required this.onChanged, super.key});

  final NavisControlColor value;
  final ValueChanged<NavisControlColor> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AppearanceChoiceSection(
      title: l10n.appearanceColorTuningControls,
      description: l10n.appearanceColorTuningControlsHint,
      insetSelector: false,
      selector: FullWidthSegments<NavisControlColor>(
        selectorKey: const ValueKey<String>('controlColorSelector'),
        value: value,
        segments: <(NavisControlColor, String, Widget?)>[
          (
            NavisControlColor.white,
            l10n.appearanceColorTuningControlsWhite,
            null,
          ),
          (
            NavisControlColor.accent,
            l10n.appearanceColorTuningControlsAccent,
            null,
          ),
        ],
        onChanged: onChanged,
      ),
    );
  }
}

/// Fine-Tune Colors: one row, like its neighbours, whose subtitle sums up the
/// current tuning and which opens the panel with the rulers.
/// Shared by Themes settings and setup.
class ColorTuningOption extends StatelessWidget {
  const new({
    required this.tuning,
    required this.dark,
    required this.onOpen,
    this.adornment,
    super.key,
  });

  final ColorTuning tuning;

  /// Whether the app is showing a dark mode; Brightness is summed up for it.
  final bool dark;

  /// Opens the panel; the row's own context anchors the desktop popover.
  final ValueChanged<BuildContext> onOpen;

  /// Shown beside the title, for example a "New" tag.
  final Widget? adornment;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ListTile(
      key: const ValueKey<String>('colorTuningOption'),
      contentPadding: appearanceSwitchPadding(context),
      title: titleWithAdornment(l10n.appearanceColorTuningLabel, adornment),
      subtitle: Text(
        colorTuningSummary(l10n, tuning, dark: dark),
        key: const ValueKey<String>('colorTuningOption-summary'),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => onOpen(context),
    );
  }
}

/// Album Art Shade switch with its Use Cover Color sub-switch, revealed while
/// Shade is on. Both are disabled with a note while Flat text over artwork
/// puts album titles below the art. Shared by Themes settings and setup.
class AlbumArtShadeOption extends StatelessWidget {
  const new({
    required this.shade,
    required this.coverColor,
    required this.enabled,
    required this.onShadeChanged,
    required this.onCoverColorChanged,
    this.adornment,
    super.key,
  });

  final bool shade;
  final bool coverColor;

  /// False while the titles sit below the art, where there is nothing to shade.
  final bool enabled;
  final ValueChanged<bool> onShadeChanged;
  final ValueChanged<bool> onCoverColorChanged;

  /// Shown beside the Shade title, for example a "New" tag.
  final Widget? adornment;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      children: <Widget>[
        NavisSwitchListTile(
          key: const ValueKey<String>('albumArtShadeSwitch'),
          contentPadding: appearanceSwitchPadding(context),
          title: titleWithAdornment(
            l10n.appearanceAlbumArtShadeLabel,
            adornment,
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(l10n.appearanceAlbumArtShadeSub),
              if (!enabled) Text(l10n.appearanceAlbumArtShadeFlatNote),
            ],
          ),
          value: shade,
          onChanged: enabled ? onShadeChanged : null,
        ),
        AppearanceSubOptionReveal(
          visible: shade,
          child: NavisSwitchListTile(
            key: const ValueKey<String>('albumArtCoverColorSwitch'),
            contentPadding: EdgeInsetsDirectional.only(
              start: AppearanceLayout.subOptionInsetOf(context),
              end: AppearanceLayout.gutterOf(context),
            ),
            title: Text(l10n.appearanceAlbumArtCoverColorLabel),
            subtitle: Text(l10n.appearanceAlbumArtCoverColorSub),
            value: coverColor,
            onChanged: enabled ? onCoverColorChanged : null,
          ),
        ),
      ],
    );
  }
}

/// Night schedule switch with its start and end rows.
///
/// Callback-driven: the caller persists or drafts each change. [now] decides
/// whether the "Night is on until" note shows.
class NightScheduleSection extends StatelessWidget {
  const new({
    required this.schedule,
    required this.userStyle,
    required this.now,
    required this.onChanged,
    this.adornment,
    super.key,
  });

  final NightSchedule schedule;

  /// The style the user chose, not the scheduled override.
  final NavisColorStyle userStyle;
  final DateTime now;
  final ValueChanged<NightSchedule> onChanged;

  /// Shown beside the title, for example a "New" tag.
  final Widget? adornment;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    String format(int minutes) => _formatMinutes(context, minutes);
    final sameTimes = schedule.startMinutes == schedule.endMinutes;
    final alreadyNight = userStyle == NavisColorStyle.night;
    final showActiveNote = schedule.isActiveAt(now) && !alreadyNight;
    final sub = alreadyNight
        ? l10n.appearanceNightScheduleAlreadyNight
        : l10n.appearanceNightScheduleSub(
            format(schedule.startMinutes),
            format(schedule.endMinutes),
          );

    Future<void> pick({required bool isStart}) async {
      final current = isStart ? schedule.startMinutes : schedule.endMinutes;
      final picked = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(hour: current ~/ 60, minute: current % 60),
      );
      if (picked == null) return;
      final minutes = picked.hour * 60 + picked.minute;
      onChanged(
        NightSchedule(
          enabled: schedule.enabled,
          startMinutes: isStart ? minutes : schedule.startMinutes,
          endMinutes: isStart ? schedule.endMinutes : minutes,
        ),
      );
    }

    Widget note(String text) => Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        AppearanceLayout.subOptionInsetOf(context),
        0,
        AppearanceLayout.gutterOf(context),
        NavisSpace.xs,
      ),
      child: Text(text, style: theme.textTheme.bodySmall),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        NavisSwitchListTile(
          contentPadding: appearanceSwitchPadding(context),
          title: titleWithAdornment(
            l10n.appearanceNightScheduleLabel,
            adornment,
          ),
          // The time pills below already show the window once it is on. The
          // switch is only locked while off: with Night as the style it has
          // nothing to schedule, but an enabled schedule must stay removable.
          subtitle: schedule.enabled && !alreadyNight ? null : Text(sub),
          value: schedule.enabled,
          onChanged: alreadyNight && !schedule.enabled
              ? null
              : (enabled) => onChanged(
                  NightSchedule(
                    enabled: enabled,
                    startMinutes: schedule.startMinutes,
                    endMinutes: schedule.endMinutes,
                  ),
                ),
        ),
        AppearanceSubOptionReveal(
          visible: schedule.enabled,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _ScheduleWindowRow(
                startLabel: format(schedule.startMinutes),
                endLabel: format(schedule.endMinutes),
                startSemantics: l10n.appearanceNightScheduleStartsAt(
                  format(schedule.startMinutes),
                ),
                endSemantics: l10n.appearanceNightScheduleEndsAt(
                  format(schedule.endMinutes),
                ),
                onPickStart: () => pick(isStart: true),
                onPickEnd: () => pick(isStart: false),
              ),
              if (sameTimes) note(l10n.appearanceNightScheduleSameTimes),
              if (showActiveNote)
                note(
                  l10n.appearanceNightScheduleActiveNote(
                    format(schedule.endMinutes),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One row holding the night window: moon, start pill, arrow, end pill.
class _ScheduleWindowRow extends StatelessWidget {
  const new({
    required this.startLabel,
    required this.endLabel,
    required this.startSemantics,
    required this.endSemantics,
    required this.onPickStart,
    required this.onPickEnd,
  });

  final String startLabel;
  final String endLabel;
  final String startSemantics;
  final String endSemantics;
  final VoidCallback onPickStart;
  final VoidCallback onPickEnd;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget pill(String label, String semantics, VoidCallback onTap) {
      return Semantics(
        label: semantics,
        button: true,
        excludeSemantics: true,
        onTap: onTap,
        child: ActionChip(
          key: ValueKey<String>(semantics),
          label: Text(label),
          onPressed: onTap,
        ),
      );
    }

    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        AppearanceLayout.subOptionInsetOf(context),
        NavisSpace.xxs,
        AppearanceLayout.gutterOf(context),
        NavisSpace.xs,
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: NavisSpace.xs,
        runSpacing: NavisSpace.xxs,
        children: <Widget>[
          Icon(
            Icons.bedtime_outlined,
            size: 20,
            color: scheme.onSurfaceVariant,
          ),
          pill(startLabel, startSemantics, onPickStart),
          Icon(Icons.arrow_forward, size: 16, color: scheme.onSurfaceVariant),
          pill(endLabel, endSemantics, onPickEnd),
        ],
      ),
    );
  }
}

/// A titled option with an optional [adornment] (a "New" tag), a one-line
/// [description] and a [selector] below. Shared by Themes settings and
/// setup, which differ only in their [AppearanceLayout].
class AppearanceChoiceSection extends StatelessWidget {
  const new({
    required this.title,
    required this.selector,
    this.description,
    this.adornment,
    this.topPadding,
    this.note,
    this.insetSelector = true,
    super.key,
  });

  final String title;
  final String? description;
  final Widget selector;

  /// Whether the selector gets the gutter and a step of space around it; false
  /// for one that insets itself, such as a full-width segmented selector.
  final bool insetSelector;
  final Widget? adornment;

  /// Space above the title; null keeps the heading's default.
  final double? topPadding;

  /// Optional line under the selector.
  final String? note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final gutter = AppearanceLayout.gutterOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        AppearanceHeading(
          title: title,
          adornment: adornment,
          topPadding: topPadding,
        ),
        if (description != null)
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: gutter,
              vertical: NavisSpace.xxs,
            ),
            child: AnimatedSize(
              duration: MotionPolicy.of(context).surface,
              alignment: Alignment.topLeft,
              child: Text(
                description!,
                style: appearanceDescriptionStyle(context),
              ),
            ),
          ),
        Padding(
          padding: insetSelector
              ? EdgeInsets.symmetric(
                  horizontal: gutter,
                  vertical: NavisSpace.xs,
                )
              : EdgeInsets.zero,
          child: SizedBox(width: double.infinity, child: selector),
        ),
        if (note != null)
          Padding(
            padding: EdgeInsets.fromLTRB(gutter, 0, gutter, NavisSpace.xs),
            child: Text(note!, style: theme.textTheme.bodySmall),
          ),
      ],
    );
  }
}

/// Now Playing Background: Tinted, Artwork or Plain, with a description
/// of the selected look. Shared by Themes settings and setup.
class NowPlayingBackgroundOption extends StatelessWidget {
  const new({
    required this.value,
    required this.onChanged,
    this.adornment,
    this.oled = false,
    this.flat = false,
    super.key,
  });

  final NowPlayingBackground value;
  final ValueChanged<NowPlayingBackground> onChanged;

  /// Whether OLED is the active dark theme. With [flat] it shows a note that
  /// Now Playing stays black for every background.
  final bool oled;
  final bool flat;

  /// Shown beside the title, for example a "New" tag.
  final Widget? adornment;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AppearanceChoiceSection(
      title: l10n.appearanceNowPlayingBackgroundLabel,
      adornment: adornment,
      note: oled && flat
          ? l10n.appearanceNowPlayingBackgroundOledFlatNote
          : null,
      description: switch (value) {
        NowPlayingBackground.tinted =>
          l10n.appearanceNowPlayingBackgroundTintedSub,
        NowPlayingBackground.artwork =>
          l10n.appearanceNowPlayingBackgroundArtworkSub,
        NowPlayingBackground.plain =>
          l10n.appearanceNowPlayingBackgroundPlainSub,
      },
      selector: SegmentedButton<NowPlayingBackground>(
        key: const ValueKey<String>('nowPlayingBackgroundSelector'),
        showSelectedIcon: false,
        expandedInsets: EdgeInsets.zero,
        segments: <ButtonSegment<NowPlayingBackground>>[
          for (final (value, label) in <(NowPlayingBackground, String)>[
            (
              NowPlayingBackground.tinted,
              l10n.appearanceNowPlayingBackgroundTinted,
            ),
            (
              NowPlayingBackground.artwork,
              l10n.appearanceNowPlayingBackgroundArtwork,
            ),
            (
              NowPlayingBackground.plain,
              l10n.appearanceNowPlayingBackgroundPlain,
            ),
          ])
            ButtonSegment<NowPlayingBackground>(
              value: value,
              label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
        ],
        selected: <NowPlayingBackground>{value},
        onSelectionChanged: (selection) => onChanged(selection.first),
      ),
    );
  }
}

/// Density: Comfortable or Compact spacing for Home, track lists and library
/// rows. Shared by Themes settings and setup.
class DensityOption extends StatelessWidget {
  const new({
    required this.value,
    required this.onChanged,
    this.adornment,
    super.key,
  });

  final NavisDensity value;
  final ValueChanged<NavisDensity> onChanged;

  /// Shown beside the title, for example a "New" tag.
  final Widget? adornment;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AppearanceChoiceSection(
      title: l10n.appearanceDensityLabel,
      adornment: adornment,
      description: l10n.appearanceDensitySub,
      selector: SegmentedButton<NavisDensity>(
        key: const ValueKey<String>('densitySelector'),
        showSelectedIcon: false,
        expandedInsets: EdgeInsets.zero,
        segments: <ButtonSegment<NavisDensity>>[
          ButtonSegment<NavisDensity>(
            value: NavisDensity.comfortable,
            label: Text(
              l10n.appearanceDensityComfortable,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ButtonSegment<NavisDensity>(
            value: NavisDensity.compact,
            label: Text(
              l10n.appearanceDensityCompact,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
        selected: <NavisDensity>{value},
        onSelectionChanged: (selection) => onChanged(selection.first),
      ),
    );
  }
}

/// Corner Style: Pill, Soft or Square corners for cards, buttons and
/// panels, with a small corner glyph on each choice. Shared by Appearance
/// settings and setup.
class CornerStyleOption extends StatelessWidget {
  const new({
    required this.value,
    required this.onChanged,
    this.adornment,
    super.key,
  });

  final NavisCornerStyle value;
  final ValueChanged<NavisCornerStyle> onChanged;

  /// Shown beside the title, for example a "New" tag.
  final Widget? adornment;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    String name(NavisCornerStyle style) => switch (style) {
      NavisCornerStyle.rounded => l10n.appearanceCornerStyleRounded,
      NavisCornerStyle.soft => l10n.appearanceCornerStyleSoft,
      NavisCornerStyle.square => l10n.appearanceCornerStyleSquare,
    };
    // The glyph is a small button-shaped tile drawn from the style's control
    // corner (scaled down, capped at half its height) so Pill reads as a
    // stadium, Soft as a rounded rectangle and Square as nearly sharp.
    Widget glyph(NavisCornerStyle style) => DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(
          math.min(NavisShapeData.forStyle(style).control / 2.5, 9),
        ),
        border: Border.all(color: scheme.onSurface, width: 2),
      ),
      child: const SizedBox(width: 30, height: 18),
    );
    return AppearanceChoiceSection(
      title: l10n.appearanceCornerStyleLabel,
      adornment: adornment,
      description:
          '${switch (value) {
            NavisCornerStyle.rounded => l10n.appearanceCornerStyleRoundedSub,
            NavisCornerStyle.soft => l10n.appearanceCornerStyleSoftSub,
            NavisCornerStyle.square => l10n.appearanceCornerStyleSquareSub,
          }}\n${l10n.appearanceCornerStyleArtworkNote}',
      insetSelector: false,
      // One line: the glyphs drop when the three labels are tight (360 dp).
      selector: FullWidthSegments<NavisCornerStyle>(
        selectorKey: const ValueKey<String>('cornerStyleSelector'),
        value: value,
        iconWidth: 30,
        segments: <(NavisCornerStyle, String, Widget?)>[
          for (final style in NavisCornerStyle.values)
            (style, name(style), glyph(style)),
        ],
        onChanged: onChanged,
      ),
    );
  }
}

/// The options that Settings and setup both show, in the order they share.
///
/// Setup lists them under "More appearance options" except Night Schedule,
/// which sits beside Color Style.
/// Settings spreads them over its Theme, Color, Shape & Layout and Now Playing
/// sections. Both keep this relative order,
/// which a test pins.
enum AppearanceOptionKind {
  oledForAuto(SetupHighlight.oledForAuto),
  controlColor(null),
  colorTuning(SetupHighlight.colorTuning),
  nightSchedule(SetupHighlight.nightSchedule),
  flatSurfaces(SetupHighlight.flatSurfaces),
  cornerStyle(SetupHighlight.cornerStyle),
  density(null),
  nowPlayingBackground(SetupHighlight.nowPlayingBackground);

  new(this.highlight);

  /// The setup highlight that tags this option, or null for a renamed one.
  final SetupHighlight? highlight;
}

/// Values and callbacks for the options in [AppearanceOptionKind], built by
/// Settings from providers and by setup from its draft, so both render the
/// same widgets with the same tags.
class AppearanceOptionSet {
  const new({
    required this.oledForAutoVisible,
    required this.oledForAuto,
    required this.onOledForAutoChanged,
    required this.nightSchedule,
    required this.userStyle,
    required this.now,
    required this.onNightScheduleChanged,
    required this.flatSurfaces,
    required this.onFlatSurfacesChanged,
    required this.flatAreas,
    required this.onFlatAreasChanged,
    required this.albumArtShade,
    required this.onAlbumArtShadeChanged,
    required this.albumArtColoredShade,
    required this.onAlbumArtColoredShadeChanged,
    required this.cornerStyle,
    required this.onCornerStyleChanged,
    required this.density,
    required this.onDensityChanged,
    required this.nowPlayingBackground,
    required this.onNowPlayingBackgroundChanged,
    required this.controlColor,
    required this.onControlColorChanged,
    required this.colorTuning,
    required this.onOpenColorTuning,
    required this.previewBrightness,
    required this.previewOled,
  });

  /// Whether the OLED switch applies (Auto theme mode).
  final bool oledForAutoVisible;
  final bool oledForAuto;
  final ValueChanged<bool> onOledForAutoChanged;
  final NightSchedule nightSchedule;
  final NavisColorStyle userStyle;
  final DateTime now;
  final ValueChanged<NightSchedule> onNightScheduleChanged;
  final bool flatSurfaces;
  final ValueChanged<bool> onFlatSurfacesChanged;
  final FlatAreas flatAreas;
  final ValueChanged<FlatAreas> onFlatAreasChanged;
  final bool albumArtShade;
  final ValueChanged<bool> onAlbumArtShadeChanged;

  /// Use Cover Color, the Shade sub-option.
  final bool albumArtColoredShade;
  final ValueChanged<bool> onAlbumArtColoredShadeChanged;
  final NavisCornerStyle cornerStyle;
  final ValueChanged<NavisCornerStyle> onCornerStyleChanged;
  final NavisDensity density;
  final ValueChanged<NavisDensity> onDensityChanged;
  final NowPlayingBackground nowPlayingBackground;
  final ValueChanged<NowPlayingBackground> onNowPlayingBackgroundChanged;

  /// White or Accent fills for Play, sliders and selected controls.
  final NavisControlColor controlColor;
  final ValueChanged<NavisControlColor> onControlColorChanged;

  /// The saved (or drafted) Fine-Tune Colors values for the row's summary.
  final ColorTuning colorTuning;

  /// Opens the Fine-Tune Colors panel, anchored to the row.
  final ValueChanged<BuildContext> onOpenColorTuning;

  /// The mode the previewed theme is in: the one Fine-Tune Colors summarises.
  final Brightness previewBrightness;

  /// Whether the previewed dark theme is OLED (for the Now Playing note).
  final bool previewOled;

  static Widget _tagged(
    SetupHighlight highlight,
    Widget Function(Widget? adornment) builder,
  ) => HighlightedAppearanceOption(
    highlight: highlight,
    builder: (context, adornment) => builder(adornment),
  );

  Widget build(AppearanceOptionKind kind) {
    return switch (kind) {
      AppearanceOptionKind.oledForAuto => _tagged(
        SetupHighlight.oledForAuto,
        (adornment) => OledForAutoOption(
          visible: oledForAutoVisible,
          value: oledForAuto,
          adornment: adornment,
          onChanged: onOledForAutoChanged,
        ),
      ),
      AppearanceOptionKind.controlColor => ControlColorOption(
        value: controlColor,
        onChanged: onControlColorChanged,
      ),
      AppearanceOptionKind.colorTuning => _tagged(
        SetupHighlight.colorTuning,
        (adornment) => ColorTuningOption(
          tuning: colorTuning,
          dark: previewBrightness == Brightness.dark,
          adornment: adornment,
          onOpen: onOpenColorTuning,
        ),
      ),
      AppearanceOptionKind.nightSchedule => _tagged(
        SetupHighlight.nightSchedule,
        (adornment) => NightScheduleSection(
          schedule: nightSchedule,
          userStyle: userStyle,
          now: now,
          adornment: adornment,
          onChanged: onNightScheduleChanged,
        ),
      ),
      AppearanceOptionKind.flatSurfaces => Column(
        children: <Widget>[
          _tagged(
            SetupHighlight.flatSurfaces,
            (adornment) => FlatSurfacesOption(
              value: flatSurfaces,
              adornment: adornment,
              onChanged: onFlatSurfacesChanged,
            ),
          ),
          _tagged(
            SetupHighlight.flatAreas,
            (adornment) => FlatAreasOption(
              visible: flatSurfaces,
              value: flatAreas,
              adornment: adornment,
              onChanged: onFlatAreasChanged,
            ),
          ),
        ],
      ),
      AppearanceOptionKind.cornerStyle => _tagged(
        SetupHighlight.cornerStyle,
        (adornment) => CornerStyleOption(
          value: cornerStyle,
          adornment: adornment,
          onChanged: onCornerStyleChanged,
        ),
      ),
      AppearanceOptionKind.density => DensityOption(
        value: density,
        onChanged: onDensityChanged,
      ),
      AppearanceOptionKind.nowPlayingBackground => _tagged(
        SetupHighlight.nowPlayingBackground,
        (adornment) => NowPlayingBackgroundOption(
          value: nowPlayingBackground,
          oled: previewOled,
          flat: flatSurfaces && flatAreas.nowPlaying,
          adornment: adornment,
          onChanged: onNowPlayingBackgroundChanged,
        ),
      ),
    };
  }

  /// Album Art Shade and Use Cover Color, which both screens place in their
  /// Color group rather than in [AppearanceOptionKind]'s order.
  Widget buildAlbumArtShade() => _tagged(
    SetupHighlight.albumArtShade,
    (adornment) => AlbumArtShadeOption(
      shade: albumArtShade,
      coverColor: albumArtColoredShade,
      enabled: !(flatSurfaces && flatAreas.artworkText),
      adornment: adornment,
      onShadeChanged: onAlbumArtShadeChanged,
      onCoverColorChanged: onAlbumArtColoredShadeChanged,
    ),
  );

  /// The option widgets for [kinds], keyed by kind so reorders keep state.
  List<Widget> buildAll(Iterable<AppearanceOptionKind> kinds) => <Widget>[
    for (final kind in kinds)
      KeyedSubtree(
        key: ValueKey<AppearanceOptionKind>(kind),
        child: build(kind),
      ),
  ];
}

/// Color Style heading (with its "New" tag) and the style tiles. Shared by
/// Themes settings and setup.
class ColorStyleOption extends StatelessWidget {
  const new({
    required this.currentStyle,
    required this.seed,
    required this.brightness,
    required this.oled,
    required this.onChanged,
    super.key,
  });

  final NavisColorStyle currentStyle;
  final Color seed;
  final Brightness brightness;
  final bool oled;
  final ValueChanged<NavisColorStyle> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return HighlightedAppearanceOption(
      highlight: SetupHighlight.colorStyle,
      builder: (context, adornment) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          AppearanceHeading(
            title: l10n.appearanceColorStyleLabel,
            adornment: adornment,
          ),
          ColorStyleSelector(
            currentStyle: currentStyle,
            seed: seed,
            brightness: brightness,
            oled: oled,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

/// A full-width segmented selector with a one-line label per segment and an
/// optional icon (only Corner Style's glyph has one). A segment too narrow for
/// icon and label together (360 dp phones) drops its icon rather than wrap or
/// cut the label; at large text scales the label still ellipsizes.
class FullWidthSegments<T> extends StatelessWidget {
  const new({
    required this.segments,
    required this.value,
    required this.onChanged,
    this.selectorKey,
    this.iconWidth = 18,
    this.fallback,
    this.disabled = const {},
    super.key,
  });

  final List<(T value, String label, Widget? icon)> segments;

  /// Segments shown greyed out and not tappable.
  final Set<T> disabled;

  /// Key of the [SegmentedButton], for tests and search targets.
  final Key? selectorKey;
  final T value;
  final ValueChanged<T> onChanged;

  /// Width of the segment icons (Material icons are 18 dp, Corner Style's
  /// glyph 30), which the room check counts.
  final double iconWidth;

  /// Shown instead of the segments when a label cannot sit on one line in its
  /// share of the row (320 dp phones, large text); null keeps ellipsizing.
  final Widget? fallback;

  /// What a segment spends besides its label and icon: padding (12 dp each
  /// side), the icon's gap (8 dp) and the dividers (measured ~4 dp).
  static const double _segmentChrome = 36;

  /// The same without an icon: the 12 dp padding each side plus the dividers.
  static const double _plainChrome = 26;

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style
        .merge(Theme.of(context).textTheme.labelLarge);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: AppearanceLayout.gutterOf(context),
        vertical: 8,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final room = constraints.maxWidth / segments.length;
          final widths = <double>[
            for (final e in segments)
              (TextPainter(
                text: TextSpan(text: e.$2, style: style),
                textDirection: direction,
                textScaler: scaler,
              )..layout()).width,
          ];
          if (fallback != null && widths.any((w) => w + _plainChrome > room)) {
            return fallback!;
          }
          final withIcons =
              segments.any((e) => e.$3 != null) &&
              widths.every((w) => w + _segmentChrome + iconWidth <= room);
          return SegmentedButton<T>(
            key: selectorKey,
            expandedInsets: EdgeInsets.zero,
            showSelectedIcon: false,
            segments: <ButtonSegment<T>>[
              for (final e in segments)
                ButtonSegment<T>(
                  value: e.$1,
                  enabled: !disabled.contains(e.$1),
                  label: Text(
                    e.$2,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  icon: withIcons ? e.$3 : null,
                ),
            ],
            selected: {value},
            onSelectionChanged: (selection) {
              if (selection.isNotEmpty) onChanged(selection.first);
            },
          );
        },
      ),
    );
  }
}
