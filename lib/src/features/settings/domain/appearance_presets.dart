import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:navis/src/common/preset_names.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';

/// A partial appearance snapshot. Null fields preserve current settings.
/// Explicitly cleared nullable settings use the corresponding clear flag.
@immutable
class AppearanceSnapshot {
  const new({
    this.themeMode,
    this.oledForAuto,
    this.colorStyle,
    this.colorSchemeSeed,
    this.dynamicAlbumColorEnabled,
    this.nightScheduleEnabled,
    this.nightScheduleStartMinutes,
    this.nightScheduleEndMinutes,
    this.albumArtShade,
    this.albumArtColoredShade,
    this.colorVividness,
    this.surfaceDepthLight,
    this.surfaceDepthDark,
    this.surfaceTintLight,
    this.surfaceTintDark,
    this.controlColor,
    this.flatSurfaces,
    this.flatAreas,
    this.cornerStyle,
    this.coverArtShape,
    this.nowPlayingArtShape,
    this.miniPlayerArtShape,
    this.artistCardShape,
    this.gridArtworkSize,
    this.albumGridDensity,
    this.density,
    this.artistViewMode,
    this.nowPlayingBackground,
    this.miniPlayerStyle,
    this.miniPlayerProgress,
    this.nowPlayingLayout,
    this.nowPlayingTitleAlign,
    this.nowPlayingFullCover,
    this.nowPlayingCardEffect,
    this.nowPlayingPushStatusBar,
    this.lyricsModeStyle,
    this.waveformStyle,
    this.clearColorSchemeSeed = false,
    this.clearAlbumGridDensity = false,
  });

  factory capture(AppSettingsModel s) => AppearanceSnapshot(
    themeMode: s.themeMode,
    oledForAuto: s.oledForAuto,
    colorStyle: s.colorStyle,
    colorSchemeSeed: s.colorSchemeSeed,
    dynamicAlbumColorEnabled: s.dynamicAlbumColorEnabled,
    nightScheduleEnabled: s.nightScheduleEnabled,
    nightScheduleStartMinutes: s.nightScheduleStartMinutes,
    nightScheduleEndMinutes: s.nightScheduleEndMinutes,
    albumArtShade: s.albumArtShade,
    albumArtColoredShade: s.albumArtColoredShade,
    colorVividness: s.colorVividness,
    surfaceDepthLight: s.surfaceDepthLight,
    surfaceDepthDark: s.surfaceDepthDark,
    surfaceTintLight: s.surfaceTintLight,
    surfaceTintDark: s.surfaceTintDark,
    controlColor: s.controlColor,
    flatSurfaces: s.flatSurfaces,
    flatAreas: s.flatAreas.bits,
    cornerStyle: s.cornerStyle.name,
    coverArtShape: s.coverArtShape,
    nowPlayingArtShape: s.nowPlayingArtShape,
    miniPlayerArtShape: s.miniPlayerArtShape,
    artistCardShape: s.artistCardShape,
    gridArtworkSize: s.gridArtworkSize.name,
    albumGridDensity: s.albumGridDensity,
    density: s.density.storageKey,
    artistViewMode: s.artistViewMode,
    nowPlayingBackground: s.nowPlayingBackground.storageKey,
    miniPlayerStyle: s.miniPlayerStyle,
    miniPlayerProgress: s.miniPlayerProgress,
    nowPlayingLayout: s.nowPlayingLayout,
    nowPlayingTitleAlign: s.nowPlayingTitleAlign,
    nowPlayingFullCover: s.nowPlayingFullCover,
    nowPlayingCardEffect: s.nowPlayingCardEffect.storageKey,
    nowPlayingPushStatusBar: s.nowPlayingPushStatusBar,
    lyricsModeStyle: s.lyricsModeStyle,
    waveformStyle: s.waveformStyle,
    clearColorSchemeSeed: s.colorSchemeSeed == null,
    clearAlbumGridDensity: s.albumGridDensity == null,
  );

