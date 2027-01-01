import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:navis/src/features/player/data/waveform/waveform_providers.dart'
    show waveformPlatformSupported;
import 'package:navis/src/features/settings/presentation/settings_search.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:navis/src/common_widgets/navis_slider.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/color_namer.dart';
import 'package:navis/src/features/settings/domain/now_playing_card_effect.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/confirm_dialog.dart';
import 'package:navis/src/common_widgets/new_feature_tag.dart';
import 'package:navis/src/features/performance/domain/performance_mode.dart';
import 'package:navis/src/features/performance/presentation/performance_mode_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/features/onboarding/domain/setup_highlights.dart';
import 'package:navis/src/features/onboarding/presentation/setup_highlights_provider.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/features/settings/presentation/appearance_options.dart';
import 'package:navis/src/features/settings/presentation/color_style_selector.dart';
import 'package:navis/src/features/settings/presentation/appearance_preset_controller.dart';
import 'package:navis/src/features/settings/presentation/appearance_preset_pickers.dart';
import 'package:navis/src/features/settings/presentation/color_tuning_panel.dart';
import 'package:navis/src/theme/color_adjustment.dart';
import 'package:navis/src/theme/corner_style_provider.dart';
import 'package:navis/src/theme/dynamic_accent_provider.dart';
import 'package:navis/src/theme/navis_color_style.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/features/settings/presentation/appearance_preview_stages.dart';
import 'package:navis/src/features/settings/presentation/section_preview.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/features/settings/presentation/settings_option_lists.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/routing/offline_glyph.dart';

/// Settings > Appearance: [page] null is the root listing Colors, Layout and
/// Shape; a page shows that page's controls. The page comes from the
/// constructor, never the router, so a pane can host it.
class AppearanceSettingsScreen extends ConsumerWidget {
  const new({super.key, this.page, this.focus, this.focusOpt});

  final AppearancePage? page;

  /// The row to scroll to and highlight, from a search result.
  final SettingsSearchItem? focus;
  final String? focusOpt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final isDesktop = resolveAdaptiveContextFor(context).useDesktopShell;
    final page = this.page;
    final title = switch (page) {
      null => l10n.settingsAppearanceTitle,
      AppearancePage.colors => l10n.appearanceColorsTitle,
      AppearancePage.layout => l10n.appearanceLayoutTitle,
      AppearancePage.shape => l10n.appearanceShapeTitle,
    };
    // The root is a first-level page; Colors, Layout and Shape keep their arrow.
    final inPaneRoot = page == null && settingsInPane(context);
    return Scaffold(
      appBar: AppBar(
        actions: const <Widget>[OfflineGlyph()],
        automaticallyImplyLeading: !isDesktop && !inPaneRoot,
        leading: isDesktop && !inPaneRoot
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                icon: const Icon(Icons.arrow_back),
                onPressed: () => NavService.back(
                  context,
                  fallback: page == null
                      ? AppRoutes.settings
                      : SettingsPage.appearance.location,
                ),
              )
            : null,
        title: Text(title),
      ),
      body: page == null
          ? SettingsFocusScope(
              focus: focus,
              opt: focusOpt,
              child: const _AppearanceRoot(),
            )
          : SettingsFocusScope(
              focus: focus,
              opt: focusOpt,
              child: _AppearancePageBody(page: page, focus: focus),
            ),
    );
  }
}

/// The root: one row per page, tagged while that page has pending highlights.
class _AppearanceRoot extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final rows =
        <(AppearancePage, SetupHighlightPage, IconData, String, String)>[
          (
            AppearancePage.colors,
            SetupHighlightPage.colors,
            Icons.palette_outlined,
            l10n.appearanceColorsTitle,
            l10n.appearanceColorsSubtitle,
          ),
          (
            AppearancePage.layout,
            SetupHighlightPage.layout,
            Icons.dashboard_outlined,
            l10n.appearanceLayoutTitle,
            l10n.appearanceLayoutSubtitle,
          ),
          (
            AppearancePage.shape,
            SetupHighlightPage.shape,
            Icons.rounded_corner,
            l10n.appearanceShapeTitle,
            l10n.appearanceShapeSubtitle,
          ),
        ];
    final tiles = <Widget>[
      for (final (page, highlight, icon, title, subtitle) in rows)
        ListTile(
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(subtitle),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (ref.watch(appearancePageHasNewOptionsProvider(highlight)))
                const NewFeatureTag(),
              const Icon(Icons.chevron_right),
            ],
          ),
          onTap: () => NavService.openAppearancePage(context, ref, page),
        ),
    ];
    return SettingsPageWidth(
      fill: settingsTwoColumns(context),
      child: ListView(
        // Wide panes spread the rows like Sync: two columns (Colors and
        // Layout, then Shape) or one each from three.
        children: SettingsColumns.split(context, <Widget>[
          tiles[0],
          const SettingsColumnBreak(columns: <int>{3}),
          tiles[1],
          const SettingsColumnBreak(columns: <int>{2, 3}),
          tiles[2],
          const SettingsSearchTarget(
            item: SettingsSearchItem.performanceMode,
            child: _PerformanceModeOption(),
          ),
        ]),
      ),
    );
  }
}

/// Performance Mode: Auto, On or Off (On or Off alone on desktop, which has
/// no device check). Reads and writes only through [performanceModeProvider].
class _PerformanceModeOption extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final state = ref.watch(performanceModeProvider);
    final controller = ref.read(performanceModeProvider.notifier);
    if (resolveAdaptiveContextFor(context).desktopRuntime) {
      return NavisSwitchListTile(
        key: const ValueKey<String>('performanceModeSwitch'),
        contentPadding: appearanceSwitchPadding(context),
        title: Text(l10n.performanceModeTitle),
        subtitle: Text(l10n.performanceModeDescription),
        // Auto reads as Off here: desktop has no signals to switch it on.
        value: state.preference == PerformanceModePreference.on,
        onChanged: (on) => controller.setPreference(
          on ? PerformanceModePreference.on : PerformanceModePreference.off,
        ),
      );
    }
    ButtonSegment<PerformanceModePreference> segment(
      PerformanceModePreference value,
      String text,
    ) => ButtonSegment<PerformanceModePreference>(
      value: value,
      label: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
    return AppearanceChoiceSection(
      title: l10n.performanceModeTitle,
      description: l10n.performanceModeDescription,
      note: state.preference == PerformanceModePreference.auto
          ? switch (state.reason) {
              PerformanceModeReason.weakDevice =>
                l10n.performanceModeStatusWeakDevice,
              PerformanceModeReason.thermal =>
                l10n.performanceModeStatusThermal,
              PerformanceModeReason.batterySaver =>
                l10n.performanceModeStatusBatterySaver,
              _ => l10n.performanceModeStatusFullEffects,
            }
          : null,
      selector: SegmentedButton<PerformanceModePreference>(
        key: const ValueKey<String>('performanceModeSelector'),
        showSelectedIcon: false,
        expandedInsets: EdgeInsets.zero,
        segments: <ButtonSegment<PerformanceModePreference>>[
          segment(PerformanceModePreference.auto, l10n.performanceModeAuto),
          segment(PerformanceModePreference.on, l10n.performanceModeOn),
          segment(PerformanceModePreference.off, l10n.performanceModeOff),
        ],
        selected: <PerformanceModePreference>{state.preference},
        onSelectionChanged: (selection) =>
            controller.setPreference(selection.first),
      ),
    );
  }
}

/// Nav Bar Style: Floating or Docked. The sub-line is the selected style's
/// description.
class _NavBarStyleOption extends StatelessWidget {
  const new({required this.value, required this.onChanged});

  final String value;
  final Future<void> Function(String) onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final sub = switch (value) {
      'docked' => l10n.appearanceNavBarStyleDockedSub,
      _ => l10n.appearanceNavBarStyleFloatingSub,
    };
    return AppearanceChoiceSection(
      title: l10n.appearanceNavBarStyleLabel,
      description: '${l10n.appearanceNavBarStyleSub} $sub',
      insetSelector: false,
      selector: FullWidthSegments(
        selectorKey: const ValueKey<String>('navBarStyleSelector'),
        value: AppSettingsModel.navBarStyles.contains(value)
            ? value
            : 'floating',
        segments: <(String, String, Widget?)>[
          ('floating', l10n.appearanceNavBarStyleFloating, null),
          ('docked', l10n.appearanceNavBarStyleDocked, null),
        ],
        onChanged: onChanged,
      ),
    );
  }
}

/// Nav Bar Labels (both styles): Icon Only, Labels or Classic.
class _FloatingNavLabelsOption extends StatelessWidget {
  const new({required this.value, required this.onChanged});

  final String value;
  final Future<void> Function(String) onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AppearanceChoiceSection(
      title: l10n.appearanceFloatingNavLabelsLabel,
      description: l10n.appearanceFloatingNavLabelsSub,
      insetSelector: false,
      selector: FullWidthSegments(
        selectorKey: const ValueKey<String>('floatingNavLabelsSelector'),
        value: AppSettingsModel.floatingNavLabelModes.contains(value)
            ? value
            : 'labels',
        segments: <(String, String, Widget?)>[
          ('icons', l10n.appearanceFloatingNavLabelsIcons, null),
          ('labels', l10n.appearanceFloatingNavLabelsLabels, null),
          ('classic', l10n.appearanceFloatingNavLabelsClassic, null),
        ],
        onChanged: onChanged,
      ),
    );
  }
}

