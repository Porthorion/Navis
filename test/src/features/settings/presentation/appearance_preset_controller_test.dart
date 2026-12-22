import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/settings/data/settings_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/common/preset_names.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/appearance_presets.dart';
import 'package:navis/src/features/settings/presentation/appearance_preset_pickers.dart';
import 'package:navis/src/features/settings/domain/navis_density.dart';
import 'package:navis/src/features/settings/presentation/appearance_preset_controller.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/features/player/presentation/playback_adjustment_controller.dart';
import 'package:navis/src/features/player/domain/playback_adjustments.dart';
import 'package:navis/src/theme/color_adjustment.dart';

import '../../../../helpers/test_database.dart';

class _MockSettingsRepository extends Mock implements SettingsRepository;

void main() {
  test(
    'playback presets follow external deletion before another save',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final container = ProviderContainer(
        overrides: withTestDatabase(
          database,
          overrides: [
            audioHandlerProvider.overrideWithValue(null),
            playbackAdjustmentCapabilitiesProvider.overrideWithValue(
              PlaybackAdjustmentCapabilities.android,
            ),
          ],
        ),
      );
      addTearDown(container.dispose);
      container.listen(appSettingsProvider, (_, _) {});
      await container.read(appSettingsProvider.future);
      final playback = container.read(playbackAdjustmentsProvider.notifier);
      await container.read(playbackAdjustmentsProvider.future);
      await playback.savePreset('Old');
      await database.appSettingsDao.updatePlaybackAdjustments(
        speed: 1,
        pitchSemitones: 0,
        selectedPresetId: null,
        presetsJson: '[]',
      );
      await container
          .read(settingsRepositoryProvider)
          .watchSettings()
          .firstWhere((s) => s.playbackPresets.isEmpty);
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(playbackAdjustmentsProvider).requireValue.presets,
        isEmpty,
      );
      await playback.savePreset('New');
      expect(
        (await container.read(settingsRepositoryProvider).getSettings())
            .playbackPresets
            .map((p) => p.name),
        ['New'],
      );
    },
    skip: !sqliteAvailable,
  );

  test(
    'bulk reset drains writes and subsequent saves keep both libraries empty',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final container = ProviderContainer(
        overrides: withTestDatabase(
          database,
          overrides: [
            audioHandlerProvider.overrideWithValue(null),
            playbackAdjustmentCapabilitiesProvider.overrideWithValue(
              PlaybackAdjustmentCapabilities.android,
            ),
          ],
        ),
      );
      addTearDown(container.dispose);
      container.listen(appSettingsProvider, (_, _) {});
      await container.read(appSettingsProvider.future);
      final playback = container.read(playbackAdjustmentsProvider.notifier);
      await container.read(playbackAdjustmentsProvider.future);
      final looks = container.read(appearanceLooksControllerProvider.notifier);
      await playback.savePreset('Old speed');
      await looks.saveAsNew('Old look');
      await playback.setValues(
        const PlaybackAdjustments(speed: 1.25, pitchSemitones: 2),
      );
      final savingLook = looks.saveAsNew('Queued look');
      await looks.deleteAllPresets();
      await savingLook;
      expect(
        container.read(playbackAdjustmentsProvider).requireValue.presets,
        isEmpty,
      );
      expect(
        container
            .read(playbackAdjustmentsProvider)
            .requireValue
            .selectedPresetId,
        isNull,
      );
      expect(container.read(appearanceLooksControllerProvider).looks, isEmpty);
      await playback.flush();
      await playback.savePreset('New speed');
      await looks.saveAsNew('New look');
      final settings = await container
          .read(settingsRepositoryProvider)
          .getSettings();
      expect(settings.playbackPresets.map((p) => p.name), ['New speed']);
      expect(settings.appearanceLooks.map((p) => p.name), ['New look']);
      expect(settings.playbackSpeed, 1.25);
      expect(settings.playbackPitchSemitones, 2);
    },
    skip: !sqliteAvailable,
  );

  test(
    'bulk reset keeps normal playback unselected across later settings writes',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final container = ProviderContainer(
        overrides: withTestDatabase(
          database,
          overrides: [audioHandlerProvider.overrideWithValue(null)],
        ),
      );
      addTearDown(container.dispose);
      container.listen(appSettingsProvider, (_, _) {});
      await container.read(appSettingsProvider.future);
      final playback = container.read(playbackAdjustmentsProvider.notifier);
      await container.read(playbackAdjustmentsProvider.future);
      final looks = container.read(appearanceLooksControllerProvider.notifier);
      await playback.savePreset('Old speed');
      await looks.deleteAllPresets();
      await looks.saveAsNew('New look');
      await Future<void>.delayed(Duration.zero);
      await playback.flush();
      final settings = await container
          .read(settingsRepositoryProvider)
          .getSettings();
      expect(settings.playbackPresets, isEmpty);
      expect(settings.selectedPlaybackPresetId, isNull);
      expect(settings.playbackSpeed, 1);
    },
    skip: !sqliteAvailable,
  );

  test('tuning previews, clears and commits the three values', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    final container = ProviderContainer(overrides: withTestDatabase(database));
    addTearDown(container.dispose);
    container.listen(colorTuningControllerProvider, (_, _) {});
    await container.read(appSettingsProvider.future);
    final controller = container.read(colorTuningControllerProvider.notifier);
    const tuning = ColorTuning(vividness: 1, lightDepth: 2, darkDepth: -3);
    controller.preview(tuning);
    expect(container.read(effectiveColorTuningProvider), tuning);
    expect(
      (await container.read(settingsRepositoryProvider).getSettings())
          .colorTuning,
      ColorTuning.none,
    );
    controller.clearPreview();
    expect(container.read(effectiveColorTuningProvider), ColorTuning.none);
    expect(await controller.commit(tuning), isNull);
    expect(container.read(colorTuningControllerProvider).tuning, tuning);
    expect(container.read(colorTuningPreviewProvider), isNull);
  }, skip: !sqliteAvailable);

  test(
    'failed commit clears preview and the next command can succeed',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final repository = SettingsRepository(database.appSettingsDao);
      final mock = _MockSettingsRepository();
      var fail = true;
      when(mock.watchSettings).thenAnswer((_) => repository.watchSettings());
      when(mock.getSettings).thenAnswer((_) async {
        if (fail) throw StateError('Test write failure');
        return await repository.getSettings();
      });
      final container = ProviderContainer(
        overrides: withTestDatabase(
          database,
          overrides: [settingsRepositoryProvider.overrideWithValue(mock)],
        ),
      );
      addTearDown(container.dispose);
      container.listen(colorTuningControllerProvider, (_, _) {});
      final controller = container.read(colorTuningControllerProvider.notifier);
      await container.read(appSettingsProvider.future);
      const tuning = ColorTuning(lightDepth: -2, darkDepth: 4);
      expect(await controller.commit(tuning), PresetFailure.persistence);
      expect(container.read(colorTuningPreviewProvider), isNull);
      expect(
        container.read(colorTuningControllerProvider).tuning,
        ColorTuning.none,
      );
      fail = false;
      expect(await controller.commit(tuning), isNull);
      expect(container.read(colorTuningControllerProvider).tuning, tuning);
      expect(container.read(colorTuningPreviewProvider), isNull);
    },
    skip: !sqliteAvailable,
  );

  test('queued tuning commits preserve the last requested values', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    final container = ProviderContainer(overrides: withTestDatabase(database));
    addTearDown(container.dispose);
    container.listen(colorTuningControllerProvider, (_, _) {});
    container.listen(appearanceLooksControllerProvider, (_, _) {});
    final controller = container.read(colorTuningControllerProvider.notifier);
    const one = ColorTuning(lightDepth: 1);
    const two = ColorTuning(darkDepth: 2);
    expect(
      await Future.wait([controller.commit(one), controller.commit(two)]),
      [null, null],
    );
    expect(
      (await container.read(settingsRepositoryProvider).getSettings())
          .colorTuning,
      two,
    );
  }, skip: !sqliteAvailable);

  test(
    'tuning and Looks state follows external targeted settings writes',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final container = ProviderContainer(
        overrides: withTestDatabase(database),
      );
      addTearDown(container.dispose);
      container.listen(colorTuningControllerProvider, (_, _) {});
      container.listen(appearanceLooksControllerProvider, (_, _) {});
      final tuningStates = <ColorTuningState>[];
      final looksStates = <AppearanceLooksState>[];
      container.listen(
        colorTuningControllerProvider,
        (_, s) => tuningStates.add(s),
      );
      container.listen(
        appearanceLooksControllerProvider,
        (_, s) => looksStates.add(s),
      );
      await container.read(appSettingsProvider.future);
      final look =
          (await container
                  .read(appearanceLooksControllerProvider.notifier)
                  .saveAsNew('Original'))
              .value!;
      await database.appSettingsDao.updateColorTuning(
        const ColorTuning(darkDepth: 4),
      );
      await container
          .read(settingsRepositoryProvider)
          .watchSettings()
          .firstWhere((s) => s.surfaceDepthDark == 4);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(colorTuningControllerProvider).tuning.darkDepth, 4);
      expect(
        container.read(appearanceLooksControllerProvider).selectedLookId,
        isNull,
      );
      expect(tuningStates, isNotEmpty);
      expect(looksStates, isNotEmpty);
      expect(
        await container
            .read(appearanceLooksControllerProvider.notifier)
            .apply(look.id),
        isA<AppearanceSnapshot>(),
      );
    },
    skip: !sqliteAvailable,
  );

  test(
    'Looks capture update apply rename delete and keep the chosen Look',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final container = ProviderContainer(
        overrides: withTestDatabase(database),
      );
      addTearDown(container.dispose);
      container.listen(colorTuningControllerProvider, (_, _) {});
      container.listen(appearanceLooksControllerProvider, (_, _) {});
      final controller = container.read(
        appearanceLooksControllerProvider.notifier,
      );
      final saved = await controller.saveAsNew('  Original  ');
      expect(saved.failure, isNull);
      final id = saved.value!.id;
      expect(saved.value!.version, 1);
      expect(saved.value!.snapshot.colorVividness, 0);
      expect(
        container.read(appearanceLooksControllerProvider).selectedLookId,
        id,
      );
      final duplicateValues = (await controller.saveAsNew('Same values'))
          .value!;
      // A new save is the chosen Look, even when its values match another.
      expect(
        container.read(appearanceLooksControllerProvider).selectedLookId,
        duplicateValues.id,
      );
      expect(
        (await controller.saveAsNew('ORIGINAL')).failure,
        PresetFailure.duplicateName,
      );
      expect(
        (await controller.saveAsNew('Default')).failure,
        PresetFailure.reservedName,
      );
      expect(
        (await controller.saveAsNew(' ')).failure,
        PresetFailure.emptyName,
      );
      expect(
        await controller.rename(id, 'Same values'),
        PresetFailure.duplicateName,
      );
      await database.appSettingsDao.updateThemeMode('light');
      expect(await controller.update(id), isNull);
      expect(
        container
            .read(appearanceLooksControllerProvider)
            .looks
            .first
            .snapshot
            .themeMode,
        'light',
      );
      expect(await controller.rename(id, ' Sunny '), isNull);
      expect(
        container.read(appearanceLooksControllerProvider).looks.first.name,
        'Sunny',
      );
      await database.appSettingsDao.updateThemeMode('oled');
      expect(await controller.apply(id), isA<AppearanceSnapshot>());
      expect(
        (await container.read(settingsRepositoryProvider).getSettings())
            .themeMode,
        'light',
      );
      expect(
        container.read(appearanceLooksControllerProvider).selectedLookId,
        id,
      );
      expect(
        await controller.apply(duplicateValues.id),
        isA<AppearanceSnapshot>(),
      );
      expect(
        (await container.read(settingsRepositoryProvider).getSettings())
            .themeMode,
        'dark',
      );
      expect(await controller.delete(duplicateValues.id), isNull);
      expect(
        container.read(appearanceLooksControllerProvider).selectedLookId,
        isNull,
      );
      expect(await controller.delete(id), isNull);
      expect(container.read(appearanceLooksControllerProvider).looks, isEmpty);
      expect(await controller.apply(id), isNull);
      expect(await controller.update(id), PresetFailure.notFound);
      expect(await controller.rename(id, 'Gone'), PresetFailure.notFound);
      expect(await controller.delete(id), PresetFailure.notFound);
    },
    skip: !sqliteAvailable,
  );

  test('Looks capture tuning values directly', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    final container = ProviderContainer(overrides: withTestDatabase(database));
    addTearDown(container.dispose);
    container.listen(colorTuningControllerProvider, (_, _) {});
    container.listen(appearanceLooksControllerProvider, (_, _) {});
    const saved = ColorTuning(vividness: 2, lightDepth: -3, darkDepth: 4);
    final tuning = container.read(colorTuningControllerProvider.notifier);
    await tuning.commit(saved);
    final looks = container.read(appearanceLooksControllerProvider.notifier);
    final look = (await looks.saveAsNew('My look')).value!;
    expect(look.snapshot.colorVividness, 2);
    expect(look.snapshot.surfaceDepthLight, -3);
    expect(look.snapshot.surfaceDepthDark, 4);
    await tuning.commit(
      const ColorTuning(vividness: -1, lightDepth: 4, darkDepth: -2),
    );
    expect(await looks.apply(look.id), isA<AppearanceSnapshot>());
    expect(container.read(colorTuningControllerProvider).tuning, saved);
    expect(
      container.read(appearanceLooksControllerProvider).selectedLookId,
      look.id,
    );
  }, skip: !sqliteAvailable);

  test(
    'partial stored Look stays selected after apply and Update captures layout',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final dao = database.appSettingsDao;
      final repository = SettingsRepository(dao);
      final json = AppearanceSnapshot.capture(await repository.getSettings())
          .toJson();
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
      await dao.updateAppearanceLooks(
        selectedLookId: null,
        looksJson: jsonEncode([
          {'id': 'partial', 'name': 'Partial', 'version': 1, 'snapshot': json},
        ]),
      );
      await dao.updateDensity(NavisDensity.compact);
      final container = ProviderContainer(
        overrides: withTestDatabase(database),
      );
      addTearDown(container.dispose);
      container.listen(appearanceLooksControllerProvider, (_, _) {});
      final controller = container.read(
        appearanceLooksControllerProvider.notifier,
      );
      expect(await controller.apply('partial'), isNotNull);
      expect(
        container.read(appearanceLooksControllerProvider).selectedLookId,
        'partial',
      );
      expect((await repository.getSettings()).density, NavisDensity.compact);
      expect(await controller.update('partial'), isNull);
      final saved =
          (await repository.getSettings()).appearanceLooks.single.snapshot;
      expect(saved.toJson(), hasLength(37));
      await dao.updateDensity(NavisDensity.comfortable);
      final restarted = ProviderContainer(
        overrides: withTestDatabase(database),
      );
      addTearDown(restarted.dispose);
      restarted.listen(appearanceLooksControllerProvider, (_, _) {});
      await restarted.read(appSettingsProvider.future);
      expect(
        restarted.read(appearanceLooksControllerProvider).selectedLookId,
        isNull,
      );
      expect(
        restarted.read(appearanceLooksControllerProvider).originLookId,
        'partial',
      );
      expect(
        await restarted
            .read(appearanceLooksControllerProvider.notifier)
            .update('partial'),
        isNull,
      );
      expect(
        restarted.read(appearanceLooksControllerProvider).selectedLookId,
        'partial',
      );
    },
    skip: !sqliteAvailable,
  );

  for (final matchedLook in [false, true]) {
    test(
      'apply and restore round-trip every snapshot field, matched Look=$matchedLook',
      () async {
        final database = createTestDatabase();
        addTearDown(database.close);
        final container = ProviderContainer(
          overrides: withTestDatabase(database),
        );
        addTearDown(container.dispose);
        container.listen(appearanceLooksControllerProvider, (_, _) {});
        final controller = container.read(
          appearanceLooksControllerProvider.notifier,
        );
        final repository = container.read(settingsRepositoryProvider);
        final target = (await controller.saveAsNew('Target')).value!;
        // Exercise all appearance fields, including both explicit nulls.
        final before = AppearanceSnapshot.fromJson(const {
          'themeMode': 'system',
          'oledForAuto': true,
          'colorStyle': 'immersive',
          'colorSchemeSeed': null,
          'dynamicAlbumColorEnabled': true,
          'nightScheduleEnabled': true,
          'nightScheduleStartMinutes': 123,
          'nightScheduleEndMinutes': 456,
          'albumArtShade': true,
          'albumArtColoredShade': true,
          'colorVividness': 4,
          'surfaceDepthLight': -2,
          'surfaceDepthDark': 3,
          'surfaceTintLight': 5,
          'surfaceTintDark': 3,
          'controlColor': 'white',
          'flatSurfaces': true,
          'flatAreas': 2,
          'cornerStyle': 'square',
          'coverArtShape': 'rounded',
          'nowPlayingArtShape': 'circle',
          'miniPlayerArtShape': 'square',
          'artistCardShape': 'square',
          'gridArtworkSize': 'large',
          'albumGridDensity': null,
          'density': 'compact',
          'artistViewMode': 'list',
          'nowPlayingBackground': 'artwork',
          'miniPlayerStyle': 'compact',
          'miniPlayerProgress': 'fill',
          'nowPlayingLayout': 'coverFirst',
          'nowPlayingTitleAlign': 'start',
          'nowPlayingFullCover': true,
          'nowPlayingCardEffect': 'glow',
          'nowPlayingPushStatusBar': true,
          'lyricsModeStyle': 'immersive',
          'waveformStyle': 'smooth',
          // Legacy 1.5.2 dev keys are ignored (G4).
          'customizeQueueAndMenus': true,
          'queueBackground': 'plain',
          'menuBackground': 'artwork',
        });
        expect(before.toJson(), hasLength(37));
        expect(before.toJson(), isNot(contains('queueBackground')));
        await database.appSettingsDao.applyAppearanceSnapshot(before);
        String? previousLookId;
        if (matchedLook) {
          previousLookId = (await controller.saveAsNew('Previous')).value!.id;
        }
        await database.appSettingsDao.applyAppearanceSnapshot(target.snapshot);
        await database.appSettingsDao.applyAppearanceSnapshot(
          const AppearanceSnapshot(colorSchemeSeed: 1, albumGridDensity: 6),
        );
        await controller.update(target.id);
        final updatedTarget = AppearanceSnapshot.capture(
          await repository.getSettings(),
        );
        await database.appSettingsDao.applyAppearanceSnapshot(before);
        final previous = await controller.apply(target.id);
        expect(previous, before);
        expect(
          AppearanceSnapshot.capture(await repository.getSettings()),
          updatedTarget,
        );
        expect(await controller.restore(previous!), isNull);
        final restored = await repository.getSettings();
        expect(AppearanceSnapshot.capture(restored).toJson(), before.toJson());
        expect(restored.themeMode, 'system');
        expect(restored.colorSchemeSeed, isNull);
        expect(restored.albumGridDensity, isNull);
        expect(
          restored.colorTuning,
          const ColorTuning(
            vividness: 4,
            lightDepth: -2,
            darkDepth: 3,
            lightTint: 5,
            darkTint: 3,
            controls: NavisControlColor.white,
          ),
        );
        final state = container.read(appearanceLooksControllerProvider);
        expect(state.selectedLookId, previousLookId);
        // Back on a Custom appearance, Undo keeps the Look it was edited from.
        expect(state.originLookId, previousLookId ?? target.id);
        expect(restored.selectedAppearanceLookId, previousLookId ?? target.id);
      },
      skip: !sqliteAvailable,
    );
  }

  test(
    'failure after snapshot write rolls back the appearance transaction',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final repository = SettingsRepository(database.appSettingsDao);
      final seed = ProviderContainer(overrides: withTestDatabase(database));
      addTearDown(seed.dispose);
      final look =
          (await seed
                  .read(appearanceLooksControllerProvider.notifier)
                  .saveAsNew('Original'))
              .value!;
      await database.appSettingsDao.updateThemeMode('light');
      final before = AppearanceSnapshot.capture(await repository.getSettings());
      final mock = _MockSettingsRepository();
      when(mock.watchSettings).thenAnswer((_) => repository.watchSettings());
      var reads = 0;
      when(mock.getSettings).thenAnswer((_) async {
        if (++reads == 3) {
          throw StateError('Post-write read failure');
        }
        return await repository.getSettings();
      });
      final container = ProviderContainer(
        overrides: withTestDatabase(
          database,
          overrides: [settingsRepositoryProvider.overrideWithValue(mock)],
        ),
      );
      addTearDown(container.dispose);
      final controller = container.read(
        appearanceLooksControllerProvider.notifier,
      );
      expect(await controller.apply(look.id), isNull);
      expect(
        AppearanceSnapshot.capture(await repository.getSettings()),
        before,
      );
      // Restore enters the transaction without the initial Look lookup.
      reads = 1;
      expect(
        await controller.restore(look.snapshot),
        PresetFailure.persistence,
      );
      expect(
        AppearanceSnapshot.capture(await repository.getSettings()),
        before,
      );
    },
    skip: !sqliteAvailable,
  );

  test(
    'failed apply and restore report failure without changing appearance',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final repository = SettingsRepository(database.appSettingsDao);
      final mock = _MockSettingsRepository();
      when(mock.watchSettings).thenAnswer((_) => repository.watchSettings());
      when(mock.getSettings).thenThrow(StateError('Unavailable settings'));
      final container = ProviderContainer(
        overrides: withTestDatabase(
          database,
          overrides: [settingsRepositoryProvider.overrideWithValue(mock)],
        ),
      );
      addTearDown(container.dispose);
      final controller = container.read(
        appearanceLooksControllerProvider.notifier,
      );
      expect(await controller.apply('missing'), isNull);
      expect(
        await controller.restore(const AppearanceSnapshot(themeMode: 'light')),
        PresetFailure.persistence,
      );
      expect((await repository.getSettings()).themeMode, 'dark');
    },
    skip: !sqliteAvailable,
  );
  group('Starter Looks', () {
    Future<
      ({
        ProviderContainer container,
        AppearanceLooksController controller,
        SettingsRepository repository,
        dynamic database,
      })
    >
    open() async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final container = ProviderContainer(
        overrides: withTestDatabase(database),
      );
      addTearDown(container.dispose);
      container.listen(appearanceLooksControllerProvider, (_, _) {});
      return (
        container: container,
        controller: container.read(appearanceLooksControllerProvider.notifier),
        repository: container.read(settingsRepositoryProvider),
        database: database,
      );
    }

    for (final starter in starterAppearanceLooks) {
      test('${starter.id} applies exactly its fields, Undo restores', () async {
        final t = await open();
        // Unlisted settings, set to non-default values.
        await t.database.appSettingsDao.applyAppearanceSnapshot(
          const AppearanceSnapshot(
            themeMode: 'system',
            dynamicAlbumColorEnabled: true,
            nightScheduleEnabled: true,
            nightScheduleStartMinutes: 100,
            nightScheduleEndMinutes: 200,
            colorVividness: 3,
            surfaceDepthLight: -2,
            surfaceTintDark: 4,
            miniPlayerStyle: 'compact',
            miniPlayerProgress: 'fill',
            coverArtShape: 'circle',
            gridArtworkSize: 'large',
            artistViewMode: 'list',
            albumGridDensity: 7,
            nowPlayingLayout: 'upNext',
            nowPlayingTitleAlign: 'start',
            lyricsModeStyle: 'immersive',
          ),
        );
        final mine = (await t.controller.saveAsNew('Mine')).value!;
        await t.database.appSettingsDao.applyAppearanceSnapshot(
          const AppearanceSnapshot(themeMode: 'light', cornerStyle: 'square'),
        );
        final before = await t.repository.getSettings();
        final beforeSnapshot = AppearanceSnapshot.capture(before);
        expect(before.selectedAppearanceLookId, mine.id);

        final previous = await t.controller.apply(starter.id);
        expect(previous, beforeSnapshot);
        final after = await t.repository.getSettings();
        final afterJson = AppearanceSnapshot.capture(after).toJson();
        // Every listed field is written; every other field is unchanged.
        final expected = {
          ...beforeSnapshot.toJson(),
          ...starter.snapshot.toJson(),
        };
        expect(afterJson, expected);
        for (final unchanged in [
          after.dynamicAlbumColorEnabled == before.dynamicAlbumColorEnabled,
          after.nightScheduleEnabled == before.nightScheduleEnabled,
          after.nightScheduleStartMinutes == before.nightScheduleStartMinutes,
          after.nightScheduleEndMinutes == before.nightScheduleEndMinutes,
          after.colorVividness == before.colorVividness,
          after.surfaceDepthLight == before.surfaceDepthLight,
          after.surfaceTintDark == before.surfaceTintDark,
          after.miniPlayerStyle == before.miniPlayerStyle,
          after.miniPlayerProgress == before.miniPlayerProgress,
          after.nowPlayingLayout == before.nowPlayingLayout,
          after.nowPlayingTitleAlign == before.nowPlayingTitleAlign,
          after.lyricsModeStyle == before.lyricsModeStyle,
          after.coverArtShape == before.coverArtShape,
          after.gridArtworkSize == before.gridArtworkSize,
          after.artistViewMode == before.artistViewMode,
          after.albumGridDensity == before.albumGridDensity,
          after.appearanceLooks.length == 1,
        ]) {
          expect(unchanged, isTrue);
        }
        final state = t.container.read(appearanceLooksControllerProvider);
        expect(state.selectedLookId, starter.id);
        expect(after.selectedAppearanceLookId, starter.id);
        expect(state.starters, starterAppearanceLooks);
        expect(state.looks.map((l) => l.id), [mine.id]);

        expect(await t.controller.restore(previous!), isNull);
        final restored = await t.repository.getSettings();
        expect(AppearanceSnapshot.capture(restored), beforeSnapshot);
        expect(restored.selectedAppearanceLookId, mine.id);
        // Back on a Custom appearance, the prior selection is its origin.
        final back = t.container.read(appearanceLooksControllerProvider);
        expect(back.selectedLookId, isNull);
        expect(back.originLookId, mine.id);
      }, skip: !sqliteAvailable);
    }

    test('Undo from a starter back to a starter selection', () async {
      final t = await open();
      expect(await t.controller.apply('starter.paper'), isNotNull);
      final previous = await t.controller.apply('starter.cinema');
      expect(
        (await t.repository.getSettings()).selectedAppearanceLookId,
        'starter.cinema',
      );
      expect(await t.controller.restore(previous!), isNull);
      final restored = await t.repository.getSettings();
      expect(restored.selectedAppearanceLookId, 'starter.paper');
      expect(restored.colorStyle, 'pastel');
    }, skip: !sqliteAvailable);

    test(
      'update, rename and delete refuse starters and write nothing',
      () async {
        final t = await open();
        await t.controller.saveAsNew('Mine');
        expect(await t.controller.apply('starter.evening'), isNotNull);
        final before = await t.repository.getSettings();
        final beforeLooks = jsonEncode(
          before.appearanceLooks.map((l) => l.toJson()).toList(),
        );
        expect(
          await t.controller.update('starter.evening'),
          PresetFailure.notFound,
        );
        expect(
          await t.controller.rename('starter.evening', 'Dusk'),
          PresetFailure.notFound,
        );
        expect(
          await t.controller.delete('starter.evening'),
          PresetFailure.notFound,
        );
        final after = await t.repository.getSettings();
        expect(
          jsonEncode(after.appearanceLooks.map((l) => l.toJson()).toList()),
          beforeLooks,
        );
        expect(after.selectedAppearanceLookId, 'starter.evening');
        expect(
          AppearanceSnapshot.capture(after),
          AppearanceSnapshot.capture(before),
        );
      },
      skip: !sqliteAvailable,
    );

    test(
      'starter names are reserved on save and rename, case-insensitively',
      () async {
        final t = await open();
        for (final name in ['paper', ' NAVIS ', 'Cinema', 'evening']) {
          expect(
            (await t.controller.saveAsNew(name)).failure,
            PresetFailure.reservedName,
          );
        }
        final mine = (await t.controller.saveAsNew('Mine')).value!;
        expect(
          await t.controller.rename(mine.id, 'PAPER'),
          PresetFailure.reservedName,
        );
        expect(await t.controller.rename(mine.id, 'Other'), isNull);
        expect(
          (await t.repository.getSettings()).appearanceLooks.single.name,
          'Other',
        );
      },
      skip: !sqliteAvailable,
    );

    test(
      'a legacy user Look named Paper still loads, applies and updates',
      () async {
        final t = await open();
        await t.database.appSettingsDao.updateAppearanceLooks(
          selectedLookId: null,
          looksJson: jsonEncode([
            {
              'id': 'legacy',
              'name': 'Paper',
              'version': 1,
              'snapshot': {'themeMode': 'light', 'colorStyle': 'pastel'},
            },
          ]),
        );
        await t.container.read(appSettingsProvider.future);
        expect(await t.controller.apply('legacy'), isNotNull);
        expect(
          t.container.read(appearanceLooksControllerProvider).selectedLookId,
          'legacy',
        );
        expect(await t.controller.update('legacy'), isNull);
        expect(
          (await t.repository.getSettings()).appearanceLooks.single.name,
          'Paper',
        );
      },
      skip: !sqliteAvailable,
    );

    test(
      'the applied Look is the baseline: edits outside its keys are modified, '
      'stored in the Looks column, and edit-back clears them',
      () async {
        final t = await open();
        await t.container.read(appSettingsProvider.future);
        expect(await t.controller.apply('starter.paper'), isNotNull);
        var state = t.container.read(appearanceLooksControllerProvider);
        expect(state.selectedLookId, 'starter.paper');
        final applied = await t.repository.getSettings();
        expect(applied.appearanceLookBaseline?.lookId, 'starter.paper');
        expect(
          applied.appearanceLookBaseline?.snapshot,
          AppearanceSnapshot.capture(applied),
        );

        // coverArtShape is not one of the keys Paper carries.
        await t.database.appSettingsDao.updateCoverArtShape('circle');
        await t.container.read(appSettingsProvider.future);
        await Future<void>.delayed(Duration.zero);
        state = t.container.read(appearanceLooksControllerProvider);
        expect(state.selectedLookId, isNull);
        expect(state.originLookId, 'starter.paper');

        // A fresh container over the same database keeps the baseline.
        final again = ProviderContainer(
          overrides: withTestDatabase(t.database as NavisDatabase),
        );
        addTearDown(again.dispose);
        again.listen(appearanceLooksControllerProvider, (_, _) {});
        await again.read(appSettingsProvider.future);
        expect(
          again.read(appearanceLooksControllerProvider).originLookId,
          'starter.paper',
        );
        expect(
          again.read(appearanceLooksControllerProvider).selectedLookId,
          isNull,
        );

        await t.database.appSettingsDao.updateCoverArtShape(
          applied.coverArtShape,
        );
        await t.container.read(appSettingsProvider.future);
        await Future<void>.delayed(Duration.zero);
        expect(
          t.container.read(appearanceLooksControllerProvider).selectedLookId,
          'starter.paper',
        );
      },
      skip: !sqliteAvailable,
    );

    test(
      'revert restores the baseline, including keys the Look does not carry',
      () async {
        final t = await open();
        await t.container.read(appSettingsProvider.future);
        expect(await t.controller.apply('starter.paper'), isNotNull);
        final applied = await t.repository.getSettings();
        final baseline = applied.appearanceLookBaseline!;
        await t.database.appSettingsDao.updateCoverArtShape(
          applied.coverArtShape == 'circle' ? 'square' : 'circle',
        );
        await t.container.read(appSettingsProvider.future);
        await Future<void>.delayed(Duration.zero);
        expect(
          t.container.read(appearanceLooksControllerProvider).selectedLookId,
          isNull,
        );

        expect(await t.controller.revert('starter.paper'), isNotNull);
        final reverted = await t.repository.getSettings();
        expect(reverted.coverArtShape, applied.coverArtShape);
        expect(reverted.appearanceLookBaseline?.snapshot, baseline.snapshot);
        expect(
          t.container.read(appearanceLooksControllerProvider).selectedLookId,
          'starter.paper',
        );
      },
      skip: !sqliteAvailable,
    );

    test('a Look holding Docked stays on under the Floating nav bar', () async {
      final t = await open();
      await t.database.appSettingsDao.updateNavBarStyle('docked');
      await t.database.appSettingsDao.updateMiniPlayerStyle('docked');
      final mine = (await t.controller.saveAsNew('Mine')).value!;

      Future<void> expectOnMine() async {
        final settings = await t.repository.getSettings();
        expect(settings.miniPlayerStyle, 'floating');
        expect(matchingAppearanceLookId(settings, prefer: mine.id), mine.id);
        expect(isAppearanceLookModified(settings), isFalse);
      }

      // The bar change alone, then applying the Look again.
      await t.database.appSettingsDao.updateNavBarStyle('floating');
      await expectOnMine();
      await t.controller.apply(mine.id);
      await expectOnMine();
      // The saved Look keeps Docked for the Docked bar.
      await t.database.appSettingsDao.updateNavBarStyle('docked');
      await t.controller.apply(mine.id);
      expect((await t.repository.getSettings()).miniPlayerStyle, 'docked');
    });

    test('revert without a baseline applies the Look', () async {
      final t = await open();
      await t.container.read(appSettingsProvider.future);
      expect(await t.controller.revert('starter.paper'), isNotNull);
      final settings = await t.repository.getSettings();
      expect(settings.selectedAppearanceLookId, 'starter.paper');
      expect(settings.appearanceLookBaseline?.lookId, 'starter.paper');
    }, skip: !sqliteAvailable);

    test('a Look applied before baselines existed gets one, once, so edits to '
        'keys it does not carry read as modified', () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final paper = starterAppearanceLooks.firstWhere(
        (l) => l.id == 'starter.paper',
      );
      await database.appSettingsDao.applyAppearanceSnapshot(paper.snapshot);
      await database.appSettingsDao.updateAppearanceLooks(
        selectedLookId: 'starter.paper',
        looksJson: '[]',
      );
      final container = ProviderContainer(
        overrides: withTestDatabase(database),
      );
      addTearDown(container.dispose);
      container.listen(appearanceLooksControllerProvider, (_, _) {});
      final repository = container.read(settingsRepositoryProvider);
      expect((await repository.getSettings()).appearanceLookBaseline, isNull);

      await container.read(appSettingsProvider.future);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final settings = await repository.getSettings();
      expect(settings.appearanceLookBaseline?.lookId, 'starter.paper');
      expect(
        settings.appearanceLookBaseline?.snapshot,
        AppearanceSnapshot.capture(settings),
      );

      await database.appSettingsDao.updateCoverArtShape(
        settings.coverArtShape == 'circle' ? 'square' : 'circle',
      );
      await container.read(appSettingsProvider.future);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final state = container.read(appearanceLooksControllerProvider);
      expect(state.selectedLookId, isNull);
      expect(state.originLookId, 'starter.paper');
    }, skip: !sqliteAvailable);

    test('a baseline stored before the Now Playing keys is completed once, so '
        'their edits read as modified and Revert restores them', () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final paper = starterAppearanceLooks.firstWhere(
        (l) => l.id == 'starter.paper',
      );
      await database.appSettingsDao.applyAppearanceSnapshot(paper.snapshot);
      // Not the 1.6 default (Cover First), so Revert has to restore a value
      // the completion really read, not just the column default.
      await database.appSettingsDao.updateNowPlayingLayout('classic');
      final stored =
          AppearanceSnapshot.capture(
              await SettingsRepository(database.appSettingsDao).getSettings(),
            ).toJson()
            ..remove('nowPlayingLayout')
            ..remove('nowPlayingTitleAlign')
            ..remove('lyricsModeStyle');
      await database.appSettingsDao.updateAppearanceLooks(
        selectedLookId: 'starter.paper',
        looksJson: encodeAppearanceLooks(
          const [],
          AppearanceLookBaseline(
            lookId: 'starter.paper',
            snapshot: AppearanceSnapshot.fromJson(stored),
          ),
        ),
      );
      final container = ProviderContainer(
        overrides: withTestDatabase(database),
      );
      addTearDown(container.dispose);
      container.listen(appearanceLooksControllerProvider, (_, _) {});
      final repository = container.read(settingsRepositoryProvider);
      await container.read(appSettingsProvider.future);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final settings = await repository.getSettings();
      expect(settings.appearanceLookBaseline?.lookId, 'starter.paper');
      expect(
        settings.appearanceLookBaseline?.snapshot,
        AppearanceSnapshot.capture(settings),
      );

      await database.appSettingsDao.updateNowPlayingLayout('upNext');
      await container.read(appSettingsProvider.future);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final state = container.read(appearanceLooksControllerProvider);
      expect(state.selectedLookId, isNull);
      expect(state.originLookId, 'starter.paper');
      expect(appearanceLookBarShown(state), isTrue);

      final controller = container.read(
        appearanceLooksControllerProvider.notifier,
      );
      expect(await controller.revert('starter.paper'), isNotNull);
      expect((await repository.getSettings()).nowPlayingLayout, 'classic');
    }, skip: !sqliteAvailable);

    test('a baseline from before Full Cover is completed, so turning it on '
        'reads as modified and Revert turns it off', () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final paper = starterAppearanceLooks.firstWhere(
        (l) => l.id == 'starter.paper',
      );
      await database.appSettingsDao.applyAppearanceSnapshot(paper.snapshot);
      final stored =
          AppearanceSnapshot.capture(
              await SettingsRepository(database.appSettingsDao).getSettings(),
            ).toJson()
            ..remove('nowPlayingFullCover')
            ..remove('nowPlayingCardEffect')
            ..remove('nowPlayingPushStatusBar');
      await database.appSettingsDao.updateAppearanceLooks(
        selectedLookId: 'starter.paper',
        looksJson: encodeAppearanceLooks(
          const [],
          AppearanceLookBaseline(
            lookId: 'starter.paper',
            snapshot: AppearanceSnapshot.fromJson(stored),
          ),
        ),
      );
      final container = ProviderContainer(
        overrides: withTestDatabase(database),
      );
      addTearDown(container.dispose);
      container.listen(appearanceLooksControllerProvider, (_, _) {});
      final repository = container.read(settingsRepositoryProvider);
      await container.read(appSettingsProvider.future);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      await database.appSettingsDao.updateNowPlayingFullCover(enabled: true);
      await container.read(appSettingsProvider.future);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final state = container.read(appearanceLooksControllerProvider);
      expect(state.selectedLookId, isNull);
      expect(state.originLookId, 'starter.paper');
      expect(appearanceLookBarShown(state), isTrue);

      final controller = container.read(
        appearanceLooksControllerProvider.notifier,
      );
      expect(await controller.revert('starter.paper'), isNotNull);
      expect((await repository.getSettings()).nowPlayingFullCover, isFalse);
    }, skip: !sqliteAvailable);

    test('the Look bar waits for a change from the install defaults', () {
      const defaults = AppSettingsModel.defaults();
      bool shown(AppSettingsModel s) =>
          appearanceLookBarShown(AppearanceLooksState(s));
      expect(shown(defaults), isFalse);
      // A deleted origin Look at the defaults is still nothing to save.
      expect(shown(defaults.copyWith(selectedAppearanceLookId: 'gone')), false);
      expect(shown(defaults.copyWith(nowPlayingTitleAlign: 'start')), isTrue);
      expect(shown(defaults.copyWith(density: NavisDensity.compact)), isTrue);
      // Back at the defaults after leaving a Look: Modified, not nothing.
      final paper = starterAppearanceLooks.first;
      expect(
        shown(
          defaults.copyWith(
            selectedAppearanceLookId: paper.id,
            appearanceLookBaseline: AppearanceLookBaseline(
              lookId: paper.id,
              snapshot: paper.snapshot,
            ),
          ),
        ),
        isTrue,
      );
    });

    test('the baseline stays out of the Look list and follows save, update and '
        'delete', () async {
      final t = await open();
      await t.container.read(appSettingsProvider.future);
      final saved = (await t.controller.saveAsNew('Mine')).value!;
      var settings = await t.repository.getSettings();
      expect(settings.appearanceLooks.map((l) => l.id), [saved.id]);
      expect(settings.appearanceLookBaseline?.lookId, saved.id);

      await t.database.appSettingsDao.updateDensity(NavisDensity.compact);
      await t.container.read(appSettingsProvider.future);
      expect(await t.controller.update(saved.id), isNull);
      settings = await t.repository.getSettings();
      expect(
        settings.appearanceLookBaseline?.snapshot,
        AppearanceSnapshot.capture(settings),
      );

      expect(await t.controller.delete(saved.id), isNull);
      settings = await t.repository.getSettings();
      expect(settings.appearanceLookBaseline, isNull);
      expect(settings.appearanceLooks, isEmpty);
    }, skip: !sqliteAvailable);
  });
}