  factory fromJson(Map<String, dynamic> raw) {
    return AppearanceSnapshot(
      themeMode: _choice(raw['themeMode'], const [
        'system',
        'light',
        'dark',
        'oled',
      ]),
      oledForAuto: _boolean(raw['oledForAuto']),
      colorStyle: _choice(raw['colorStyle'], const [
        'neutral',
        'pastel',
        'immersive',
        'night',
      ]),
      colorSchemeSeed: _integer(raw['colorSchemeSeed'], 0, 4294967295),
      dynamicAlbumColorEnabled: _boolean(raw['dynamicAlbumColorEnabled']),
      nightScheduleEnabled: _boolean(raw['nightScheduleEnabled']),
      nightScheduleStartMinutes: _integer(
        raw['nightScheduleStartMinutes'],
        0,
        1439,
      ),
      nightScheduleEndMinutes: _integer(
        raw['nightScheduleEndMinutes'],
        0,
        1439,
      ),
      albumArtShade: _boolean(raw['albumArtShade']),
      albumArtColoredShade: _boolean(raw['albumArtColoredShade']),
      colorVividness: _integer(raw['colorVividness'], -5, 5),
      surfaceDepthLight: _integer(raw['surfaceDepthLight'], -5, 5),
      surfaceDepthDark: _integer(raw['surfaceDepthDark'], -5, 5),
      surfaceTintLight: _integer(raw['surfaceTintLight'], 0, 5),
      surfaceTintDark: _integer(raw['surfaceTintDark'], 0, 5),
      controlColor: _choice(raw['controlColor'], const ['accent', 'white']),
      flatSurfaces: _boolean(raw['flatSurfaces']),
      flatAreas: _integer(raw['flatAreas'], 0, 7),
      cornerStyle: _choice(raw['cornerStyle'], const [
        'rounded',
        'soft',
        'square',
      ]),
      coverArtShape: _choice(raw['coverArtShape'], const [
        'square',
        'rounded',
        'circle',
      ]),
      nowPlayingArtShape: _choice(raw['nowPlayingArtShape'], const [
        'square',
        'rounded',
        'circle',
      ]),
      miniPlayerArtShape: _choice(raw['miniPlayerArtShape'], const [
        'square',
        'rounded',
        'circle',
      ]),
      artistCardShape: _choice(raw['artistCardShape'], const [
        'square',
        'rounded',
        'circle',
      ]),
      gridArtworkSize: _choice(raw['gridArtworkSize'], const [
        'auto',
        'small',
        'medium',
        'large',
      ]),
      albumGridDensity: _integer(raw['albumGridDensity'], 1, 100),
      density: _choice(raw['density'], const ['comfortable', 'compact']),
      artistViewMode: _choice(raw['artistViewMode'], const ['list', 'grid']),
      // Looks saved by 1.5.2 dev builds may carry customizeQueueAndMenus,
      // queueBackground, menuBackground or sheetStyle; they are ignored.
      nowPlayingBackground: _choice(raw['nowPlayingBackground'], const [
        'tinted',
        'artwork',
        'plain',
      ]),
      miniPlayerStyle: switch (raw['miniPlayerStyle']) {
        'dockedCompact' => 'compact',
        final Object? key => _choice(key, AppSettingsModel.miniPlayerStyles),
      },
      miniPlayerProgress: _choice(
        raw['miniPlayerProgress'],
        AppSettingsModel.miniPlayerProgressStyles,
      ),
      nowPlayingLayout: _choice(
        // The retired Just the Music applies the default, Modern.
        raw['nowPlayingLayout'] == 'justTheMusic'
            ? 'coverFirst'
            : raw['nowPlayingLayout'],
        AppSettingsModel.nowPlayingLayouts,
      ),
      nowPlayingTitleAlign: _choice(
        raw['nowPlayingTitleAlign'],
        AppSettingsModel.nowPlayingTitleAligns,
      ),
      nowPlayingFullCover: _boolean(raw['nowPlayingFullCover']),
      nowPlayingCardEffect: _choice(raw['nowPlayingCardEffect'], const [
        'shadow',
        'glow',
      ]),
      nowPlayingPushStatusBar: _boolean(raw['nowPlayingPushStatusBar']),
      lyricsModeStyle: _choice(
        raw['lyricsModeStyle'],
        AppSettingsModel.lyricsModeStyles,
      ),
      waveformStyle: _choice(
        raw['waveformStyle'],
        AppSettingsModel.waveformStyles,
      ),
      clearColorSchemeSeed:
          raw.containsKey('colorSchemeSeed') && raw['colorSchemeSeed'] == null,
      clearAlbumGridDensity:
          raw.containsKey('albumGridDensity') &&
          raw['albumGridDensity'] == null,
    );
  }