/// Player Separation: how the merged nav bar and mini player rows divide.
class _PlayerSeparationOption extends StatelessWidget {
  const new({required this.value, required this.onChanged});

  final String value;
  final Future<void> Function(String) onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AppearanceChoiceSection(
      title: l10n.appearancePlayerSeparationLabel,
      description: l10n.appearancePlayerSeparationSub,
      insetSelector: false,
      selector: FullWidthSegments(
        selectorKey: const ValueKey<String>('playerSeparationSelector'),
        value: AppSettingsModel.playerSeparations.contains(value)
            ? value
            : 'none',
        segments: <(String, String, Widget?)>[
          ('divider', l10n.appearancePlayerSeparationDivider, null),
          ('plate', l10n.appearancePlayerSeparationPlate, null),
          ('none', l10n.appearancePlayerSeparationNone, null),
        ],
        onChanged: onChanged,
      ),
    );
  }
}

/// Mini Player Style: Floating, Compact or Docked. [value] is the drawn
/// [MiniDockStyle] key, [onChanged] stores one.
class _MiniPlayerStyleOption extends StatelessWidget {
  const new({
    required this.value,
    required this.dockedAllowed,
    required this.onChanged,
  });

  final String value;

  /// False under the Floating phone nav bar: the strip needs the Docked one.
  final bool dockedAllowed;
  final Future<void> Function(String) onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final style = MiniDockStyle.fromKey(value);
    final sub = switch (style) {
      MiniDockStyle.compact => l10n.appearanceMiniPlayerStyleCompactSub,
      MiniDockStyle.docked => l10n.appearanceMiniPlayerStyleDockedSub,
      MiniDockStyle.floating => l10n.appearanceMiniPlayerStyleFloatingSub,
    };
    return AppearanceChoiceSection(
      title: l10n.appearanceMiniPlayerStyleLabel,
      description: <String>[
        l10n.appearanceMiniPlayerStyleSub,
        sub,
        if (!dockedAllowed) l10n.appearanceMiniPlayerStyleDockedNeedsNavBar,
      ].join(' '),
      insetSelector: false,
      selector: FullWidthSegments(
        selectorKey: const ValueKey<String>('miniPlayerStyleSelector'),
        value: style.name,
        disabled: <String>{if (!dockedAllowed) 'docked'},
        segments: <(String, String, Widget?)>[
          ('floating', l10n.appearanceMiniPlayerStyleFloating, null),
          ('compact', l10n.appearanceMiniPlayerStyleCompact, null),
          ('docked', l10n.appearanceMiniPlayerStyleDocked, null),
        ],
        onChanged: onChanged,
      ),
    );
  }
}

/// Card Effect (Modern Now Playing, Full Cover on): Shadow or Glow.
class _NowPlayingCardEffectOption extends StatelessWidget {
  const new({
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final NowPlayingCardEffect value;

  /// False under Flat Now Playing, which draws neither effect.
  final bool enabled;
  final Future<void> Function(String) onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AppearanceChoiceSection(
      title: l10n.appearanceNowPlayingCardEffect,
      note: enabled ? null : l10n.appearanceNowPlayingCardEffectFlatNote,
      selector: SegmentedButton<String>(
        key: const ValueKey<String>('nowPlayingCardEffectSelector'),
        showSelectedIcon: false,
        expandedInsets: EdgeInsets.zero,
        segments: <ButtonSegment<String>>[
          ButtonSegment<String>(
            value: NowPlayingCardEffect.shadow.storageKey,
            label: Text(l10n.appearanceNowPlayingCardEffectShadow),
          ),
          ButtonSegment<String>(
            value: NowPlayingCardEffect.glow.storageKey,
            label: Text(l10n.appearanceNowPlayingCardEffectGlow),
          ),
        ],
        selected: <String>{value.storageKey},
        onSelectionChanged: enabled
            ? (selection) => onChanged(selection.first)
            : null,
      ),
    );
  }
}

/// Title Alignment (phone Now Playing): Centred or Aligned (each line at the
/// edge of its own script).
class _NowPlayingTitleAlignOption extends StatelessWidget {
  const new({required this.value, required this.onChanged});

  final String value;
  final Future<void> Function(String) onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    ButtonSegment<String> segment(String key, String text, IconData icon) =>
        ButtonSegment<String>(
          value: key,
          icon: Icon(icon),
          label: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
        );
    return AppearanceChoiceSection(
      title: l10n.appearanceNowPlayingTitleAlign,
      selector: SegmentedButton<String>(
        key: const ValueKey<String>('nowPlayingTitleAlignSelector'),
        showSelectedIcon: false,
        expandedInsets: EdgeInsets.zero,
        segments: <ButtonSegment<String>>[
          segment(
            'center',
            l10n.appearanceNowPlayingTitleAlignCenter,
            Icons.format_align_center,
          ),
          segment(
            'start',
            l10n.appearanceNowPlayingTitleAlignStart,
            Icons.format_align_left,
          ),
        ],
        selected: <String>{value},
        onSelectionChanged: (selection) => onChanged(selection.first),
      ),
    );
  }
}

/// Lyrics Style (desktop): Cover or Immersive.
class _LyricsModeStyleOption extends StatelessWidget {
  const new({required this.value, required this.onChanged});

  final String value;
  final Future<void> Function(String) onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final sub = value == 'immersive'
        ? l10n.appearanceLyricsModeStyleImmersiveSub
        : l10n.appearanceLyricsModeStyleCoverStaysSub;
    ButtonSegment<String> segment(String key, String text, IconData icon) =>
        ButtonSegment<String>(
          value: key,
          icon: Icon(icon),
          label: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
        );
    return AppearanceChoiceSection(
      title: l10n.appearanceLyricsModeStyleLabel,
      description:
          '${l10n.appearanceLyricsModeStyleSub} $sub${isDesktopRuntime ? ' ${l10n.appearanceDesktopWideNote}' : ''}',
      selector: SegmentedButton<String>(
        key: const ValueKey<String>('lyricsModeStyleSelector'),
        showSelectedIcon: false,
        expandedInsets: EdgeInsets.zero,
        segments: <ButtonSegment<String>>[
          segment(
            'coverStays',
            l10n.appearanceLyricsModeStyleCoverStays,
            Icons.photo_size_select_large,
          ),
          segment(
            'immersive',
            l10n.appearanceLyricsModeStyleImmersive,
            Icons.blur_on,
          ),
        ],
        selected: <String>{value},
        onSelectionChanged: (selection) => onChanged(selection.first),
      ),
    );
  }
}

/// Waveform Seek Bar: On or Off. Performance Mode turns the waveform off
/// without touching the stored choice.
class _WaveformSeekBarOption extends StatelessWidget {
  const new({
    required this.value,
    required this.performanceActive,
    required this.onChanged,
  });

  final String value;
  final bool performanceActive;
  final Future<void> Function(String) onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AppearanceChoiceSection(
      title: l10n.appearanceWaveformSeekBarLabel,
      description: performanceActive
          ? l10n.appearanceDynamicAlbumColorPerformanceSub
          : l10n.appearanceWaveformSeekBarSub,
      selector: SegmentedButton<String>(
        key: const ValueKey<String>('waveformSeekBarSelector'),
        showSelectedIcon: false,
        expandedInsets: EdgeInsets.zero,
        segments: <ButtonSegment<String>>[
          for (final (key, text) in <(String, String)>[
            ('always', l10n.appearanceWaveformModeOn),
            ('off', l10n.appearanceWaveformModeOff),
          ])
            ButtonSegment<String>(
              value: key,
              label: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
        ],
        selected: <String>{value},
        onSelectionChanged: (selection) => onChanged(selection.first),
      ),
    );
  }
}

/// Waveform Style: Bars, Mirrored or Smooth. Travels with a Look.
class _WaveformStyleOption extends StatelessWidget {
  const new({required this.value, required this.onChanged});

  final String value;
  final Future<void> Function(String) onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AppearanceChoiceSection(
      title: l10n.appearanceWaveformStyleLabel,
      selector: SegmentedButton<String>(
        key: const ValueKey<String>('waveformStyleSelector'),
        showSelectedIcon: false,
        expandedInsets: EdgeInsets.zero,
        segments: <ButtonSegment<String>>[
          for (final (key, text) in <(String, String)>[
            ('bars', l10n.appearanceWaveformStyleBars),
            ('mirrored', l10n.appearanceWaveformStyleMirrored),
            ('smooth', l10n.appearanceWaveformStyleSmooth),
          ])
            ButtonSegment<String>(
              value: key,
              label: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
        ],
        selected: <String>{value},
        onSelectionChanged: (selection) => onChanged(selection.first),
      ),
    );
  }
}

/// Now Playing layouts the screen can render.
const List<String> _builtNowPlayingLayouts = <String>[
  'classic',
  'coverFirst',
  'upNext',
];

/// Now Playing Layout: Classic, Modern (stored as `coverFirst`) or Cover with
/// What's Next.
class _NowPlayingLayoutOption extends StatelessWidget {
  const new({required this.value, required this.onChanged});

