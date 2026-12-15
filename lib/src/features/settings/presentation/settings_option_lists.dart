import 'package:navis/l10n/app_localizations.dart';

/// The `(value, label)` pairs of the choice rows that Settings search also
/// indexes as options (SS1 P3): the row builds its sheet from the list and
/// the search entry reads the same labels, so the two cannot drift apart.
List<(String, String)> replayGainModeOptions(AppLocalizations l) =>
    <(String, String)>[
      ('off', l.playbackSettingsReplayGainModeOff),
      ('smart', l.playbackSettingsReplayGainModeSmart),
      ('track', l.playbackSettingsReplayGainModeTrack),
      ('album', l.playbackSettingsReplayGainModeAlbum),
    ];

List<(String, String)> crossfadeTypeOptions(AppLocalizations l) =>
    <(String, String)>[
      ('normal', l.playbackSettingsCrossfadeTypeNormal),
      ('smart', l.playbackSettingsCrossfadeTypeSmart),
    ];

List<(String, String)> themeModeOptions(AppLocalizations l) =>
    <(String, String)>[
      ('light', l.appearanceThemeLight),
      ('dark', l.appearanceThemeDark),
      ('oled', l.appearanceThemeOled),
      ('system', l.appearanceThemeSystem),
    ];