  final String? themeMode;
  final bool? oledForAuto;
  final String? colorStyle;
  final int? colorSchemeSeed;
  final bool? dynamicAlbumColorEnabled;
  final bool? nightScheduleEnabled;
  final int? nightScheduleStartMinutes;
  final int? nightScheduleEndMinutes;
  final bool? albumArtShade;
  final bool? albumArtColoredShade;
  final int? colorVividness;
  final int? surfaceDepthLight;
  final int? surfaceDepthDark;
  final int? surfaceTintLight;
  final int? surfaceTintDark;
  final String? controlColor;
  final bool? flatSurfaces;
  final int? flatAreas;
  final String? cornerStyle;
  final String? coverArtShape;
  final String? nowPlayingArtShape;
  final String? miniPlayerArtShape;
  final String? artistCardShape;
  final String? gridArtworkSize;
  final int? albumGridDensity;
  final String? density;
  final String? artistViewMode;
  final String? nowPlayingBackground;
  final String? miniPlayerStyle;
  final String? miniPlayerProgress;
  final String? nowPlayingLayout;
  final String? nowPlayingTitleAlign;
  final bool? nowPlayingFullCover;
  final String? nowPlayingCardEffect;
  final bool? nowPlayingPushStatusBar;
  final String? lyricsModeStyle;
  final String? waveformStyle;
  final bool clearColorSchemeSeed;
  final bool clearAlbumGridDensity;

  Map<String, Object?> toJson() => {
    if (themeMode != null) 'themeMode': themeMode,
    if (oledForAuto != null) 'oledForAuto': oledForAuto,
    if (colorStyle != null) 'colorStyle': colorStyle,
    if (colorSchemeSeed != null || clearColorSchemeSeed)
      'colorSchemeSeed': colorSchemeSeed,
    if (dynamicAlbumColorEnabled != null)
      'dynamicAlbumColorEnabled': dynamicAlbumColorEnabled,
    if (nightScheduleEnabled != null)
      'nightScheduleEnabled': nightScheduleEnabled,
    if (nightScheduleStartMinutes != null)
      'nightScheduleStartMinutes': nightScheduleStartMinutes,
    if (nightScheduleEndMinutes != null)
      'nightScheduleEndMinutes': nightScheduleEndMinutes,
    if (albumArtShade != null) 'albumArtShade': albumArtShade,
    if (albumArtColoredShade != null)
      'albumArtColoredShade': albumArtColoredShade,
    if (colorVividness != null) 'colorVividness': colorVividness,
    if (surfaceDepthLight != null) 'surfaceDepthLight': surfaceDepthLight,
    if (surfaceDepthDark != null) 'surfaceDepthDark': surfaceDepthDark,
    if (surfaceTintLight != null) 'surfaceTintLight': surfaceTintLight,
    if (surfaceTintDark != null) 'surfaceTintDark': surfaceTintDark,
    if (controlColor != null) 'controlColor': controlColor,
    if (flatSurfaces != null) 'flatSurfaces': flatSurfaces,
    if (flatAreas != null) 'flatAreas': flatAreas,
    if (cornerStyle != null) 'cornerStyle': cornerStyle,
    if (coverArtShape != null) 'coverArtShape': coverArtShape,
    if (nowPlayingArtShape != null) 'nowPlayingArtShape': nowPlayingArtShape,
    if (miniPlayerArtShape != null) 'miniPlayerArtShape': miniPlayerArtShape,
    if (artistCardShape != null) 'artistCardShape': artistCardShape,
    if (gridArtworkSize != null) 'gridArtworkSize': gridArtworkSize,
    if (albumGridDensity != null || clearAlbumGridDensity)
      'albumGridDensity': albumGridDensity,
    if (density != null) 'density': density,
    if (artistViewMode != null) 'artistViewMode': artistViewMode,
    if (nowPlayingBackground != null)
      'nowPlayingBackground': nowPlayingBackground,
    if (miniPlayerStyle != null) 'miniPlayerStyle': miniPlayerStyle,
    if (miniPlayerProgress != null) 'miniPlayerProgress': miniPlayerProgress,
    if (nowPlayingLayout != null) 'nowPlayingLayout': nowPlayingLayout,
    if (nowPlayingTitleAlign != null)
      'nowPlayingTitleAlign': nowPlayingTitleAlign,
    if (nowPlayingFullCover != null) 'nowPlayingFullCover': nowPlayingFullCover,
    if (nowPlayingCardEffect != null)
      'nowPlayingCardEffect': nowPlayingCardEffect,
    if (nowPlayingPushStatusBar != null)
      'nowPlayingPushStatusBar': nowPlayingPushStatusBar,
    if (lyricsModeStyle != null) 'lyricsModeStyle': lyricsModeStyle,
    if (waveformStyle != null) 'waveformStyle': waveformStyle,
  };

