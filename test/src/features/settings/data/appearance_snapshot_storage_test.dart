import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:navis/src/database/navis_database.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/settings/data/settings_repository.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/appearance_presets.dart';
import 'package:navis/src/features/settings/domain/flat_areas.dart';
import 'package:navis/src/features/settings/domain/navis_density.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/features/settings/domain/now_playing_background.dart';
import 'package:navis/src/features/settings/domain/now_playing_card_effect.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/color_adjustment.dart';
import 'package:navis/src/theme/navis_corner_style.dart';

import '../../../../helpers/test_database.dart';

void main() {
  test('capture reset apply restores every appearance field, preserves unrelated fields', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    final dao = database.appSettingsDao;
    final repository = SettingsRepository(dao);
    final settings = const AppSettingsModel.defaults().copyWith(
      themeMode: 'system',
      oledForAuto: true,
      colorStyle: 'immersive',
      colorSchemeSeed: 0xFFABCD12,
      dynamicAlbumColorEnabled: true,
      nightScheduleEnabled: true,
      nightScheduleStartMinutes: 123,
      nightScheduleEndMinutes: 456,
      albumArtShade: true,
      albumArtColoredShade: true,
      colorVividness: 4,
      surfaceDepthLight: -2,
      surfaceDepthDark: 3,
      surfaceTintLight: 5,
      surfaceTintDark: 3,
      controlColor: 'white',
      flatSurfaces: true,
      flatAreas: FlatAreas.fromBits(2),
      cornerStyle: NavisCornerStyle.square,
      coverArtShape: 'circle',
      nowPlayingArtShape: 'square',
      miniPlayerArtShape: 'circle',
      artistCardShape: 'rounded',
      gridArtworkSize: GridArtworkSize.large,
      albumGridDensity: 6,
      density: NavisDensity.compact,
      artistViewMode: 'list',
      nowPlayingBackground: NowPlayingBackground.artwork,
      miniPlayerStyle: 'compact',
      miniPlayerProgress: 'fill',
      nowPlayingLayout: 'upNext',
      nowPlayingTitleAlign: 'start',
      nowPlayingFullCover: true,
      nowPlayingCardEffect: NowPlayingCardEffect.glow,
      nowPlayingPushStatusBar: true,
      lyricsModeStyle: 'immersive',
      waveformStyle: 'smooth',
      keepTitleVersionVisible: false,
      appLocale: 'en',
      homeRecommendationsAutoAdvance: true,
    );
    await dao.applyAppearanceSnapshot(AppearanceSnapshot.capture(settings));
    await dao.updateAppLocale(settings.appLocale);
    await dao.updateHomeRecommendationsAutoAdvance(
      enabled: settings.homeRecommendationsAutoAdvance,
    );
    final original = AppearanceSnapshot.capture(await repository.getSettings());
    expect(
      original.toJson().length,
      37,
    ); // Every Look setting; tuning is Custom.
    await dao.applyAppearanceSnapshot(
      AppearanceSnapshot.capture(const AppSettingsModel.defaults()),
    );
    await repository.saveSettings(const AppSettingsModel.defaults());
    await dao.updateCustomColorPresets(jsonEncode([0xFF123456]));
    await dao.updateShowArtistsPage(enabled: false);
    await dao.updateDesktopNavbarStyle('icons');
    await dao.updateHomeSectionsHidden('["recentlyAdded"]');
    await dao.applyAppearanceSnapshot(
      AppearanceSnapshot.fromJson(original.toJson()),
    );
    final restored = await repository.getSettings();
    expect(AppearanceSnapshot.capture(restored), original);
    expect(restored.nowPlayingLayout, 'upNext');
    expect(restored.nowPlayingTitleAlign, 'start');
    expect(restored.nowPlayingFullCover, isTrue);
    expect(restored.nowPlayingCardEffect, NowPlayingCardEffect.glow);
    expect(restored.nowPlayingPushStatusBar, isTrue);
    expect(restored.lyricsModeStyle, 'immersive');
    expect(restored.waveformStyle, 'smooth');
    // Song Titles lives on the Interface page, not in a Look.
    expect(original.toJson().containsKey('keepTitleVersionVisible'), isFalse);
    expect(restored.keepTitleVersionVisible, isTrue);
    final container = ProviderContainer(overrides: withTestDatabase(database));
    addTearDown(container.dispose);
    // Language, saved swatches and recommendation auto-advance are not part
    // of a Look: applying one leaves them as they were.
    container.listen(customColorPresetsProvider, (_, _) {});
    expect(await container.read(customColorPresetsProvider.future), [
      0xFF123456,
    ]);
    expect(restored.appLocale, isNull);
    expect(restored.homeRecommendationsAutoAdvance, isFalse);
    expect(restored.showArtistsPage, isFalse);
    expect(restored.desktopNavbarStyle, 'icons');
    expect(restored.homeSectionsHidden, ['recentlyAdded']);
    expect(restored.scrobbleEnabled, isTrue);
  }, skip: !sqliteAvailable);

  AppearanceLook plainLook(Map<String, Object?> snapshot) => AppearanceLook(
    id: 'plain',
    name: 'Plain',
    snapshot: AppearanceSnapshot.fromJson({...snapshot, 'themeMode': 'light'}),
  );

  Future<AppSettingsModel> applyLook(
    NavisDatabase database,
    Map<String, Object?> snapshot,
  ) async {
    final dao = database.appSettingsDao;
    final repository = SettingsRepository(dao);
    await dao.getSettings();
    await dao.updateAppearanceLooks(
      selectedLookId: 'plain',
      looksJson: jsonEncode([plainLook(snapshot).toJson()]),
    );
    await dao.updateMiniPlayerStyle('compact');
    await dao.updateNowPlayingLayout('coverFirst');
    await dao.updateMiniPlayerProgress('fill');
    await dao.updateDesktopSidePanel(open: true, tab: 'info');
    await dao.updateDesktopSidePanelStyle('floating');
    await dao.updateLyricsModeStyle('immersive');
    final saved = (await repository.getSettings()).appearanceLooks.single;
    expect(saved.version, 1);
    await dao.applyAppearanceSnapshot(saved.snapshot);
    final after = await repository.getSettings();
    return after;
  }

  const nowPlayingKeys = [
    'nowPlayingLayout',
    'nowPlayingTitleAlign',
    'lyricsModeStyle',
  ];

  test('applying a Look writes its mini player style and progress, leaves '
      'the side panel alone', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    final before = await SettingsRepository(database.appSettingsDao)
        .getSettings();
    final captured = AppearanceSnapshot.capture(before).toJson();
    final after = await applyLook(database, {
      ...captured,
      'miniPlayerStyle': 'compact',
      'miniPlayerProgress': 'edgeLine',
    });
    expect(after.themeMode, 'light');
    expect(after.miniPlayerStyle, 'compact');
    expect(after.miniPlayerProgress, 'edgeLine');
    expect(after.desktopSidePanelOpen, isTrue);
    expect(after.desktopSidePanelTab, 'info');
    expect(after.desktopSidePanelStyle, 'floating');
    expect(matchingAppearanceLookId(after), 'plain');
  }, skip: !sqliteAvailable);

  test('applying a Look writes its Now Playing layout, title alignment and '
      'lyrics style', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    final before = await SettingsRepository(database.appSettingsDao)
        .getSettings();
    final after = await applyLook(database, {
      ...AppearanceSnapshot.capture(before).toJson(),
      'nowPlayingLayout': 'classic',
      'nowPlayingTitleAlign': 'start',
      'nowPlayingFullCover': true,
      'nowPlayingCardEffect': 'glow',
      'nowPlayingPushStatusBar': true,
      'lyricsModeStyle': 'coverStays',
    });
    expect(after.nowPlayingLayout, 'classic');
    expect(after.nowPlayingTitleAlign, 'start');
    expect(after.nowPlayingFullCover, isTrue);
    expect(after.nowPlayingCardEffect, NowPlayingCardEffect.glow);
    expect(after.nowPlayingPushStatusBar, isTrue);
    expect(after.lyricsModeStyle, 'coverStays');
    expect(matchingAppearanceLookId(after), 'plain');
  }, skip: !sqliteAvailable);

  test(
    'a Look saved with the retired Just the Music layout applies Modern',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final before = await SettingsRepository(database.appSettingsDao)
          .getSettings();
      await database.appSettingsDao.updateNowPlayingLayout('classic');
      final after = await applyLook(database, {
        ...AppearanceSnapshot.capture(before).toJson(),
        'nowPlayingLayout': 'justTheMusic',
      });
      expect(after.nowPlayingLayout, 'coverFirst');
    },
    skip: !sqliteAvailable,
  );

  test('applying a Look without the mini player or Now Playing keys keeps '
      'the stored values', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    final before = await SettingsRepository(database.appSettingsDao)
        .getSettings();
    final captured = AppearanceSnapshot.capture(before).toJson()
      ..remove('miniPlayerStyle')
      ..remove('miniPlayerProgress');
    nowPlayingKeys.forEach(captured.remove);
    final after = await applyLook(database, captured);
    expect(after.themeMode, 'light');
    expect(after.miniPlayerStyle, 'compact');
    expect(after.miniPlayerProgress, 'fill');
    expect(after.nowPlayingLayout, 'coverFirst');
    expect(after.lyricsModeStyle, 'immersive');
    expect(matchingAppearanceLookId(after), 'plain');
  }, skip: !sqliteAvailable);

  test('a Look carries only the waveform style; older Looks leave it alone, '
      'the other waveform settings never travel', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    final dao = database.appSettingsDao;
    await dao.getSettings();
    await dao.updateWaveformStyle('smooth');
    await dao.updateWaveformSeekBar('always');
    await dao.updateWaveformShowHandle(enabled: true);
    final before = await SettingsRepository(dao).getSettings();
    final captured = AppearanceSnapshot.capture(before).toJson();
    expect(captured['waveformStyle'], 'smooth');
    for (final key in [
      'waveformSeekBar',
      'waveformShowHandle',
      'waveformStoredOffWifi',
      'waveformDesktopBar',
    ]) {
      expect(captured.containsKey(key), isFalse, reason: key);
    }
    // An old snapshot (no key) and an unknown value keep the stored style.
    for (final raw in <Object?>[null, 'zigzag', 1]) {
      final old = {...captured}..remove('waveformStyle');
      final after = await applyLook(database, {
        ...old,
        if (raw != null) 'waveformStyle': raw,
      });
      expect(after.waveformStyle, 'smooth', reason: '$raw');
    }
    final applied = await applyLook(database, {
      ...captured,
      'waveformStyle': 'mirrored',
    });
    expect(applied.waveformStyle, 'mirrored');
    expect(applied.waveformSeekBar, 'always');
    expect(applied.waveformShowHandle, isTrue);
  }, skip: !sqliteAvailable);

  test('legacy queue and menu keys in a saved Look are ignored', () async {
    const legacy = <String, Object?>{
      'customizeQueueAndMenus': true,
      'queueBackground': 'artwork',
      'menuBackground': 'plain',
    };
    final defaults = AppearanceSnapshot.capture(
      const AppSettingsModel.defaults(),
    );
    for (final raw in <Map<String, dynamic>>[
      {...legacy},
      {'sheetStyle': 'theme'},
      {'sheetStyle': 'album_color', ...legacy},
    ]) {
      final snapshot = AppearanceSnapshot.fromJson({
        ...defaults.toJson(),
        ...raw,
      });
      final json = snapshot.toJson();
      for (final key in [...legacy.keys, 'sheetStyle']) {
        expect(json.containsKey(key), isFalse, reason: '$raw $key');
      }
      // A Look carrying them still matches a capture without them.
      expect(snapshot, defaults, reason: '$raw');
    }
    final database = createTestDatabase();
    addTearDown(database.close);
    final dao = database.appSettingsDao;
    await dao.getSettings();
    await dao.applyAppearanceSnapshot(
      AppearanceSnapshot.fromJson({'themeMode': 'dark', ...legacy}),
    );
    final row = (await dao.getSettings())!;
    expect(row.themeMode, 'dark');
    // The legacy columns are never written by a Look.
    expect(row.customizeQueueMenus, isFalse);
    expect(row.queueBackground, 'tinted');
    expect(row.menuBackground, 'tinted');
  }, skip: !sqliteAvailable);

  test('a saved Look with keepTitleVersionVisible ignores it', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    final dao = database.appSettingsDao;
    final repository = SettingsRepository(dao);
    await dao.getSettings();
    final full = AppearanceSnapshot.capture(await repository.getSettings())
        .toJson();
    final old = AppearanceSnapshot.fromJson({
      ...full,
      'keepTitleVersionVisible': false,
    });
    expect(old.toJson().containsKey('keepTitleVersionVisible'), isFalse);
    await dao.applyAppearanceSnapshot(old);
    expect((await repository.getSettings()).keepTitleVersionVisible, isTrue);
    await dao.updateKeepTitleVersionVisible(enabled: false);
    await dao.applyAppearanceSnapshot(old);
    expect((await repository.getSettings()).keepTitleVersionVisible, isFalse);
    // The setting is not part of a Look, so the Look is not Custom.
    expect(AppearanceSnapshot.capture(await repository.getSettings()), old);
  }, skip: !sqliteAvailable);

  for (final legacyDensity in <int?>[null, 6]) {
    test('old stored Look restores layout keys ($legacyDensity)', () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final dao = database.appSettingsDao;
      final repository = SettingsRepository(dao);
      await dao.getSettings();
      await database
          .update(database.appSettingsTable)
          .write(const AppSettingsTableCompanion(albumGridDensity: Value(4)));
      final before = await repository.getSettings();
      final legacy = {
        'id': 'old',
        'name': 'Old Look',
        'version': 1,
        'snapshot': {
          ...AppearanceSnapshot.capture(before).toJson(),
          'themeMode': 'light',
          'density': 'compact',
          'artistViewMode': 'list',
          'gridArtworkSize': 'large',
          'coverArtShape': 'circle',
          'nowPlayingArtShape': 'square',
          'miniPlayerArtShape': 'circle',
          'artistCardShape': 'rounded',
          'albumGridDensity': legacyDensity,
        },
      };
      await dao.updateAppearanceLooks(
        selectedLookId: 'old',
        looksJson: jsonEncode([legacy]),
      );
      final look = (await repository.getSettings()).appearanceLooks.single;
      await dao.applyAppearanceSnapshot(look.snapshot);
      final after = await repository.getSettings();
      expect(after.themeMode, 'light');
      expect(after.density, NavisDensity.compact);
      expect(after.artistViewMode, 'list');
      expect(after.gridArtworkSize, GridArtworkSize.large);
      expect(after.coverArtShape, 'circle');
      expect(after.nowPlayingArtShape, 'square');
      expect(after.miniPlayerArtShape, 'circle');
      expect(after.artistCardShape, 'rounded');
      expect(after.albumGridDensity, legacyDensity);
      expect(matchingAppearanceLookId(after), 'old');
    }, skip: !sqliteAvailable);
  }

  test(
    'stored Look without layout keys leaves layout unchanged and still matches',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final dao = database.appSettingsDao;
      final repository = SettingsRepository(dao);
      await dao.updateDensity(NavisDensity.compact);
      await dao.updateArtistViewMode('list');
      await dao.updateGridArtworkSize('large');
      await dao.updateCoverArtShape('circle');
      await dao.updateNowPlayingArtShape('square');
      await dao.updateMiniPlayerArtShape('circle');
      await dao.updateArtistCardShape('rounded');
      await database
          .update(database.appSettingsTable)
          .write(const AppSettingsTableCompanion(albumGridDensity: Value(6)));
      final before = await repository.getSettings();
      final json = AppearanceSnapshot.capture(before).toJson();
      <String>[
        'coverArtShape',
        'nowPlayingArtShape',
        'miniPlayerArtShape',
        'artistCardShape',
        'gridArtworkSize',
        'albumGridDensity',
        'density',
        'artistViewMode',
      ].forEach(json.remove);
      json['themeMode'] = 'light';
      await dao.updateAppearanceLooks(
        selectedLookId: 'partial',
        looksJson: jsonEncode([
          {'id': 'partial', 'name': 'Partial', 'version': 1, 'snapshot': json},
        ]),
      );
      final look = (await repository.getSettings()).appearanceLooks.single;
      await dao.applyAppearanceSnapshot(look.snapshot);
      final after = await repository.getSettings();
      expect(
        AppearanceSnapshot.capture(after),
        AppearanceSnapshot.capture(before.copyWith(themeMode: 'light')),
      );
      expect(matchingAppearanceLookId(after), 'partial');
      expect(after.appearanceLooks.single.snapshot.toJson(), json);
    },
    skip: !sqliteAvailable,
  );

  test('captured null clears seed and legacy artwork size', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    final repository = SettingsRepository(database.appSettingsDao);
    final initial = AppearanceSnapshot.capture(await repository.getSettings());
    await database.appSettingsDao.updateColorSchemeSeed(1);
    await database
        .update(database.appSettingsTable)
        .write(const AppSettingsTableCompanion(albumGridDensity: Value(4)));
    await database.appSettingsDao.applyAppearanceSnapshot(
      AppearanceSnapshot.fromJson(initial.toJson()),
    );
    final restored = await repository.getSettings();
    expect(restored.colorSchemeSeed, isNull);
    expect(restored.albumGridDensity, isNull);
  }, skip: !sqliteAvailable);

  test(
    'optional invalid fields retain current values, valid field applies',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final dao = database.appSettingsDao;
      final repository = SettingsRepository(dao);
      await dao.updateColorTuning(
        const ColorTuning(
          vividness: 2,
          lightDepth: 4,
          darkDepth: -3,
          lightTint: 3,
          darkTint: 5,
          controls: NavisControlColor.white,
        ),
      );
      final before = await repository.getSettings();
      await dao.applyAppearanceSnapshot(
        AppearanceSnapshot.fromJson(const {
          'themeMode': 'bad',
          'colorSchemeSeed': 'bad',
          'surfaceDepthLight': -6,
          'surfaceTintLight': 6,
          'surfaceTintDark': -1,
          'controlColor': 'unknown',
          'nightScheduleStartMinutes': 1440,
          'coverArtShape': 'bad',
          'nowPlayingArtShape': false,
          'miniPlayerArtShape': 7,
          'artistCardShape': 2,
          'gridArtworkSize': 'huge',
          'albumGridDensity': 0,
          'density': 'dense',
          'artistViewMode': 'list',
        }),
      );
      final after = await repository.getSettings();
      expect(
        AppearanceSnapshot.capture(after),
        AppearanceSnapshot.capture(before.copyWith(artistViewMode: 'list')),
      );
    },
    skip: !sqliteAvailable,
  );
}