  final String value;
  final Future<void> Function(String) onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final adaptive = resolveAdaptiveContextFor(context);
    final desktop = isDesktopRuntime;
    // Cover with What's Next is retired where the phone-style body runs (QU1): three layouts there.
    final layouts = <String>[
      for (final key in _builtNowPlayingLayouts)
        if (key != 'upNext' ||
            !nowPlayingUpNextRetired(
              adaptive,
              bodyWidth: MediaQuery.sizeOf(context).width,
            ))
          key,
    ];
    final shown = layouts.contains(value) ? value : 'coverFirst';
    // Layout names do not fit as segments on a phone (long names clip), so a
    // radio list, like Mini Player Progress, with each layout's own sub.
    final copy = <String, (String, String)>{
      'classic': (
        l10n.appearanceNowPlayingLayoutClassic,
        desktop
            ? l10n.appearanceNowPlayingLayoutClassicSubDesktop
            : l10n.appearanceNowPlayingLayoutClassicSub,
      ),
      'coverFirst': (
        l10n.appearanceNowPlayingLayoutModern,
        desktop
            ? l10n.appearanceNowPlayingLayoutModernSubDesktop
            : l10n.appearanceNowPlayingLayoutModernSub,
      ),
      'upNext': (
        l10n.appearanceNowPlayingLayoutUpNext,
        desktop
            ? l10n.appearanceNowPlayingLayoutUpNextSubDesktop
            : l10n.appearanceNowPlayingLayoutUpNextSub,
      ),
    };
    return AppearanceChoiceSection(
      title: l10n.appearanceNowPlayingLayoutLabel,
      description: desktop
          ? '${l10n.appearanceNowPlayingLayoutSub} ${l10n.appearanceDesktopWideNote}'
          : l10n.appearanceNowPlayingLayoutSub,
      selector: RadioGroup<String>(
        key: const ValueKey<String>('nowPlayingLayoutSelector'),
        groupValue: shown,
        onChanged: (v) {
          if (v != null) onChanged(v);
        },
        child: Column(
          children: <Widget>[
            for (final key in layouts)
              RadioListTile<String>(
                key: ValueKey<String>('nowPlayingLayout-$key'),
                contentPadding: EdgeInsets.zero,
                value: key,
                title: Text(copy[key]!.$1),
                subtitle: key == 'coverFirst'
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(copy[key]!.$2),
                          Text(l10n.appearanceNowPlayingLayoutModernHint),
                        ],
                      )
                    : Text(copy[key]!.$2),
              ),
          ],
        ),
      ),
    );
  }
}

/// Mini Player Progress: where the song position shows on the phone dock.
class _MiniPlayerProgressOption extends StatelessWidget {
  const new({required this.value, required this.onChanged});

  final String value;
  final Future<void> Function(String) onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final copy = <String, (String, String)>{
      'ring': (
        l10n.appearanceMiniPlayerProgressRing,
        l10n.appearanceMiniPlayerProgressRingSub,
      ),
      'edgeLine': (
        l10n.appearanceMiniPlayerProgressEdgeLine,
        l10n.appearanceMiniPlayerProgressEdgeLineSub,
      ),
      'fill': (
        l10n.appearanceMiniPlayerProgressFill,
        l10n.appearanceMiniPlayerProgressFillSub,
      ),
      'coverRing': (
        l10n.appearanceMiniPlayerProgressCoverRing,
        l10n.appearanceMiniPlayerProgressCoverRingSub,
      ),
      'off': (
        l10n.appearanceMiniPlayerProgressOff,
        l10n.appearanceMiniPlayerProgressOffSub,
      ),
    };
    return AppearanceChoiceSection(
      title: l10n.appearanceMiniPlayerProgressLabel,
      description: l10n.appearanceMiniPlayerProgressSub,
      selector: RadioGroup<String>(
        key: const ValueKey<String>('miniPlayerProgressSelector'),
        groupValue: value,
        onChanged: (v) {
          if (v != null) onChanged(v);
        },
        child: Column(
          children: <Widget>[
            for (final key in AppSettingsModel.miniPlayerProgressStyles)
              RadioListTile<String>(
                key: ValueKey<String>('miniPlayerProgress-$key'),
                contentPadding: EdgeInsets.zero,
                value: key,
                title: Text(copy[key]!.$1),
                subtitle: Text(copy[key]!.$2),
              ),
          ],
        ),
      ),
    );
  }
}

/// One Appearance page's controls, in the order of its board.
class _AppearancePageBody extends ConsumerWidget {
  const new({required this.page, this.focus});