  @override
  bool operator ==(Object other) =>
      other is AppearanceSnapshot &&
      const DeepCollectionEquality().equals(toJson(), other.toJson());
  @override
  int get hashCode => const DeepCollectionEquality().hash(toJson());
}

@immutable
class AppearanceLook {
  const new({
    required this.id,
    required this.name,
    this.version = 1,
    required this.snapshot,
  });
  final String id;
  final String name;
  final int version;
  final AppearanceSnapshot snapshot;
  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'version': version,
    'snapshot': snapshot.toJson(),
  };
  static AppearanceLook? fromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) {
      return null;
    }
    final id = raw['id'];
    final name = raw['name'];
    final snapshot = raw['snapshot'];
    if (id is! String ||
        id.trim().isEmpty ||
        name is! String ||
        raw['version'] is! int ||
        raw['version'] != 1 ||
        snapshot is! Map<String, dynamic> ||
        validatePresetName(
              name,
              presets: const [],
              reservedNames: const {'default'},
            ) !=
            null) {
      return null;
    }
    return AppearanceLook(
      id: id,
      name: name.trim(),
      snapshot: AppearanceSnapshot.fromJson(snapshot),
    );
  }
}

/// What the whole appearance held when [lookId] was last applied or saved.
///
/// A Look carries only some keys, so "does it still match" cannot see edits to
/// the rest; the appearance counts as modified when any value here differs.
/// It lives in the Looks column as one extra `{"baseline": {...}}` entry
/// beside the Looks, which every Look reader skips (no schema change).
@immutable
class AppearanceLookBaseline {
  const new({required this.lookId, required this.snapshot});

  final String lookId;
  final AppearanceSnapshot snapshot;

  Map<String, Object?> toJson() => {
    'baseline': {'lookId': lookId, 'snapshot': snapshot.toJson()},
  };
}

/// The Looks column's JSON: the saved [looks], then the [baseline] entry.
String encodeAppearanceLooks(
  List<AppearanceLook> looks,
  AppearanceLookBaseline? baseline,
) => jsonEncode([
  for (final look in looks) look.toJson(),
  if (baseline != null) baseline.toJson(),
]);

AppearanceLookBaseline? decodeAppearanceLookBaseline(String raw) {
  try {
    final json = jsonDecode(raw);
    if (json is! List) return null;
    for (final item in json) {
      if (item case {
        'baseline': {
          'lookId': final String id,
          'snapshot': final Map<String, dynamic> snapshot,
        },
      }) {
        return AppearanceLookBaseline(
          lookId: id,
          snapshot: AppearanceSnapshot.fromJson(snapshot),
        );
      }
    }
  } on FormatException {
    // Unreadable: no baseline.
  }
  return null;
}

/// Look fields Auto owns at the top level: theme mode, OLED for Auto and the
/// Night schedule. A Look used by Auto presets never applies them.
const autoOwnedLookFields = <String>{
  'themeMode',
  'oledForAuto',
  'nightScheduleEnabled',
  'nightScheduleStartMinutes',
  'nightScheduleEndMinutes',
};

/// The part of a Look that Auto presets apply: everything but
/// [autoOwnedLookFields]. Cleared nullable settings stay cleared.
AppearanceSnapshot autoLookSnapshot(AppearanceSnapshot snapshot) =>
    AppearanceSnapshot.fromJson(
      snapshot.toJson()
        ..removeWhere((key, _) => autoOwnedLookFields.contains(key)),
    );

