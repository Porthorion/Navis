import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/appearance_presets.dart';
import 'package:navis/src/common/preset_names.dart';
import 'package:navis/src/theme/color_adjustment.dart';
import 'package:navis/src/theme/navis_theme.dart' show presetColors;
import 'package:navis/src/features/settings/domain/navis_density.dart';
import 'package:navis/src/features/settings/domain/now_playing_background.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/theme/navis_corner_style.dart';

void main() {
  test('cover art is rounded by default', () {
    expect(const AppSettingsModel.defaults().coverArtShape, 'rounded');
  });

  test('tuning clamps and resolves Light independently from Dark and OLED', () {
    const tuning = ColorTuning(vividness: 20, lightDepth: -20, darkDepth: 3);
    expect(
      tuning.forMode(dark: false),
      const ColorAdjustment(vividness: 5, depth: -5),
    );
    expect(
      tuning.forMode(dark: true),
      const ColorAdjustment(vividness: 5, depth: 3),
    );
    expect(
      tuning,
      const ColorTuning(vividness: 5, lightDepth: -5, darkDepth: 3),
    );
    expect(
      tuning.hashCode,
      const ColorTuning(vividness: 5, lightDepth: -5, darkDepth: 3).hashCode,
    );
    expect(ColorTuning.none.forMode(dark: false), ColorAdjustment.none);
    expect(ColorTuning.none.forMode(dark: true), ColorAdjustment.none);
  });

  test('Tint and Controls clamp, resolve, copy and decode leniently', () {
    const tuning = ColorTuning(
      lightTint: 99,
      darkTint: -3,
      controls: NavisControlColor.white,
    );
    expect(tuning.lightTint, 5);
    expect(tuning.darkTint, 0);
    expect(const ColorAdjustment(tint: 99).tint, 5);
    for (final tint in [-3, -1, 0]) {
      expect(ColorAdjustment(tint: tint).tint, 0);
    }
    expect(tuning.forMode(dark: false).tint, 5);
    expect(tuning.forMode(dark: true).controls, NavisControlColor.white);
    expect(tuning.copyWith(darkTint: 3).lightTint, 5);
    expect(tuning.copyWith(darkTint: 3).controls, NavisControlColor.white);
    final settings = const AppSettingsModel.defaults().copyWith(
      surfaceTintLight: 5,
      surfaceTintDark: 3,
      controlColor: 'white',
    );
    final captured = AppearanceSnapshot.capture(settings);
    expect(AppearanceSnapshot.fromJson(captured.toJson()), captured);
    expect(settings.colorTuning, tuning.copyWith(darkTint: 3));
    for (final value in [null, -1, 6, 1.5, '3']) {
      expect(
        AppearanceSnapshot.fromJson({
          'surfaceTintLight': value,
          'surfaceTintDark': value,
        }).toJson(),
        isEmpty,
      );
    }
    for (final value in [null, 'unknown', 1, true]) {
      expect(
        AppearanceSnapshot.fromJson({'controlColor': value}).toJson(),
        isEmpty,
      );
    }
  });

  test('accent swatches share lenient ARGB decoding with Look snapshots', () {
    expect(decodeAccentSeeds('[0,4294967295]'), [0, 0xFFFFFFFF]);
    for (final raw in [
      null,
      '',
      'bad',
      '{}',
      '[1,-1]',
      '[1,1.5]',
      '["blue"]',
    ]) {
      expect(decodeAccentSeeds(raw), isEmpty);
    }
  });

  test(
    'Looks decode version 1 only, keep valid optional fields and dedupe',
    () {
      final look = AppearanceLook(
        id: 'a',
        name: 'Warm',
        snapshot: AppearanceSnapshot.capture(const AppSettingsModel.defaults()),
      );
      final json = look.toJson();
      final decoded = decodeAppearanceLooks(
        jsonEncode([
          json,
          <String, Object?>{},
          null,
          {...json, 'id': 'b', 'name': 'WARM'},
          {...json, 'name': 'Other'},
          {...json, 'id': 'c', 'version': 2},
          {...json, 'id': 'd', 'snapshot': 'broken'},
          {
            ...json,
            'id': 'e',
            'name': 'Partial',
            'snapshot': {
              'themeMode': 'unknown',
              'oledForAuto': 'bad',
              'surfaceDepthLight': 6,
              'nightScheduleStartMinutes': 1440,
              'flatAreas': -1,
              'colorSchemeSeed': -1,
              'cornerStyle': null,
              'artistViewMode': 'list',
              'colorVividness': -2,
              'futureField': true,
            },
          },
        ]),
      );
      expect(decoded.map((p) => p.id), ['a', 'e']);
      expect(decoded.first.snapshot, look.snapshot);
      expect(decoded.last.snapshot.toJson(), {
        'artistViewMode': 'list',
        'colorVividness': -2,
      });
      for (final raw in ['bad', '{}', 'null']) {
        expect(decodeAppearanceLooks(raw), isEmpty);
      }
    },
  );

  final layoutEdits = <String, AppSettingsModel>{
    'coverArtShape': const AppSettingsModel.defaults().copyWith(
      coverArtShape: 'circle',
    ),
    'nowPlayingArtShape': const AppSettingsModel.defaults().copyWith(
      nowPlayingArtShape: 'square',
    ),
    'miniPlayerArtShape': const AppSettingsModel.defaults().copyWith(
      miniPlayerArtShape: 'circle',
    ),
    'artistCardShape': const AppSettingsModel.defaults().copyWith(
      artistCardShape: 'rounded',
    ),
    'gridArtworkSize': const AppSettingsModel.defaults().copyWith(
      gridArtworkSize: GridArtworkSize.large,
    ),
    'density': const AppSettingsModel.defaults().copyWith(
      density: NavisDensity.compact,
    ),
    'artistViewMode': const AppSettingsModel.defaults().copyWith(
      artistViewMode: 'list',
    ),
    'albumGridDensity': const AppSettingsModel.defaults().copyWith(
      albumGridDensity: 6,
    ),
    'miniPlayerStyle': const AppSettingsModel.defaults().copyWith(
      miniPlayerStyle: 'compact',
    ),
    'miniPlayerProgress': const AppSettingsModel.defaults().copyWith(
      miniPlayerProgress: 'fill',
    ),
    'nowPlayingLayout': const AppSettingsModel.defaults().copyWith(
      nowPlayingLayout: 'classic',
    ),
    'nowPlayingTitleAlign': const AppSettingsModel.defaults().copyWith(
      nowPlayingTitleAlign: 'start',
    ),
    'lyricsModeStyle': const AppSettingsModel.defaults().copyWith(
      lyricsModeStyle: 'immersive',
    ),
    'waveformStyle': const AppSettingsModel.defaults().copyWith(
      waveformStyle: 'smooth',
    ),
  };
  final layoutJson = <String, Object?>{
    'coverArtShape': 'circle',
    'nowPlayingArtShape': 'square',
    'miniPlayerArtShape': 'circle',
    'artistCardShape': 'rounded',
    'gridArtworkSize': 'large',
    'density': 'compact',
    'artistViewMode': 'list',
    'albumGridDensity': 6,
    'miniPlayerStyle': 'compact',
    'miniPlayerProgress': 'fill',
    'nowPlayingLayout': 'classic',
    'nowPlayingTitleAlign': 'start',
    'lyricsModeStyle': 'immersive',
    'waveformStyle': 'smooth',
  };
  for (final entry in layoutEdits.entries) {
    test('${entry.key} is captured, round-trips and makes the Look Custom', () {
      final captured = AppearanceSnapshot.capture(
        const AppSettingsModel.defaults(),
      );
      final look = AppearanceLook(id: 'base', name: 'Base', snapshot: captured);
      final edited = entry.value.copyWith(
        appearanceLooks: [look],
        selectedAppearanceLookId: look.id,
      );
      final snapshot = AppearanceSnapshot.capture(edited);
      expect(snapshot.toJson()[entry.key], layoutJson[entry.key]);
      expect(AppearanceSnapshot.fromJson(snapshot.toJson()), snapshot);
      expect(snapshot, isNot(captured));
      expect(matchingAppearanceLookId(edited), isNull);
      expect(storedAppearanceLookId(edited), look.id);
    });

    test(
      'missing ${entry.key} matches without weakening snapshot equality',
      () {
        final full = AppearanceSnapshot.capture(
          const AppSettingsModel.defaults(),
        );
        final json = full.toJson()..remove(entry.key);
        final partial = AppearanceSnapshot.fromJson(json);
        final look = AppearanceLook(
          id: 'partial',
          name: 'Partial',
          snapshot: partial,
        );
        expect(partial, isNot(full));
        expect(
          matchingAppearanceLookId(
            entry.value.copyWith(
              appearanceLooks: [look],
              selectedAppearanceLookId: look.id,
            ),
          ),
          look.id,
        );
      },
    );
  }

  test(
    'mini player keys decode leniently, stay optional and keep version 1',
    () {
      for (final raw in <Object?>['Floating', 1, 'bar', null]) {
        expect(
          AppearanceSnapshot.fromJson({
            'miniPlayerStyle': raw,
            'miniPlayerProgress': raw,
          }).toJson(),
          isEmpty,
          reason: '$raw',
        );
      }
      final old = AppearanceSnapshot.fromJson(const {'themeMode': 'dark'});
      expect(old.miniPlayerStyle, isNull);
      expect(old.miniPlayerProgress, isNull);
      expect(old.toJson(), {'themeMode': 'dark'});
      // An old Look (no keys) still matches after the style changes.
      final look = AppearanceLook(id: 'old', name: 'Old', snapshot: old);
      final settings = const AppSettingsModel.defaults().copyWith(
        themeMode: 'dark',
        miniPlayerStyle: 'compact',
        appearanceLooks: [look],
        selectedAppearanceLookId: look.id,
      );
      expect(matchingAppearanceLookId(settings), look.id);
      expect(
        AppearanceLook(
          id: 'new',
          name: 'New',
          snapshot: AppearanceSnapshot.capture(settings),
        ).toJson()['version'],
        1,
      );
    },
  );

  test(
    'a saved Look keeps Docked and maps the retired Docked Compact to Compact',
    () {
      for (final (key, applied) in [
        ('compact', 'compact'),
        ('floating', 'floating'),
        ('dockedCompact', 'compact'),
        ('docked', 'docked'),
      ]) {
        expect(AppearanceSnapshot.fromJson({'miniPlayerStyle': key}).toJson(), {
          'miniPlayerStyle': applied,
        });
      }
    },
  );

  test('Now Playing keys decode leniently and stay optional', () {
    for (final raw in <Object?>['Classic', 'compact', 1, null]) {
      expect(
        AppearanceSnapshot.fromJson({
          'nowPlayingLayout': raw,
          'nowPlayingTitleAlign': raw,
          'lyricsModeStyle': raw,
          'waveformStyle': raw,
        }).toJson(),
        isEmpty,
        reason: '$raw',
      );
    }
    for (final layout in AppSettingsModel.nowPlayingLayouts) {
      expect(
        AppearanceSnapshot.fromJson({'nowPlayingLayout': layout}).toJson(),
        {'nowPlayingLayout': layout},
      );
    }
  });

  test('version-1 Looks read layout keys again', () {
    final look = AppearanceLook.fromJson({
      'id': 'old',
      'name': 'Old',
      'version': 1,
      'snapshot': layoutJson,
    })!;
    expect(look.snapshot.toJson(), layoutJson);
    expect(
      AppearanceSnapshot.fromJson(const {'albumGridDensity': null}).toJson(),
      {'albumGridDensity': null},
    );
    for (final invalid in [0, 101, '6']) {
      expect(
        AppearanceSnapshot.fromJson({'albumGridDensity': invalid}).toJson(),
        isEmpty,
      );
    }
  });

  test('snapshot ignores retired tuning reference and includes every captured value', () {
    final captured = AppearanceSnapshot.capture(
      const AppSettingsModel.defaults(),
    );
    final json = captured.toJson();
    expect(AppearanceSnapshot.fromJson(json), captured);
    expect(
      AppearanceSnapshot.fromJson({...json, 'tuningPresetId': 'deleted'}),
      captured,
    );
    expect(
      AppearanceSnapshot.fromJson({...json, 'tuningPresetId': 'deleted'})
          .toJson(),
      json,
    );
    expect(json, isNot(contains('tuningPresetId')));
    for (final key in json.keys) {
      final modified = {...json}..remove(key);
      expect(
        AppearanceSnapshot.fromJson(modified),
        isNot(captured),
        reason: key,
      );
    }
    expect(json.keys, isNot(contains('homeSectionsHidden')));
    expect(json.keys, isNot(contains('showArtistsPage')));
    expect(json.keys, isNot(contains('desktopNavbarStyle')));
  });

  group('Auto Looks', () {
    test('the Auto filter drops theme mode, OLED and the night schedule', () {
      const look = AppearanceSnapshot(
        themeMode: 'oled',
        oledForAuto: true,
        colorStyle: 'pastel',
        colorSchemeSeed: 0xFF123456,
        nightScheduleEnabled: true,
        nightScheduleStartMinutes: 1,
        nightScheduleEndMinutes: 2,
        cornerStyle: 'square',
        albumGridDensity: 4,
      );
      final filtered = autoLookSnapshot(look);
      expect(filtered.toJson().keys.toSet(), {
        'colorStyle',
        'colorSchemeSeed',
        'cornerStyle',
        'albumGridDensity',
      });
      expect(filtered.themeMode, isNull);
      expect(filtered.oledForAuto, isNull);
      expect(filtered.nightScheduleEnabled, isNull);
      expect(filtered.colorStyle, 'pastel');
      // Nullable settings the Look clears stay cleared.
      const clears = AppearanceSnapshot(
        themeMode: 'dark',
        clearColorSchemeSeed: true,
        clearAlbumGridDensity: true,
      );
      expect(autoLookSnapshot(clears).clearColorSchemeSeed, isTrue);
      expect(autoLookSnapshot(clears).clearAlbumGridDensity, isTrue);
      expect(autoLookSnapshot(clears).themeMode, isNull);
    });

    test('a Look matches despite Auto-owned fields only while Auto presets '
        'are on', () {
      final settings = const AppSettingsModel.defaults().copyWith(
        themeMode: 'system',
        colorStyle: 'pastel',
      );
      final look = AppearanceLook(
        id: 'a',
        name: 'A',
        snapshot: AppearanceSnapshot.capture(
          settings.copyWith(themeMode: 'oled'),
        ),
      );
      final off = settings.copyWith(appearanceLooks: [look]);
      expect(matchingAppearanceLookId(off), isNull);
      final on = off.copyWith(autoLooksEnabled: true);
      expect(matchingAppearanceLookId(on), 'a');
      final tweaked = on.copyWith(colorStyle: 'neutral');
      expect(matchingAppearanceLookId(tweaked), isNull);
      // The switch stays on after leaving Auto; Auto owns nothing then.
      final left = on.copyWith(themeMode: 'light');
      expect(matchingAppearanceLookId(left), isNull);
    });
  });

  group('Starter Looks', () {
    const defaults = AppSettingsModel.defaults();
    AppearanceLook starter(String id) =>
        starterAppearanceLooks.singleWhere((look) => look.id == id);

    /// Settings with a starter's fields applied (all other fields untouched).
    AppSettingsModel apply(AppSettingsModel base, AppearanceSnapshot s) =>
        base.copyWith(
          themeMode: s.themeMode,
          colorStyle: s.colorStyle,
          colorSchemeSeed: s.colorSchemeSeed,
          controlColor: s.controlColor,
          nowPlayingBackground: s.nowPlayingBackground == null
              ? null
              : NowPlayingBackground.parse(s.nowPlayingBackground),
          nowPlayingArtShape: s.nowPlayingArtShape,
          cornerStyle: s.cornerStyle == null
              ? null
              : NavisCornerStyle.values.byName(s.cornerStyle!),
          flatSurfaces: s.flatSurfaces,
          density: s.density == null ? null : NavisDensity.parse(s.density),
          albumArtShade: s.albumArtShade,
          albumArtColoredShade: s.albumArtColoredShade,
        );

    test('four starters carry exactly the briefed fields', () {
      expect(starterAppearanceLooks.map((l) => l.id), [
        'starter.navis',
        'starter.paper',
        'starter.cinema',
        'starter.evening',
      ]);
      for (final look in starterAppearanceLooks) {
        expect(look.snapshot.toJson().keys.toSet(), {
          'themeMode',
          'colorStyle',
          'colorSchemeSeed',
          'controlColor',
          'nowPlayingBackground',
          'nowPlayingArtShape',
          'cornerStyle',
          'flatSurfaces',
          'density',
          'albumArtShade',
          if (look.id == 'starter.cinema') 'albumArtColoredShade',
        }, reason: look.id);
      }
      expect(starter('starter.navis').snapshot.colorSchemeSeed, 0xFFFFA08C);
      expect(starter('starter.paper').snapshot.flatSurfaces, isTrue);
      expect(starter('starter.cinema').snapshot.albumArtColoredShade, isTrue);
      expect(starter('starter.evening').snapshot.nowPlayingArtShape, 'circle');
    });

    test('teal, indigo and amber seeds equal their preset colours', () {
      int seed(String name) =>
          presetColors.singleWhere((c) => c.name == name).color.toARGB32();
      expect(starter('starter.paper').snapshot.colorSchemeSeed, seed('Teal'));
      expect(
        starter('starter.cinema').snapshot.colorSchemeSeed,
        seed('Indigo'),
      );
      expect(
        starter('starter.evening').snapshot.colorSchemeSeed,
        seed('Amber'),
      );
    });

    test('each starter matches once applied and ignores unlisted settings', () {
      for (final look in starterAppearanceLooks) {
        final applied = apply(
          defaults.copyWith(
            dynamicAlbumColorEnabled: true,
            nightScheduleEnabled: true,
            miniPlayerStyle: 'compact',
            colorVividness: 3,
            nowPlayingLayout: 'compact',
          ),
          look.snapshot,
        );
        expect(matchingAppearanceLookId(applied), look.id, reason: look.id);
        final json = look.snapshot.toJson();
        for (final key in const [
          'dynamicAlbumColorEnabled',
          'nightScheduleEnabled',
          'miniPlayerStyle',
          'colorVividness',
          'nowPlayingLayout',
        ]) {
          expect(json, isNot(contains(key)), reason: '${look.id} $key');
        }
      }
    });

    test('matching: edit a listed field is Custom with the origin kept', () {
      final navis = starter('starter.navis').snapshot;
      var settings = apply(
        defaults,
        navis,
      ).copyWith(selectedAppearanceLookId: 'starter.navis');
      expect(matchingAppearanceLookId(settings), 'starter.navis');
      expect(storedAppearanceLookId(settings), 'starter.navis');
      // A field the starter does not set keeps it selected.
      expect(
        matchingAppearanceLookId(settings.copyWith(coverArtShape: 'circle')),
        'starter.navis',
      );
      settings = settings.copyWith(cornerStyle: NavisCornerStyle.square);
      expect(matchingAppearanceLookId(settings), isNull);
      expect(storedAppearanceLookId(settings), 'starter.navis');
    });

    test('a user Look identical to a starter: the chosen one stays shown', () {
      final navis = starter('starter.navis').snapshot;
      final settings = apply(defaults, navis).copyWith(
        appearanceLooks: [
          AppearanceLook(id: 'mine', name: 'Mine', snapshot: navis),
        ],
      );
      expect(matchingAppearanceLookId(settings), 'starter.navis');
      expect(matchingAppearanceLookId(settings, prefer: 'mine'), 'mine');
      expect(
        matchingAppearanceLookId(
          settings.copyWith(selectedAppearanceLookId: 'mine'),
        ),
        'mine',
      );
    });

    test('Auto-owned fields are ignored in Auto mode for starters', () {
      final paper = starter('starter.paper').snapshot;
      final settings = apply(
        defaults,
        paper,
      ).copyWith(themeMode: 'system', autoLooksEnabled: true);
      expect(matchingAppearanceLookId(settings), 'starter.paper');
      expect(
        matchingAppearanceLookId(settings.copyWith(autoLooksEnabled: false)),
        isNull,
      );
    });

    test('starters list first and their names are reserved', () {
      final user = AppearanceLook(
        id: 'u',
        name: 'Mine',
        snapshot: const AppearanceSnapshot(themeMode: 'light'),
      );
      expect(
        allAppearanceLooks(defaults.copyWith(appearanceLooks: [user]))
            .map((l) => l.id),
        [...starterAppearanceLooks.map((l) => l.id), 'u'],
      );
      expect(
        reservedAppearanceLookNames,
        containsAll(['default', 'navis', 'paper', 'cinema', 'evening']),
      );
      expect(
        validatePresetName(
          ' PAPER ',
          presets: const [],
          reservedNames: reservedAppearanceLookNames,
        ),
        PresetFailure.reservedName,
      );
    });

    test('a legacy user Look named Paper still decodes', () {
      final looks = decodeAppearanceLooks(
        jsonEncode([
          {
            'id': 'legacy',
            'name': 'Paper',
            'version': 1,
            'snapshot': {'themeMode': 'light'},
          },
        ]),
      );
      expect(looks.single.name, 'Paper');
    });
  });

  group('Look baseline', () {
    const baseline = AppearanceLookBaseline(
      lookId: 'starter.paper',
      snapshot: AppearanceSnapshot(themeMode: 'light', density: 'compact'),
    );

    test('shares the Looks JSON without becoming a Look', () {
      const look = AppearanceLook(
        id: 'a',
        name: 'Mine',
        snapshot: AppearanceSnapshot(themeMode: 'dark'),
      );
      final raw = encodeAppearanceLooks([look], baseline);
      expect(decodeAppearanceLooks(raw).map((l) => l.id), ['a']);
      final decoded = decodeAppearanceLookBaseline(raw);
      expect(decoded?.lookId, 'starter.paper');
      expect(decoded?.snapshot, baseline.snapshot);
      expect(encodeAppearanceLooks([look], null), isNot(contains('baseline')));
    });

    test('unreadable storage has no baseline', () {
      for (final raw in <String>[
        '',
        'nope',
        '{}',
        '[]',
        '[{"baseline": 3}]',
        '[{"baseline": {"lookId": 1, "snapshot": {}}}]',
      ]) {
        expect(decodeAppearanceLookBaseline(raw), isNull, reason: raw);
      }
    });

    test('modified compares the baseline keys, whichever the Look carries', () {
      final settings = const AppSettingsModel.defaults().copyWith(
        themeMode: 'light',
        homeDensity: NavisDensity.compact,
        selectedAppearanceLookId: 'starter.paper',
        appearanceLookBaseline: baseline,
      );
      expect(isAppearanceLookModified(settings), isFalse);
      expect(
        isAppearanceLookModified(
          settings.copyWith(homeDensity: NavisDensity.comfortable),
        ),
        isTrue,
      );
      // Keys the baseline lacks, and a baseline whose Look is gone, never count.
      expect(
        isAppearanceLookModified(settings.copyWith(coverArtShape: 'circle')),
        isFalse,
      );
      expect(
        isAppearanceLookModified(
          settings.copyWith(
            homeDensity: NavisDensity.comfortable,
            appearanceLookBaseline: const AppearanceLookBaseline(
              lookId: 'gone',
              snapshot: AppearanceSnapshot(density: 'compact'),
            ),
          ),
        ),
        isFalse,
      );
    });

    test('a baseline from before Waveform Style backfills it and then sees '
        'edits', () {
      final base = const AppSettingsModel.defaults().copyWith(
        selectedAppearanceLookId: 'starter.paper',
      );
      final old = AppearanceSnapshot.capture(base).toJson()
        ..remove('waveformStyle');
      final settings = base.copyWith(
        appearanceLookBaseline: AppearanceLookBaseline(
          lookId: 'starter.paper',
          snapshot: AppearanceSnapshot.fromJson(old),
        ),
      );
      final completed = completedAppearanceLookBaseline(settings);
      expect(completed?.snapshot.toJson(), contains('waveformStyle'));
      final other = AppSettingsModel.waveformStyles.firstWhere(
        (v) => v != settings.waveformStyle,
      );
      final backfilled = settings.copyWith(appearanceLookBaseline: completed);
      expect(isAppearanceLookModified(backfilled), isFalse);
      expect(
        isAppearanceLookModified(backfilled.copyWith(waveformStyle: other)),
        isTrue,
      );
    });

    test('a baseline from before Full Cover backfills it: turning it on shows '
        'Modified and reverting turns it off', () {
      final base = const AppSettingsModel.defaults().copyWith(
        selectedAppearanceLookId: 'starter.paper',
      );
      final old = AppearanceSnapshot.capture(base).toJson()
        ..remove('nowPlayingFullCover')
        ..remove('nowPlayingCardEffect')
        ..remove('nowPlayingPushStatusBar');
      final settings = base.copyWith(
        appearanceLookBaseline: AppearanceLookBaseline(
          lookId: 'starter.paper',
          snapshot: AppearanceSnapshot.fromJson(old),
        ),
      );
      final completed = completedAppearanceLookBaseline(settings);
      expect(
        completed?.snapshot.toJson(),
        allOf(
          contains('nowPlayingFullCover'),
          contains('nowPlayingCardEffect'),
          contains('nowPlayingPushStatusBar'),
        ),
      );
      final backfilled = settings.copyWith(appearanceLookBaseline: completed);
      expect(isAppearanceLookModified(backfilled), isFalse);
      final on = backfilled.copyWith(nowPlayingFullCover: true);
      expect(isAppearanceLookModified(on), isTrue);
      expect(
        isAppearanceLookModified(on.copyWith(nowPlayingFullCover: false)),
        isFalse,
      );
    });
  });
}