  final AppearancePage page;
  final SettingsSearchItem? focus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final values = _appearanceValues(context, ref);
    final sections = switch (page) {
      AppearancePage.shape => _shape(context, ref, values),
      AppearancePage.layout => _layout(context, ref, values),
      AppearancePage.colors => _colors(context, ref, values),
    };
    return AppearanceVisitScope(
      child: SettingsPageWidth(
        // The preview column takes the whole page column.
        fill: true,
        child: AppearanceLookBarHost(
          child: SectionPreviewScrollView(
            sections: sections,
            // A search result opens at its row: build every section to find it.
            scrollCacheExtent: focus != null
                ? const ScrollCacheExtent.pixels(20000)
                : null,
          ),
        ),
      ),
    );
  }

  List<PreviewSection> _colors(
    BuildContext context,
    WidgetRef ref,
    _AppearanceValues values,
  ) {
    final _AppearanceValues(
      :l10n,
      :theme,
      :currentMode,
      :currentSeed,
      :currentStyle,
      :previewSeed,
      :previewBrightness,
      :previewOled,
      :autoSource,
      :dynamicAlbumColorEnabled,
      :customPresets,
      :options,
    ) = values;

    const stage = MiniScreenPreviewStage();
    final performanceActive = ref.watch(performanceModeActiveProvider);
    return <PreviewSection>[
      PreviewSection(
        label: l10n.appearanceLooksLabel,
        stage: stage,
        children: <Widget>[
          const AppearanceLooksOption(),
          const SizedBox(height: NavisSpace.xl),
        ],
      ),
      PreviewSection(
        label: l10n.appearanceThemeModeLabel,
        stage: stage,
        children: <Widget>[
          SettingsSearchTarget(
            item: SettingsSearchItem.themeMode,
            chooses: (opt) =>
                themeModeOptions(l10n).any((e) => e.$2 == opt) ? opt : null,
            child: AppearanceHeading(title: l10n.appearanceThemeModeLabel),
          ),
          ThemeModeSelector(
            currentMode: currentMode,
            onChanged: (mode) async {
              final db = ref.read(navisDatabaseProvider);
              await db.appSettingsDao.updateThemeMode(mode);
            },
          ),
          ...options.buildAll(const <AppearanceOptionKind>[
            AppearanceOptionKind.oledForAuto,
          ]),
          AutoThemeSourceOption(
            visible: currentMode == 'system',
            source: autoSource,
            window: ref.watch(autoDarkScheduleProvider),
            onSourceChanged: (source) async {
              final db = ref.read(navisDatabaseProvider);
              await db.appSettingsDao.updateAutoTheme(source: source);
            },
            onWindowChanged: (window) async {
              final db = ref.read(navisDatabaseProvider);
              await db.appSettingsDao.updateAutoTheme(
                darkStartMinutes: window.startMinutes,
                darkEndMinutes: window.endMinutes,
              );
            },
          ),
          AutoLooksOption(
            visible: currentMode == 'system',
            looks: ref.watch(
              appearanceLooksControllerProvider.select((s) => s.looks),
            ),
            enabled: ref.watch(autoLooksEnabledProvider),
            lightId: ref.watch(autoLightLookIdProvider),
            darkId: ref.watch(autoDarkLookIdProvider),
            onEnabledChanged: (enabled) async {
              final db = ref.read(navisDatabaseProvider);
              await db.appSettingsDao.updateAutoLooks(enabled: enabled);
            },
            onLightChanged: (id) async {
              final db = ref.read(navisDatabaseProvider);
              await db.appSettingsDao.updateAutoLooks(lightLookId: id ?? '');
            },
            onDarkChanged: (id) async {
              final db = ref.read(navisDatabaseProvider);
              await db.appSettingsDao.updateAutoLooks(darkLookId: id ?? '');
            },
          ),
          const SizedBox(height: NavisSpace.xl),
        ],
      ),
      PreviewSection(
        label: l10n.appearanceColorStyleLabel,
        stage: stage,
        children: <Widget>[
          ColorStyleOption(
            currentStyle: currentStyle,
            seed: previewSeed,
            brightness: previewBrightness,
            oled: previewOled,
            onChanged: (style) async {
              final db = ref.read(navisDatabaseProvider);
              await db.appSettingsDao.updateColorStyle(style.storageKey);
            },
          ),
        ],
      ),
      PreviewSection(
        label: l10n.appearanceColorSchemeLabel,
        stage: stage,
        children: <Widget>[
          SettingsSearchTarget(
            item: SettingsSearchItem.colorScheme,
            child: AppearanceHeading(
              title: l10n.appearanceColorSchemeLabel,
              topPadding: NavisSpace.md,
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: AppearanceLayout.gutterOf(context),
              vertical: 8,
            ),
            child: Text(
              l10n.appearanceColorSchemeSub,
              style: appearanceDescriptionStyle(context),
            ),
          ),
          ColorSchemeGrid(
            currentSeed: currentSeed,
            style: currentStyle,
            dynamicAlbumColorEnabled: dynamicAlbumColorEnabled,
            customPresets: customPresets,
            onSelected: (seed) async {
              final db = ref.read(navisDatabaseProvider);
              await db.appSettingsDao.updateColorSchemeSeed(
                _normalizeColorSchemeSeed(seed),
              );
            },
            onCustomColorPicked: (colorValue) async {
              final db = ref.read(navisDatabaseProvider);
              await db.appSettingsDao.updateColorSchemeSeed(
                _normalizeColorSchemeSeed(colorValue),
              );
            },
            onSavePreset: (colorValue) async {
              if (_normalizeColorSchemeSeed(colorValue) == null) return;
              final db = ref.read(navisDatabaseProvider);
              final updated = {
                ...customPresets,
                colorValue,
              }.toList(growable: false);
              await db.appSettingsDao.updateCustomColorPresets(
                jsonEncode(updated),
              );
            },
            onDeletePreset: (colorValue) async {
              final confirmed = await showConfirmDialog(
                context,
                title: l10n.appearanceColorDeletePreset,
                message: l10n.appearanceColorDeletePresetConfirm,
                confirmLabel: l10n.appearanceColorDeletePreset,
              );
              if (!confirmed || !context.mounted) return;
              final db = ref.read(navisDatabaseProvider);
              final updated = List<int>.from(customPresets)..remove(colorValue);
              await db.appSettingsDao.updateCustomColorPresets(
                updated.isEmpty ? null : jsonEncode(updated),
              );
              if (currentSeed == colorValue) {
                await db.appSettingsDao.updateColorSchemeSeed(null);
              }
            },
          ),
          SettingsSearchTarget(
            item: SettingsSearchItem.controlColor,
            child: options.build(AppearanceOptionKind.controlColor),
          ),
        ],
      ),
      PreviewSection(
        label: l10n.appearanceDynamicAlbumColorLabel,
        stage: stage,
        children: <Widget>[
          NavisSwitchListTile(
            contentPadding: appearanceSwitchPadding(context),
            title: Text(l10n.appearanceDynamicAlbumColorLabel),
            subtitle: Text(
              performanceActive
                  ? l10n.appearanceDynamicAlbumColorPerformanceSub
                  : l10n.appearanceDynamicAlbumColorSub,
            ),
            value: dynamicAlbumColorEnabled,
            onChanged: (enabled) async {
              final db = ref.read(navisDatabaseProvider);
              await db.appSettingsDao.updateDynamicAlbumColorEnabled(
                enabled: enabled,
              );
            },
          ),
        ],
      ),
      PreviewSection(
        label: l10n.appearanceColorTuningLabel,
        stage: stage,
        children: options.buildAll(const <AppearanceOptionKind>[
          AppearanceOptionKind.colorTuning,
        ]),
      ),
      PreviewSection(
        label: l10n.appearanceNightScheduleLabel,
        stage: stage,
        children: options.buildAll(const <AppearanceOptionKind>[
          AppearanceOptionKind.nightSchedule,
        ]),
      ),
      PreviewSection(
        label: l10n.appearanceAlbumArtShadeLabel,
        stage: const AlbumArtShadePreviewStage(),
        children: <Widget>[options.buildAlbumArtShade()],
      ),
    ];
  }

  List<PreviewSection> _layout(
    BuildContext context,
    WidgetRef ref,
    _AppearanceValues values,
  ) {
    final _AppearanceValues(:l10n, :theme, :options) = values;
    final dao = ref.read(navisDatabaseProvider).appSettingsDao;
    final waveformMode = ref.watch(
      appSettingsProvider.select(
        (s) => s.asData?.value.waveformSeekBar ?? 'always',
      ),
    );
    final miniPlayer = showsMiniPlayerStyleRow(context);
    final phoneNavBar = showsNavBarStyleRow(context);
    final miniPlayerStyle = ref.watch(
      appSettingsProvider.select(
        (s) =>
            s.asData?.value.miniPlayerStyleFor(phoneNavBar: phoneNavBar) ??
            'floating',
      ),
    );
    final nowPlayingLayout = ref.watch(
      appSettingsProvider.select(
        (s) => s.asData?.value.nowPlayingLayout ?? 'coverFirst',
      ),
    );
    final fullCover = ref.watch(
      appSettingsProvider.select(
        (s) => s.asData?.value.nowPlayingFullCover ?? false,
      ),
    );

    return <PreviewSection>[
      PreviewSection(
        label: l10n.appearanceSectionNowPlaying,
        stage: const NowPlayingLayoutPreviewStage(),
        children: <Widget>[
          SettingsSearchTarget(
            item: SettingsSearchItem.nowPlayingLayout,
            child: _NowPlayingLayoutOption(
              value: nowPlayingLayout,
              onChanged: dao.updateNowPlayingLayout,
            ),
          ),
          // Modern only, on the shells that stack the cover over the title.
          if (miniPlayer && nowPlayingLayout == 'coverFirst') ...<Widget>[
            SettingsSearchTarget(
              item: SettingsSearchItem.nowPlayingFullCover,
              child: NavisSwitchListTile(
                key: const ValueKey<String>('nowPlayingFullCoverSwitch'),
                contentPadding: appearanceSwitchPadding(context),
                title: Text(l10n.appearanceNowPlayingFullCoverLabel),
                subtitle: Text(l10n.appearanceNowPlayingFullCoverSub),
                value: fullCover,
                onChanged: (enabled) =>
                    dao.updateNowPlayingFullCover(enabled: enabled),
              ),
            ),
            if (fullCover)
              SettingsSearchTarget(
                item: SettingsSearchItem.nowPlayingCardEffect,
                child: _NowPlayingCardEffectOption(
                  value: ref.watch(
                    appSettingsProvider.select(
                      (s) =>
                          s.asData?.value.nowPlayingCardEffect ??
                          NowPlayingCardEffect.shadow,
                    ),
                  ),
                  enabled:
                      !(ref.watch(flatSurfacesProvider) &&
                          ref.watch(flatAreasProvider).nowPlaying),
                  onChanged: dao.updateNowPlayingCardEffect,
                ),
              ),
            SettingsSearchTarget(
              item: SettingsSearchItem.nowPlayingPushStatusBar,
              child: NavisSwitchListTile(
                key: const ValueKey<String>('nowPlayingPushStatusBarSwitch'),
                contentPadding: appearanceSwitchPadding(context),
                title: Text(l10n.appearanceNowPlayingPushStatusBarLabel),
                subtitle: Text(l10n.appearanceNowPlayingPushStatusBarSub),
                value: ref.watch(
                  appSettingsProvider.select(
                    (s) => s.asData?.value.nowPlayingPushStatusBar ?? false,
                  ),
                ),
                onChanged: (enabled) =>
                    dao.updateNowPlayingPushStatusBar(enabled: enabled),
              ),
            ),
          ],
          // The phone player reads it; the desktop shell has no phone body.
          if (showsMiniPlayerStyleRow(context))
            SettingsSearchTarget(
              item: SettingsSearchItem.nowPlayingTitleAlign,
              child: _NowPlayingTitleAlignOption(
                value: ref.watch(
                  appSettingsProvider.select(
                    (s) => s.asData?.value.nowPlayingTitleAlign ?? 'center',
                  ),
                ),
                onChanged: dao.updateNowPlayingTitleAlign,
              ),
            ),
          if (showsLyricsModeStyleRow(context))
            SettingsSearchTarget(
              item: SettingsSearchItem.lyricsModeStyle,
              child: _LyricsModeStyleOption(
                value: ref.watch(
                  appSettingsProvider.select(
                    (s) => s.asData?.value.lyricsModeStyle ?? 'coverStays',
                  ),
                ),
                onChanged: dao.updateLyricsModeStyle,
              ),
            ),
          if (waveformPlatformSupported) ...[
            SettingsSearchTarget(
              item: SettingsSearchItem.waveformSeekBar,
              child: _WaveformSeekBarOption(
                value: ref.watch(
                  appSettingsProvider.select(
                    (s) => s.asData?.value.waveformSeekBar ?? 'always',
                  ),
                ),
                performanceActive: ref.watch(performanceModeActiveProvider),
                onChanged: dao.updateWaveformSeekBar,
              ),
            ),
            if (waveformMode != 'off') ...[
              SettingsSearchTarget(
                item: SettingsSearchItem.waveformStyle,
                child: _WaveformStyleOption(
                  value: ref.watch(
                    appSettingsProvider.select(
                      (s) => s.asData?.value.waveformStyle ?? 'bars',
                    ),
                  ),
                  onChanged: dao.updateWaveformStyle,
                ),
              ),
              SettingsSearchTarget(
                item: SettingsSearchItem.waveformShowHandle,
                child: NavisSwitchListTile(
                  key: const ValueKey<String>('waveformShowHandleSwitch'),
                  contentPadding: appearanceSwitchPadding(context),
                  title: Text(l10n.appearanceWaveformShowHandleLabel),
                  subtitle: Text(l10n.appearanceWaveformShowHandleSub),
                  value: ref.watch(
                    appSettingsProvider.select(
                      (s) => s.asData?.value.waveformShowHandle ?? false,
                    ),
                  ),
                  onChanged: (enabled) =>
                      dao.updateWaveformShowHandle(enabled: enabled),
                ),
              ),
            ],
          ],
          ...options.buildAll(const <AppearanceOptionKind>[
            AppearanceOptionKind.nowPlayingBackground,
          ]),
        ],
      ),
      // The styled bottom bar exists on the phone shell only.
      if (phoneNavBar)
        PreviewSection(
          label: l10n.appearanceNavigationCaption,
          stage: const MiniPlayerPreviewStage(),
          children: <Widget>[
            SettingsSearchTarget(
              item: SettingsSearchItem.navBarStyle,
              child: _NavBarStyleOption(
                value: ref.watch(
                  appSettingsProvider.select(
                    (s) => s.asData?.value.navBarStyle ?? 'floating',
                  ),
                ),
                onChanged: dao.updateNavBarStyle,
              ),
            ),
            SettingsSearchTarget(
              item: SettingsSearchItem.floatingNavLabels,
              child: _FloatingNavLabelsOption(
                value: ref.watch(
                  appSettingsProvider.select(
                    (s) => s.asData?.value.floatingNavLabels ?? 'labels',
                  ),
                ),
                onChanged: dao.updateFloatingNavLabels,
              ),
            ),
            if (showsPlayerSeparationRow(
              context,
              navBarStyle: ref.watch(
                appSettingsProvider.select(
                  (s) => s.asData?.value.navBarStyle ?? 'floating',
                ),
              ),
              miniPlayerStyle: miniPlayerStyle,
            ))
              SettingsSearchTarget(
                item: SettingsSearchItem.playerSeparation,
                child: _PlayerSeparationOption(
                  value: ref.watch(
                    appSettingsProvider.select(
                      (s) => s.asData?.value.playerSeparation ?? 'none',
                    ),
                  ),
                  onChanged: dao.updatePlayerSeparation,
                ),
              ),
            SettingsSearchTarget(
              item: SettingsSearchItem.navHideOnScroll,
              child: NavisSwitchListTile(
                key: const ValueKey<String>('navHideOnScrollSwitch'),
                contentPadding: appearanceSwitchPadding(context),
                title: Text(l10n.appearanceNavHideOnScrollLabel),
                subtitle: Text(l10n.appearanceNavHideOnScrollSub),
                value: ref.watch(
                  appSettingsProvider.select(
                    (s) => s.asData?.value.navHideOnScroll ?? false,
                  ),
                ),
                onChanged: dao.updateNavHideOnScroll,
              ),
            ),
          ],
        ),
      // Style and Progress belong to the touch dock; the art shape is also
      // read by the desktop Mini Player window.
      PreviewSection(
        label: l10n.appearanceMiniPlayerCaption,
        stage: const MiniPlayerPreviewStage(),
        children: <Widget>[
          if (miniPlayer) ...<Widget>[
            SettingsSearchTarget(
              item: SettingsSearchItem.miniPlayerStyle,
              child: _MiniPlayerStyleOption(
                value: miniPlayerStyle,
                dockedAllowed:
                    !phoneNavBar ||
                    ref.watch(
                      appSettingsProvider.select(
                        (s) => s.asData?.value.navBarStyle == 'docked',
                      ),
                    ),
                onChanged: dao.updateMiniPlayerStyle,
              ),
            ),
            SettingsSearchTarget(
              item: SettingsSearchItem.miniPlayerProgress,
              child: _MiniPlayerProgressOption(
                value: ref.watch(
                  appSettingsProvider.select(
                    (s) => s.asData?.value.miniPlayerProgress ?? 'ring',
                  ),
                ),
                onChanged: dao.updateMiniPlayerProgress,
              ),
            ),
          ],
          SettingsSearchTarget(
            item: SettingsSearchItem.miniPlayerArtShape,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: _artShapeRows(
                context,
                label: isDesktopRuntime
                    ? l10n.appearanceMiniPlayerArtShapeDesktopLabel
                    : l10n.appearanceMiniPlayerArtShapeLabel,
                sub: isDesktopRuntime
                    ? l10n.appearanceMiniPlayerArtShapeDesktopSub
                    : l10n.appearanceMiniPlayerArtShapeSub,
                value: ref.watch(miniPlayerArtShapeProvider),
                onChanged: dao.updateMiniPlayerArtShape,
              ),
            ),
          ),
        ],
      ),
      PreviewSection(
        label: l10n.appearanceDensityLabel,
        stage: const DensityRowsPreviewStage(),
        children: options.buildAll(const <AppearanceOptionKind>[
          AppearanceOptionKind.density,
        ]),
      ),
      PreviewSection(
        label: l10n.appearanceSectionArtwork,
        stage: const GridPreviewStage(),
        children: <Widget>[
          SettingsSearchTarget(
            item: SettingsSearchItem.artworkSize,
            child: AppearanceHeading(
              title: l10n.appearanceArtworkSizeLabel,
              topPadding: NavisSpace.md,
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: AppearanceLayout.gutterOf(context),
              vertical: 4,
            ),
            child: Text(
              l10n.appearanceArtworkSizeSub,
              style: appearanceDescriptionStyle(context),
            ),
          ),
          _ArtworkSizeSelector(
            current: ref.watch(gridArtworkSizeProvider),
            onChanged: (density) => dao.updateGridArtworkSize(density.name),
          ),
          SettingsSearchTarget(
            item: SettingsSearchItem.artistView,
            child: AppearanceHeading(
              title: l10n.appearanceArtistViewModeLabel,
              topPadding: NavisSpace.md,
            ),
          ),
          FullWidthSegments(
            value: ref.watch(artistViewModeProvider),
            segments: <(String, String, Widget?)>[
              ('list', l10n.appearanceArtistViewModeList, null),
              ('grid', l10n.appearanceArtistViewModeGrid, null),
            ],
            onChanged: dao.updateArtistViewMode,
          ),
          const SizedBox(height: NavisSpace.sm),
        ],
      ),
    ];
  }

  /// A shape row: heading, one-line description and the Square, Rounded and
  /// Circle selector.
  List<Widget> _artShapeRows(
    BuildContext context, {
    required String label,
    required String sub,
    required String value,
    required Future<void> Function(String) onChanged,
    bool includeCircle = true,
  }) => <Widget>[
    AppearanceHeading(title: label, topPadding: NavisSpace.md),
    Padding(
      padding: EdgeInsets.symmetric(
        horizontal: AppearanceLayout.gutterOf(context),
      ),
      child: Text(sub, style: appearanceDescriptionStyle(context)),
    ),
    _ShapeSelector(
      value: value,
      includeCircle: includeCircle,
      onChanged: onChanged,
    ),
  ];

  List<PreviewSection> _shape(
    BuildContext context,
    WidgetRef ref,
    _AppearanceValues values,
  ) {
    final _AppearanceValues(:l10n, :theme, :options) = values;
    final dao = ref.read(navisDatabaseProvider).appSettingsDao;

    PreviewSection artSection({
      required SettingsSearchItem item,
      required String label,
      required String sub,
      required Widget stage,
      required String value,
      required Future<void> Function(String) onChanged,
      bool includeCircle = true,
    }) => PreviewSection(
      label: label,
      stage: stage,
      children: <Widget>[
        SettingsSearchTarget(
          item: item,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _artShapeRows(
              context,
              label: label,
              sub: sub,
              value: value,
              includeCircle: includeCircle,
              onChanged: onChanged,
            ),
          ),
        ),
      ],
    );

    return <PreviewSection>[
      PreviewSection(
        label: l10n.appearanceCornerStyleLabel,
        stage: const ShapesPreviewStage(),
        children: <Widget>[
          SettingsSearchTarget(
            item: SettingsSearchItem.cornerStyle,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: options.buildAll(const <AppearanceOptionKind>[
                AppearanceOptionKind.cornerStyle,
              ]),
            ),
          ),
        ],
      ),
      artSection(
        item: SettingsSearchItem.nowPlayingArtShape,
        label: l10n.appearanceNpArtShapeLabel,
        sub: isDesktopRuntime
            ? l10n.appearanceNpArtShapeDesktopSub
            : l10n.appearanceNpArtShapeSub,
        stage: const NowPlayingArtPreviewStage(),
        value: ref.watch(nowPlayingArtShapeProvider),
        onChanged: dao.updateNowPlayingArtShape,
      ),
      artSection(
        item: SettingsSearchItem.coverArtShape,
        label: l10n.appearanceCoverArtShapeSubLabel,
        sub: l10n.appearanceCoverArtShapeSub,
        stage: const ArtGridPreviewStage(),
        value: ref.watch(coverArtShapeProvider),
        includeCircle: false,
        onChanged: dao.updateCoverArtShape,
      ),
      artSection(
        item: SettingsSearchItem.artistCardShape,
        label: l10n.appearanceArtistCardShapeLabel,
        sub: l10n.appearanceArtistCardShapeSub,
        stage: const ArtGridPreviewStage(),
        value: ref.watch(artistCardShapeProvider),
        onChanged: dao.updateArtistCardShape,
      ),
      PreviewSection(
        label: l10n.appearanceFlatSurfacesLabel,
        stage: const FlatPreviewStage(),
        children: <Widget>[
          SettingsSearchTarget(
            item: SettingsSearchItem.flatSurfaces,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: options.buildAll(const <AppearanceOptionKind>[
                AppearanceOptionKind.flatSurfaces,
              ]),
            ),
          ),
          const SizedBox(height: NavisSpace.xs),
        ],
      ),
    ];
  }
}