/// Built-in Looks, listed ahead of the user's saved ones. They live in code
/// (no storage); the const [AppearanceLook.name] is the English fallback, the
/// UI shows the l10n name. A null snapshot field leaves that setting alone.
/// A null colour seed renders white, not Navis coral, so Navis sets the seed.
const starterAppearanceLooks = <AppearanceLook>[
  AppearanceLook(
    id: 'starter.navis',
    name: 'Navis',
    snapshot: AppearanceSnapshot(
      themeMode: 'oled',
      colorStyle: 'neutral',
      colorSchemeSeed: 0xFFFFA08C,
      controlColor: 'accent',
      nowPlayingBackground: 'tinted',
      nowPlayingArtShape: 'rounded',
      cornerStyle: 'rounded',
      flatSurfaces: false,
      density: 'comfortable',
      albumArtShade: false,
    ),
  ),
  AppearanceLook(
    id: 'starter.paper',
    name: 'Paper',
    snapshot: AppearanceSnapshot(
      themeMode: 'light',
      colorStyle: 'pastel',
      colorSchemeSeed: 0xFF009688,
      controlColor: 'white',
      nowPlayingBackground: 'plain',
      nowPlayingArtShape: 'square',
      cornerStyle: 'soft',
      flatSurfaces: true,
      density: 'comfortable',
      albumArtShade: false,
    ),
  ),
  AppearanceLook(
    id: 'starter.cinema',
    name: 'Cinema',
    snapshot: AppearanceSnapshot(
      themeMode: 'dark',
      colorStyle: 'immersive',
      colorSchemeSeed: 0xFF3F51B5,
      controlColor: 'accent',
      nowPlayingBackground: 'artwork',
      nowPlayingArtShape: 'rounded',
      cornerStyle: 'rounded',
      flatSurfaces: false,
      density: 'comfortable',
      albumArtShade: true,
      albumArtColoredShade: true,
    ),
  ),
  AppearanceLook(
    id: 'starter.evening',
    name: 'Evening',
    snapshot: AppearanceSnapshot(
      themeMode: 'dark',
      colorStyle: 'night',
      colorSchemeSeed: 0xFFFFC107,
      controlColor: 'accent',
      nowPlayingBackground: 'tinted',
      nowPlayingArtShape: 'circle',
      cornerStyle: 'soft',
      flatSurfaces: false,
      density: 'comfortable',
      albumArtShade: false,
    ),
  ),
];

/// Names a saved Look cannot take (save and rename only, never decoding, so
/// older user Looks with these names still load).
final reservedAppearanceLookNames = <String>{
  'default',
  for (final look in starterAppearanceLooks) look.name.toLowerCase(),
};

/// Starters first, then the user's saved Looks.
List<AppearanceLook> allAppearanceLooks(AppSettingsModel settings) => [
  ...starterAppearanceLooks,
  ...settings.appearanceLooks,
];

/// A name for a copy of [base] that no saved Look has: "Paper 2", "Paper 3"…
String nextAppearanceLookName(String base, Iterable<String> taken) {
  final used = {for (final name in taken) name.trim().toLowerCase()};
  var n = 2;
  while (used.contains('$base $n'.toLowerCase())) {
    n++;
  }
  return '$base $n';
}

bool isStarterAppearanceLookId(String? id) =>
    starterAppearanceLooks.any((look) => look.id == id);

/// A starter or saved Look by id.
AppearanceLook? findAppearanceLook(AppSettingsModel settings, String id) =>
    allAppearanceLooks(settings).where((look) => look.id == id).firstOrNull;

/// In Auto with presets on, Auto owns those fields, so a Look never counts
/// them. The switch stays on after leaving Auto, but then nothing is owned.
Set<String> _autoOwnedFields(AppSettingsModel settings) =>
    settings.autoLooksEnabled && settings.themeMode == 'system'
    ? autoOwnedLookFields
    : const <String>{};

/// The stored baseline while its Look still exists.
AppearanceLookBaseline? activeAppearanceLookBaseline(
  AppSettingsModel settings,
) {
  final baseline = settings.appearanceLookBaseline;
  return baseline != null &&
          findAppearanceLook(settings, baseline.lookId) != null
      ? baseline
      : null;
}

/// Look keys added after baselines were first stored (NPL1, #1359): a baseline that
/// predates them cannot see edits to these.
const _nowPlayingLookKeys = <String>[
  'nowPlayingLayout',
  'nowPlayingTitleAlign',
  'lyricsModeStyle',
  'waveformStyle',
  'nowPlayingFullCover',
  'nowPlayingCardEffect',
  'nowPlayingPushStatusBar',
];

/// The active baseline with the Now Playing keys it lacks filled in from the
/// current values, or null when it has none to fill (or there is no baseline).
AppearanceLookBaseline? completedAppearanceLookBaseline(
  AppSettingsModel settings,
) {
  final baseline = activeAppearanceLookBaseline(settings);
  if (baseline == null) return null;
  final stored = baseline.snapshot.toJson();
  if (_nowPlayingLookKeys.every(stored.containsKey)) return null;
  final current = AppearanceSnapshot.capture(settings).toJson();
  return AppearanceLookBaseline(
    lookId: baseline.lookId,
    snapshot: AppearanceSnapshot.fromJson({
      for (final key in _nowPlayingLookKeys) key: current[key],
      ...stored,
    }),
  );
}