/// What the Appearance controls read, shared by every page so the Looks
/// option set stays the same wherever a control sits.
class _AppearanceValues {
  const new({
    required this.l10n,
    required this.theme,
    required this.currentMode,
    required this.currentSeed,
    required this.currentStyle,
    required this.previewSeed,
    required this.previewBrightness,
    required this.previewOled,
    required this.autoSource,
    required this.dynamicAlbumColorEnabled,
    required this.customPresets,
    required this.options,
  });

  final AppLocalizations l10n;
  final ThemeData theme;
  final String currentMode;
  final int? currentSeed;
  final NavisColorStyle currentStyle;
  final Color previewSeed;
  final Brightness previewBrightness;
  final bool previewOled;
  final String autoSource;
  final bool dynamicAlbumColorEnabled;
  final List<int> customPresets;
  final AppearanceOptionSet options;
}

/// Reads everything the Appearance pages show from the providers.
_AppearanceValues _appearanceValues(BuildContext context, WidgetRef ref) {
  final l10n = AppLocalizations.of(context)!;
  final currentMode = ref.watch(themeModeProvider);
  final currentSeed = ref.watch(colorSchemeSeedProvider);
  final currentStyle = ref.watch(colorStyleProvider);
  final previewSeed = resolveColorSchemeSeedColor(
    ref.watch(effectiveColorSchemeSeedProvider),
  );
  final autoSource = ref.watch(autoThemeSourceProvider);
  final previewBrightness = switch (currentMode) {
    'light' => Brightness.light,
    'system' => switch (ref.watch(effectiveDarkProvider)) {
      true => Brightness.dark,
      false => Brightness.light,
      null => MediaQuery.platformBrightnessOf(context),
    },
    _ => Brightness.dark,
  };
  final oledForAuto = ref.watch(oledForAutoProvider);
  final previewOled =
      currentMode == 'oled' ||
      (currentMode == 'system' &&
          oledForAuto &&
          previewBrightness == Brightness.dark);
  final dynamicAlbumColorEnabled = ref.watch(dynamicAlbumColorEnabledProvider);
  final customPresetsAsync = ref.watch(customColorPresetsProvider);
  final customPresets = customPresetsAsync.asData?.value ?? <int>[];
  final theme = Theme.of(context);
  final tuningState = ref.watch(colorTuningControllerProvider);
  final options = AppearanceOptionSet(
    oledForAutoVisible: currentMode == 'system',
    oledForAuto: oledForAuto,
    onOledForAutoChanged: (enabled) async {
      final db = ref.read(navisDatabaseProvider);
      await db.appSettingsDao.updateOledForAuto(enabled: enabled);
    },
    nightSchedule: ref.watch(nightScheduleProvider),
    userStyle: currentStyle,
    now: ref.watch(nowProvider)(),
    onNightScheduleChanged: (schedule) async {
      final db = ref.read(navisDatabaseProvider);
      await db.appSettingsDao.updateNightSchedule(
        enabled: schedule.enabled,
        startMinutes: schedule.startMinutes,
        endMinutes: schedule.endMinutes,
      );
    },
    flatSurfaces: ref.watch(flatSurfacesProvider),
    onFlatSurfacesChanged: (enabled) async {
      final db = ref.read(navisDatabaseProvider);
      await db.appSettingsDao.updateFlatSurfaces(enabled: enabled);
    },
    flatAreas: ref.watch(flatAreasProvider),
    onFlatAreasChanged: (areas) async {
      final db = ref.read(navisDatabaseProvider);
      await db.appSettingsDao.updateFlatAreas(areas.bits);
    },
    albumArtShade: ref.watch(albumArtShadeProvider),
    onAlbumArtShadeChanged: (enabled) async {
      final db = ref.read(navisDatabaseProvider);
      await db.appSettingsDao.updateAlbumArtShade(enabled: enabled);
    },
    albumArtColoredShade: ref.watch(albumArtColoredShadeProvider),
    onAlbumArtColoredShadeChanged: (enabled) async {
      final db = ref.read(navisDatabaseProvider);
      await db.appSettingsDao.updateAlbumArtColoredShade(enabled: enabled);
    },
    cornerStyle: ref.watch(cornerStyleProvider),
    onCornerStyleChanged: (style) async {
      final db = ref.read(navisDatabaseProvider);
      await db.appSettingsDao.updateCornerStyle(style.name);
    },
    density: ref.watch(densityProvider),
    onDensityChanged: (density) async {
      final db = ref.read(navisDatabaseProvider);
      await db.appSettingsDao.updateDensity(density);
    },
    nowPlayingBackground: ref.watch(nowPlayingBackgroundProvider),
    onNowPlayingBackgroundChanged: (background) async {
      final db = ref.read(navisDatabaseProvider);
      await db.appSettingsDao.updateNowPlayingBackground(background.storageKey);
    },
    controlColor: tuningState.tuning.controls,
    onControlColorChanged: (controls) => unawaited(
      ref
          .read(colorTuningControllerProvider.notifier)
          .commit(tuningState.tuning.copyWith(controls: controls)),
    ),
    colorTuning: tuningState.tuning,
    onOpenColorTuning: (anchor) => unawaited(_openColorTuning(anchor, ref)),
    previewBrightness: previewBrightness,
    previewOled: previewOled,
  );
  return _AppearanceValues(
    l10n: l10n,
    theme: theme,
    currentMode: currentMode,
    currentSeed: currentSeed,
    currentStyle: currentStyle,
    previewSeed: previewSeed,
    previewBrightness: previewBrightness,
    previewOled: previewOled,
    autoSource: autoSource,
    dynamicAlbumColorEnabled: dynamicAlbumColorEnabled,
    customPresets: customPresets,
    options: options,
  );
}

/// What Fine-Tune Colors paints from in Settings: the theme the app shows,
/// including the dynamic album colour, read fresh from the providers.
ColorTuningBasis _settingsTuningBasis(WidgetRef ref, Brightness platform) {
  final mode = ref.read(themeModeProvider);
  final oledForAuto = ref.read(oledForAutoProvider);
  final brightness = switch (mode) {
    'light' => Brightness.light,
    'system' => switch (ref.read(effectiveDarkProvider)) {
      true => Brightness.dark,
      false => Brightness.light,
      null => platform,
    },
    _ => Brightness.dark,
  };
  return ColorTuningBasis(
    seed: resolveColorSchemeSeedColor(
      ref.read(effectiveColorSchemeSeedProvider),
    ),
    style: ref.read(effectiveColorStyleProvider),
    brightness: brightness,
    oled:
        mode == 'oled' ||
        (mode == 'system' && oledForAuto && brightness == Brightness.dark),
    darkIsOled: mode == 'oled' || (mode == 'system' && oledForAuto),
  );
}

/// Opens Fine-Tune Colors over the Settings controller: the rulers preview
/// through it, save through it, and follow its tuning when a Look is applied,
/// and the strips follow the effective theme (a new track's album colour).
Future<void> _openColorTuning(BuildContext anchor, WidgetRef ref) async {
  final controller = ref.read(colorTuningControllerProvider.notifier);
  final platform = MediaQuery.platformBrightnessOf(anchor);
  final basis = ValueNotifier<ColorTuningBasis>(
    _settingsTuningBasis(ref, platform),
  );
  final live = ValueNotifier<ColorTuning>(
    ref.read(colorTuningControllerProvider).tuning,
  );
  void refresh() => basis.value = _settingsTuningBasis(ref, platform);
  final subscriptions = [
    ref.listenManual(
      colorTuningControllerProvider,
      (_, state) => live.value = state.tuning,
    ),
    ref.listenManual(effectiveColorSchemeSeedProvider, (_, _) => refresh()),
    ref.listenManual(effectiveColorStyleProvider, (_, _) => refresh()),
    ref.listenManual(themeModeProvider, (_, _) => refresh()),
    ref.listenManual(oledForAutoProvider, (_, _) => refresh()),
    ref.listenManual(effectiveDarkProvider, (_, _) => refresh()),
  ];
  try {
    await showColorTuningPanel(
      anchor,
      basis: basis,
      looksHint: true,
      tuning: live,
      onPreview: controller.preview,
      onCommit: (tuning) async {
        final failure = await controller.commit(tuning);
        if (failure == null || !anchor.mounted) return;
        showAppNotice(
          anchor,
          message: presetFailureMessage(AppLocalizations.of(anchor)!, failure),
          level: AppNoticeLevel.error,
        );
      },
      onPreviewEnd: controller.clearPreview,
    );
  } finally {
    for (final subscription in subscriptions) {
      subscription.close();
    }
    live.dispose();
    basis.dispose();
  }
}

/// Shared theme-mode control used by Appearance and first-run customization.
class ThemeModeSelector extends StatelessWidget {
  const new({super.key, required this.currentMode, required this.onChanged});

  final String currentMode;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final entries = themeModeOptions(l10n);

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 440;
        final gutter = AppearanceLayout.gutterOf(context);
        final style = DefaultTextStyle.of(context).style
            .merge(Theme.of(context).textTheme.labelLarge);
        final scaler = MediaQuery.textScalerOf(context);
        // When a label cannot sit on one line in its quarter of the row
        // (segment padding ~ 24 dp), each option gets the full width as a radio
        // row instead of being cut or broken.
        final segmentWidth = (constraints.maxWidth - 2 * gutter) / 4 - 24;
        final fits =
            !compact ||
            entries.every((e) {
              final painter = TextPainter(
                text: TextSpan(text: e.$2, style: style),
                textDirection: Directionality.of(context),
                textScaler: scaler,
              )..layout();
              return painter.width <= segmentWidth;
            });
        if (!fits) {
          return Padding(
            padding: EdgeInsets.symmetric(horizontal: gutter, vertical: 8),
            child: RadioGroup<String>(
              groupValue: currentMode,
              onChanged: (mode) {
                if (mode != null) onChanged(mode);
              },
              child: Column(
                children: [
                  for (final e in entries)
                    RadioListTile<String>(
                      key: ValueKey<String>('themeMode-${e.$1}'),
                      contentPadding: EdgeInsets.zero,
                      value: e.$1,
                      title: Text(e.$2),
                    ),
                ],
              ),
            ),
          );
        }
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: gutter, vertical: 8),
          child: SegmentedButton<String>(
            segments: entries
                .map(
                  (e) => ButtonSegment<String>(
                    value: e.$1,
                    label: Text(
                      e.$2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(),
            selected: {currentMode},
            onSelectionChanged: (selection) {
              if (selection.isNotEmpty) onChanged(selection.first);
            },
            // Keep the familiar horizontal selector at every size. Removing its
            // default outer expansion leaves enough room for four labelled
            // segments on phones without turning it into a stacked control.
            expandedInsets: EdgeInsets.zero,
            showSelectedIcon: false,
          ),
        );
      },
    );
  }
}