/// [snapshot]'s values as they read once applied: its Docked mini player is
/// Floating under the Floating nav bar (the saved Look keeps Docked).
Map<String, Object?> _appliedValues(
  AppearanceSnapshot snapshot,
  AppSettingsModel settings,
) {
  final values = snapshot.toJson();
  if (values['miniPlayerStyle'] case final style?) {
    values['miniPlayerStyle'] = AppSettingsModel.miniPlayerStyleFor(
      settings.navBarStyle,
      style,
    );
  }
  return values;
}

/// Whether any value differs from the active baseline, whichever keys the
/// Look carries. False without a baseline (older installs): those fall back
/// to [matchingAppearanceLookId].
bool isAppearanceLookModified(AppSettingsModel settings) {
  final baseline = activeAppearanceLookBaseline(settings);
  if (baseline == null) return false;
  final current = AppearanceSnapshot.capture(settings).toJson();
  final ignored = _autoOwnedFields(settings);
  return _appliedValues(baseline.snapshot, settings).entries.any(
    (entry) =>
        !ignored.contains(entry.key) && current[entry.key] != entry.value,
  );
}

/// The Look the appearance is on or was last on: the baseline's, else the
/// stored selection while it still matches or exists.
String? appearanceLookOriginId(AppSettingsModel settings) =>
    activeAppearanceLookBaseline(settings)?.lookId ??
    storedAppearanceLookId(settings);

/// The Look the current appearance is on.
///
/// Several Looks can hold the same appearance, so the explicitly chosen one
/// ([prefer], else the stored selection) wins while it still matches; any
/// other matching Look comes next, and a changed appearance is Custom (null).
String? matchingAppearanceLookId(AppSettingsModel settings, {String? prefer}) {
  final current = AppearanceSnapshot.capture(settings).toJson();
  final ignored = _autoOwnedFields(settings);
  // Missing saved fields preserve current settings and do not make a Look Custom.
  bool matches(AppearanceLook look) =>
      _appliedValues(look.snapshot, settings).entries.every(
        (entry) =>
            ignored.contains(entry.key) || current[entry.key] == entry.value,
      );
  final chosen = prefer ?? settings.selectedAppearanceLookId;
  final looks = allAppearanceLooks(settings);
  if (chosen != null &&
      looks.any((look) => look.id == chosen && matches(look))) {
    return chosen;
  }
  return looks.where(matches).firstOrNull?.id;
}

/// The Look to store as selected: the one the appearance is on, else the one
/// it was last on ([prefer], else the stored selection) while it still exists.
/// A changed (Custom) appearance keeps that origin so Update has its target.
String? storedAppearanceLookId(AppSettingsModel settings, {String? prefer}) {
  final matching = matchingAppearanceLookId(settings, prefer: prefer);
  if (matching != null) return matching;
  final chosen = prefer ?? settings.selectedAppearanceLookId;
  return chosen != null && findAppearanceLook(settings, chosen) != null
      ? chosen
      : null;
}

List<AppearanceLook> decodeAppearanceLooks(String raw) => _decodePresets(
  raw,
  AppearanceLook.fromJson,
  (p) => (id: p.id, name: p.name),
);

List<T> _decodePresets<T>(
  String raw,
  T? Function(Object?) decode,
  ({String id, String name}) Function(T) identity,
) {
  try {
    final json = jsonDecode(raw);
    if (json is! List) {
      return const [];
    }
    final result = <T>[];
    final ids = <String>{};
    final names = <String>{};
    for (final item in json) {
      final preset = decode(item);
      if (preset == null) continue;
      final key = identity(preset);
      if (ids.contains(key.id) || names.contains(key.name.toLowerCase())) {
        continue;
      }
      ids.add(key.id);
      names.add(key.name.toLowerCase());
      result.add(preset);
    }
    return List.unmodifiable(result);
  } on FormatException {
    return const [];
  }
}

int? _integer(Object? value, int min, int max) =>
    value is int && value >= min && value <= max ? value : null;
bool? _boolean(Object? value) => value is bool ? value : null;
String? _choice(Object? value, List<String> choices) =>
    value is String && choices.contains(value) ? value : null;
List<int>? _accentSeeds(Object? value) =>
    value is List && value.every((v) => _integer(v, 0, 0xFFFFFFFF) != null)
    ? List<int>.unmodifiable(value.cast<int>())
    : null;
List<int> decodeAccentSeeds(String? raw) {
  if (raw == null) {
    return const [];
  }
  try {
    return _accentSeeds(jsonDecode(raw)) ?? const [];
  } on FormatException {
    return const [];
  }
}