/// Shared accent-color control used by Appearance and first-run customization.
class ColorSchemeGrid extends StatelessWidget {
  const new({
    super.key,
    required this.currentSeed,
    required this.dynamicAlbumColorEnabled,
    required this.customPresets,
    required this.onSelected,
    required this.onCustomColorPicked,
    required this.onSavePreset,
    required this.onDeletePreset,
    this.style = NavisColorStyle.neutral,
  });

  final int? currentSeed;

  /// Colour style the swatches preview: each swatch is filled with its raw
  /// seed (so Night's many hues stay distinguishable) and carries a small dot
  /// with the accent the style will make from it.
  final NavisColorStyle style;
  final bool dynamicAlbumColorEnabled;
  final List<int> customPresets;
  final ValueChanged<int?> onSelected;
  final ValueChanged<int> onCustomColorPicked;
  final ValueChanged<int> onSavePreset;
  final ValueChanged<int> onDeletePreset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final swatches = _mergedColorSwatches(
      customPresets: customPresets,
      customLabel: l10n.appearanceColorCustom,
    );

    final seed = _normalizeColorSchemeSeed(currentSeed);
    final matched = seed == null
        ? null
        : swatches.where((e) => e.colorValue == seed).firstOrNull;
    final selectedName = seed == null
        ? l10n.appearanceColorDefault
        : matched?.label ??
              '${l10n.appearanceColorCustom}, '
                  '#${(seed & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (dynamicAlbumColorEnabled)
          Padding(
            padding: EdgeInsets.fromLTRB(
              AppearanceLayout.gutterOf(context),
              0,
              AppearanceLayout.gutterOf(context),
              4,
            ),
            child: Text(
              l10n.appearanceColorSchemeDynamicSub,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: AppearanceLayout.gutterOf(context),
            vertical: 8,
          ),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              _ColorChip(
                color: styledSwatchColor(
                  defaultColorSchemeSeedColor,
                  style,
                  adjustment: NavisColorStyleData.of(context).adjustment,
                ),
                seedColor: defaultColorSchemeSeedColor,
                label: l10n.appearanceColorDefault,
                isSelected: _normalizeColorSchemeSeed(currentSeed) == null,
                onTap: () => onSelected(null),
                theme: theme,
                valueKey: 'default',
              ),
              for (final swatch in swatches)
                _ColorChip(
                  color: styledSwatchColor(
                    swatch.color,
                    style,
                    adjustment: NavisColorStyleData.of(context).adjustment,
                  ),
                  seedColor: swatch.color,
                  label: swatch.label,
                  isSelected: currentSeed == swatch.colorValue,
                  onTap: () => onSelected(swatch.colorValue),
                  onLongPress: swatch.isCustom
                      ? () => onDeletePreset(swatch.colorValue)
                      : null,
                  theme: theme,
                  showDeleteHint: swatch.isCustom,
                  isCustom: swatch.isCustom,
                  valueKey: swatch.valueKey,
                ),
              _RainbowChip(
                theme: theme,
                label: l10n.appearanceColorCustom,
                isSelected: seed != null && matched == null,
                onTap: () async {
                  // Pre-seed with the active color so the user continues from
                  // their current theme rather than always starting at red.
                  final seedColor = resolveColorSchemeSeedColor(currentSeed);
                  final result = await showDialog<_ColorPickerResult>(
                    context: context,
                    builder: (_) => _ColorPickerDialog(initialColor: seedColor),
                  );
                  if (result == null) return;
                  onCustomColorPicked(result.colorValue);
                  if (result.saveAsPreset) {
                    onSavePreset(result.colorValue);
                  }
                },
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
            AppearanceLayout.gutterOf(context),
            0,
            AppearanceLayout.gutterOf(context),
            NavisSpace.xs,
          ),
          child: Text(
            l10n.appearanceColorSelected(selectedName),
            style: appearanceDescriptionStyle(context),
          ),
        ),
      ],
    );
  }
}

class _ColorSwatchEntry {
  const new({
    required this.label,
    required this.colorValue,
    required this.sortKey,
    required this.valueKey,
    this.isCustom = false,
  });

  final String label;
  final int colorValue;
  final double sortKey;
  final String valueKey;
  final bool isCustom;

  Color get color => Color(colorValue);
}

List<_ColorSwatchEntry> _mergedColorSwatches({
  required List<int> customPresets,
  required String customLabel,
}) {
  final defaultColorValue = defaultColorSchemeSeedColor.toARGB32();
  final builtInValues = <int>{defaultColorValue};
  final entries = <_ColorSwatchEntry>[];

  for (var i = 0; i < presetColors.length; i++) {
    final preset = presetColors[i];
    final colorValue = preset.color.toARGB32();
    builtInValues.add(colorValue);
    entries.add(
      _ColorSwatchEntry(
        label: preset.name,
        colorValue: colorValue,
        sortKey: i.toDouble(),
        valueKey: 'preset-$colorValue',
      ),
    );
  }

  final seenCustomValues = <int>{};
  for (final colorValue in customPresets) {
    if (builtInValues.contains(colorValue) ||
        !seenCustomValues.add(colorValue)) {
      continue;
    }
    entries.add(
      _ColorSwatchEntry(
        label: _customColorLabel(Color(colorValue), customLabel),
        colorValue: colorValue,
        sortKey: _customColorSortKey(Color(colorValue)),
        valueKey: 'custom-$colorValue',
        isCustom: true,
      ),
    );
  }

  entries.sort((a, b) {
    final bySort = a.sortKey.compareTo(b.sortKey);
    if (bySort != 0) return bySort;
    if (a.isCustom != b.isCustom) {
      return a.isCustom ? 1 : -1;
    }
    return a.colorValue.compareTo(b.colorValue);
  });

  return entries;
}

int? _normalizeColorSchemeSeed(int? colorValue) {
  return colorValue == defaultColorSchemeSeedColor.toARGB32()
      ? null
      : colorValue;
}

String _customColorLabel(Color color, String customLabel) {
  return '$customLabel: ${nameForColor(color)}';
}

double _customColorSortKey(Color color) {
  final hsv = HSVColor.fromColor(color);
  if (hsv.saturation < 0.08 && hsv.value > 0.92) {
    return -0.5;
  }
  if (hsv.saturation < 0.12) {
    return presetColors.length + (1 - hsv.value);
  }

  final firstLaterPreset = presetColors.indexWhere((preset) {
    final presetHsv = HSVColor.fromColor(preset.color);
    if (presetHsv.saturation < 0.12) {
      return false;
    }
    return presetHsv.hue >= hsv.hue;
  });
  if (firstLaterPreset < 0) {
    return presetColors.length - 4.0;
  }
  return firstLaterPreset - 0.25;
}

class _ColorChip extends StatelessWidget {
  const new({
    required this.color,
    required this.label,
    required this.isSelected,
    required this.onTap,
    required this.theme,
    this.seedColor,
    this.onLongPress,
    this.showDeleteHint = false,
    this.isCustom = false,
    this.valueKey,
  });

  /// The accent the user gets (the seed under the colour style); fills the chip.
  final Color color;

  /// The raw seed, shown as a small dot so accents that the style makes
  /// near-identical stay distinguishable.
  final Color? seedColor;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final ThemeData theme;
  final bool showDeleteHint;
  final bool isCustom;
  final String? valueKey;

  @override
  Widget build(BuildContext context) {
    const size = 44.0;
    final l10n = AppLocalizations.of(context)!;
    final colorBrightness = ThemeData.estimateBrightnessForColor(color);
    final checkColor = colorBrightness == Brightness.dark
        ? Colors.white
        : Colors.black;
    final child = Semantics(
      button: true,
      selected: isSelected,
      label: isCustom ? l10n.appearanceColorCustomSemantics(label) : label,
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onLongPress,
        child: AnimatedContainer(
          key: valueKey == null
              ? null
              : ValueKey<String>('colorChip-$valueKey'),
          duration: MotionPolicy.of(context).surface,
          width: size,
          height: size,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: isSelected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.outlineVariant,
              width: isSelected ? 3 : 1,
            ),
            boxShadow: isSelected
                ? NavisColorStyleData.of(context)
                      .shadows(FlatArea.surfaces, <BoxShadow>[
                        BoxShadow(
                          color: theme.colorScheme.primary.withAlpha(72),
                          blurRadius: 10,
                          spreadRadius: 1,
                        ),
                      ])
                : null,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(
                color: colorBrightness == Brightness.light
                    ? Colors.black.withAlpha(56)
                    : Colors.white.withAlpha(36),
                width: 1,
              ),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                if (isSelected)
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: colorBrightness == Brightness.light
                          ? Colors.white.withAlpha(210)
                          : Colors.black.withAlpha(130),
                    ),
                    child: Icon(
                      Icons.check_rounded,
                      color: checkColor,
                      size: 18,
                    ),
                  ),
                if (seedColor != null && seedColor != color)
                  Positioned(
                    key: valueKey == null
                        ? null
                        : ValueKey<String>('seedDot-$valueKey'),
                    left: 3,
                    bottom: 3,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: seedColor,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: theme.colorScheme.surface,
                          width: 1.5,
                        ),
                      ),
                      child: const SizedBox(width: 12, height: 12),
                    ),
                  ),
                if (isCustom)
                  Positioned(
                    right: 1,
                    bottom: 1,
                    child: Container(
                      key: valueKey == null
                          ? null
                          : ValueKey<String>('customColorBadge-$valueKey'),
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surface,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: theme.colorScheme.onSurface,
                          width: 1,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    if (!isDesktopRuntime) return child;

    return Tooltip(
      message: showDeleteHint
          ? AppLocalizations.of(context)!.appearanceLongPressHint(label)
          : label,
      child: child,
    );
  }
}

class _RainbowChip extends StatelessWidget {
  const new({
    required this.theme,
    required this.label,
    required this.onTap,
    this.isSelected = false,
  });

  final ThemeData theme;
  final String label;
  final VoidCallback onTap;

  /// The current seed is a colour no swatch holds, so it is this chip's.
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    const size = 44.0;
    final child = Semantics(
      button: true,
      selected: isSelected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          key: const ValueKey<String>('colorChip-rainbow'),
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: isSelected
                ? Border.all(color: theme.colorScheme.primary, width: 3)
                : null,
            gradient: const SweepGradient(
              colors: <Color>[
                Colors.red,
                Colors.orange,
                Colors.yellow,
                Colors.green,
                Colors.cyan,
                Colors.blue,
                Colors.purple,
                Colors.red,
              ],
            ),
          ),
          child: Icon(
            isSelected ? Icons.check_rounded : Icons.add,
            color: Colors.white,
            size: 24,
          ),
        ),
      ),
    );

    if (!isDesktopRuntime) return child;

    return Tooltip(message: label, child: child);
  }
}

// ---------------------------------------------------------------------------
// Color picker dialog
// ---------------------------------------------------------------------------

class _ColorPickerResult {
  const new({required this.colorValue, required this.saveAsPreset});
  final int colorValue;
  final bool saveAsPreset;
}

class _ColorPickerDialog extends StatefulWidget {
  const new({this.initialColor});

  /// If provided, the picker opens pre-seeded with this color.
  final Color? initialColor;

  @override
  State<_ColorPickerDialog> createState() => _ColorPickerDialogState();
}

class _ColorPickerDialogState extends State<_ColorPickerDialog> {
  late double _hue;
  late double _saturation;
  late double _value;

  late final FocusNode _hexFocusNode;
  late final TextEditingController _hexController;

  Color get _currentColor =>
      HSVColor.fromAHSV(1, _hue, _saturation, _value).toColor();

  String get _hexString {
    final v = _currentColor.toARGB32() & 0xFFFFFF;
    return v.toRadixString(16).padLeft(6, '0').toUpperCase();
  }

  @override
  void initState() {
    super.initState();
    final initial = widget.initialColor;
    if (initial != null) {
      final hsv = HSVColor.fromColor(initial);
      _hue = hsv.hue;
      _saturation = hsv.saturation;
      _value = hsv.value;
    } else {
      _hue = 0;
      _saturation = 1;
      _value = 1;
    }
    _hexFocusNode = FocusNode();
    _hexController = TextEditingController(text: _hexString);
    // When the hex field loses focus, re-sync its display to current HSV so
    // any partial / invalid text is corrected automatically.
    _hexFocusNode.addListener(() {
      if (!_hexFocusNode.hasFocus) {
        _hexController.text = _hexString;
      }
    });
  }

  @override
  void dispose() {
    _hexFocusNode.dispose();
    _hexController.dispose();
    super.dispose();
  }

  /// Update hex display whenever sliders move, but only when the hex field
  /// is not focused (to avoid clobbering the user's in-progress input).
  void _syncHexDisplay() {
    if (!_hexFocusNode.hasFocus) {
      _hexController.text = _hexString;
    }
  }

  /// Parse the hex field text and update HSV state.  No-ops on invalid input.
  void _onHexChanged(String raw) {
    final hex = raw.replaceAll('#', '').trim();
    if (hex.length != 6) return;
    final parsed = int.tryParse(hex, radix: 16);
    if (parsed == null) return;
    final color = Color(0xFF000000 | parsed);
    final hsv = HSVColor.fromColor(color);
    setState(() {
      _hue = hsv.hue;
      _saturation = hsv.saturation;
      _value = hsv.value;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);

    return AlertDialog(
      title: Text(l10n.appearanceColorPickerTitle),
      content: SizedBox(
        width: 300,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            // Color preview
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: _currentColor,
                shape: BoxShape.circle,
                border: Border.all(color: theme.colorScheme.outline, width: 2),
              ),
            ),
            const SizedBox(height: 16),
            // Hex input — only allows valid hex characters; syncs with sliders
            TextField(
              controller: _hexController,
              focusNode: _hexFocusNode,
              decoration: InputDecoration(
                prefixText: '#',
                labelText: l10n.appearanceColorPickerHexLabel,
                isDense: true,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 10,
                ),
              ),
              maxLength: 6,
              buildCounter: (
                _, {
                required currentLength,
                required isFocused,
                maxLength,
              }) => null,
              autocorrect: false,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp('[0-9a-fA-F]')),
              ],
              onChanged: _onHexChanged,
              onSubmitted: _onHexChanged,
            ),
            const SizedBox(height: 12),
            // Hue slider with rainbow gradient
            _HueSlider(
              hue: _hue,
              onChanged: (value) {
                setState(() => _hue = value);
                _syncHexDisplay();
              },
            ),
            const SizedBox(height: 12),
            // Saturation slider
            Row(
              children: <Widget>[
                const Icon(Icons.water_drop_outlined, size: 18),
                Expanded(
                  child: NavisSlider(
                    value: _saturation,
                    onChanged: (value) {
                      setState(() => _saturation = value);
                      _syncHexDisplay();
                    },
                  ),
                ),
              ],
            ),
            // Brightness slider
            Row(
              children: <Widget>[
                const Icon(Icons.brightness_6_outlined, size: 18),
                Expanded(
                  child: NavisSlider(
                    value: _value,
                    onChanged: (value) {
                      setState(() => _value = value);
                      _syncHexDisplay();
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancelAction),
        ),
        TextButton(
          onPressed: () => Navigator.pop(
            context,
            _ColorPickerResult(
              colorValue: _currentColor.toARGB32(),
              saveAsPreset: true,
            ),
          ),
          child: Text(l10n.appearanceColorPickerSave),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            _ColorPickerResult(
              colorValue: _currentColor.toARGB32(),
              saveAsPreset: false,
            ),
          ),
          child: Text(l10n.appearanceColorPickerApply),
        ),
      ],
    );
  }
}

class _HueSlider extends StatelessWidget {
  const new({required this.hue, required this.onChanged});

  final double hue;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Container(
          height: 24,
          decoration: BoxDecoration(
            borderRadius: NavisShapeData.of(context).mdAll,
            gradient: LinearGradient(
              colors: List<Color>.generate(
                360 ~/ 10 + 1,
                (i) => HSVColor.fromAHSV(1, min(i * 10.0, 359), 1, 1).toColor(),
              ),
            ),
          ),
        ),
        NavisSlider(value: hue, max: 359, onChanged: onChanged),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Grid density selector
// ---------------------------------------------------------------------------

class _ArtworkSizeSelector extends StatelessWidget {
  const new({required this.current, required this.onChanged});

  final GridArtworkSize current;
  final ValueChanged<GridArtworkSize> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final presets = <(GridArtworkSize value, String label)>[
      (GridArtworkSize.auto, l10n.appearanceGridDensityAuto),
      (GridArtworkSize.small, l10n.appearanceArtworkSizeSmall),
      (GridArtworkSize.medium, l10n.appearanceArtworkSizeMedium),
      (GridArtworkSize.large, l10n.appearanceArtworkSizeLarge),
    ];

    // One segmented row; chips take over when a label would not fit (320 dp
    // phones, large text).
    return FullWidthSegments<GridArtworkSize>(
      selectorKey: const ValueKey<String>('artworkSizeSelector'),
      value: current,
      onChanged: onChanged,
      segments: <(GridArtworkSize, String, Widget?)>[
        for (final preset in presets) (preset.$1, preset.$2, null),
      ],
      fallback: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final preset in presets)
            ChoiceChip(
              label: Text(preset.$2),
              selected: current == preset.$1,
              showCheckmark: false,
              materialTapTargetSize: MaterialTapTargetSize.padded,
              onSelected: (_) => onChanged(preset.$1),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shape selector: square / rounded / circle
// ---------------------------------------------------------------------------

class _ShapeSelector extends ConsumerWidget {
  const new({
    required this.value,
    required this.onChanged,
    this.includeCircle = true,
  });

  final String value;
  final ValueChanged<String> onChanged;
  final bool includeCircle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final selectedValue = includeCircle
        ? value
        : (value == 'square' ? 'square' : 'rounded');
    return FullWidthSegments(
      value: selectedValue,
      onChanged: onChanged,
      segments: <(String, String, Widget?)>[
        ('square', l10n.shapeSquare, null),
        ('rounded', l10n.shapeRounded, null),
        if (includeCircle) ('circle', l10n.shapeCircle, null),
      ],
    );
  }
}
