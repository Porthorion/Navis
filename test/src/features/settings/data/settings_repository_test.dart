import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/player/domain/playback_adjustments.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/features/settings/domain/appearance_presets.dart';
import 'package:navis/src/features/home/domain/home_section_ids.dart';
import 'package:navis/src/features/settings/domain/flat_areas.dart';
import 'package:navis/src/features/settings/domain/navis_density.dart';
import 'package:navis/src/features/settings/domain/now_playing_background.dart';
import 'package:navis/src/features/settings/domain/now_playing_card_effect.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/integrations/domain/update_source.dart';
import 'package:navis/src/features/settings/data/settings_repository.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/theme/color_adjustment.dart';
import 'package:navis/src/theme/navis_corner_style.dart';

import '../../../../helpers/test_database.dart';

void main() {
  group('SettingsRepository', () {
    late NavisDatabase database;
    late SettingsRepository repository;

    setUp(() {
      database = createTestDatabase();
      repository = SettingsRepository(database.appSettingsDao);
    });

    tearDown(() async {
      await database.close();
    });

    test('muted notices default to Download Complete and round-trip', () async {
      final initial = await repository.getSettings();
      expect(initial.mutedNotices, {AppNoticeCategory.downloadComplete});
      await repository.setNoticeMuted(
        AppNoticeCategory.backOnline,
        muted: true,
      );
      await repository.setNoticeMuted(
        AppNoticeCategory.lookApplied,
        muted: true,
      );
      await repository.setNoticeMuted(
        AppNoticeCategory.downloadComplete,
        muted: false,
      );
      expect((await repository.getSettings()).mutedNotices, {
        AppNoticeCategory.backOnline,
        AppNoticeCategory.lookApplied,
      });
      await Future.wait([
        repository.setNoticeMuted(AppNoticeCategory.backOnline, muted: false),
        repository.setNoticeMuted(AppNoticeCategory.lookApplied, muted: false),
      ]);
      expect((await repository.getSettings()).mutedNotices, isEmpty);
      // Concurrent switches from the same starting state both survive.
      await Future.wait([
        repository.setNoticeMuted(AppNoticeCategory.backOnline, muted: true),
        repository.setNoticeMuted(AppNoticeCategory.castingTips, muted: true),
      ]);
      expect((await repository.getSettings()).mutedNotices, {
        AppNoticeCategory.backOnline,
        AppNoticeCategory.castingTips,
      });
      // Names only a newer or older build knows are ignored.
      await database.appSettingsDao.updateMutedNotices(
        'backOnline,fromTheFuture,,castingTips',
      );
      expect((await repository.getSettings()).mutedNotices, {
        AppNoticeCategory.backOnline,
        AppNoticeCategory.castingTips,
      });
    });

    test(
      'fast seeking defaults on and roundtrips through repository and DAO',
      () async {
        final initial = await repository.getSettings();
        expect(initial.fastSeekingEnabled, isTrue);
        await repository.saveSettings(
          initial.copyWith(fastSeekingEnabled: false),
        );
        expect(
          (await database.appSettingsDao.getSettings())!.fastSeekingEnabled,
          isFalse,
        );
        expect(
          (await repository.watchSettings().first).fastSeekingEnabled,
          isFalse,
        );
        await repository.saveSettings(initial);
        expect((await repository.getSettings()).fastSeekingEnabled, isTrue);
      },
      skip: !sqliteAvailable,
    );

    test(
      'redesign layout settings default, round-trip and normalise',
      () async {
        final initial = await repository.getSettings();
        expect(initial.nowPlayingLayout, 'coverFirst');
        expect(initial.miniPlayerStyle, 'floating');
        expect(initial.miniPlayerProgress, 'ring');
        expect(initial.desktopSidePanelOpen, isFalse);
        expect(initial.desktopSidePanelTab, 'queue');
        expect(initial.miniPlayerArtShape, 'rounded');
        // The first declared choice is the default.
        expect(AppSettingsModel.nowPlayingLayouts.first, 'coverFirst');
        expect(AppSettingsModel.miniPlayerStyles.first, 'floating');
        expect(AppSettingsModel.miniPlayerProgressStyles.first, 'ring');
        expect(AppSettingsModel.desktopSidePanelTabs.first, 'queue');
        final dao = database.appSettingsDao;
        await dao.updateNowPlayingLayout('classic');
        await dao.updateMiniPlayerStyle('compact');
        await dao.updateMiniPlayerProgress('coverRing');
        await dao.updateMiniPlayerArtShape('circle');
        await dao.updateDesktopSidePanel(open: true, tab: 'info');
        final stored = await repository.getSettings();
        expect(stored.nowPlayingLayout, 'classic');
        expect(stored.miniPlayerStyle, 'compact');
        expect(stored.miniPlayerProgress, 'coverRing');
        expect(stored.miniPlayerArtShape, 'circle');
        expect(stored.desktopSidePanelOpen, isTrue);
        expect(stored.desktopSidePanelTab, 'info');
        // Docked is a choice again; the retired Docked Compact reads as
        // Compact; unknown keys as the default.
        for (final (key, read) in [
          ('docked', 'docked'),
          ('dockedCompact', 'compact'),
          ('compact', 'compact'),
          ('floating', 'floating'),
          ('somethingNew', 'floating'),
        ]) {
          expect(AppSettingsModel.miniPlayerStyleFromStored(key), read);
          await dao.updateMiniPlayerStyle(key);
          expect((await repository.getSettings()).miniPlayerStyle, read);
        }
        // Nav bar style: stored, read back, unknown reads as Floating.
        expect(initial.navBarStyle, 'floating');
        expect(initial.navHideOnScroll, isFalse);
        expect(AppSettingsModel.navBarStyles.first, 'floating');
        await dao.updateNavBarStyle('docked');
        await dao.updateNavHideOnScroll(true);
        final nav = await repository.getSettings();
        expect(nav.navBarStyle, 'docked');
        expect(nav.navHideOnScroll, isTrue);
        await dao.updateNavBarStyle('hexagon');
        expect((await repository.getSettings()).navBarStyle, 'floating');
        // Player separation: stored, read back, unknown reads as None.
        expect(initial.playerSeparation, 'none');
        expect(AppSettingsModel.playerSeparations, [
          'none',
          'divider',
          'plate',
        ]);
        await dao.updatePlayerSeparation('plate');
        expect((await repository.getSettings()).playerSeparation, 'plate');
        await dao.updatePlayerSeparation('glow');
        expect((await repository.getSettings()).playerSeparation, 'none');
        // Nav bar labels: stored, read back, unknown reads as labels.
        expect(initial.floatingNavLabels, 'labels');
        expect(AppSettingsModel.floatingNavLabelModes, [
          'labels',
          'icons',
          'classic',
        ]);
        await dao.updateFloatingNavLabels('classic');
        expect((await repository.getSettings()).floatingNavLabels, 'classic');
        await dao.updateFloatingNavLabels('icons');
        expect((await repository.getSettings()).floatingNavLabels, 'icons');
        await dao.updateFloatingNavLabels('words');
        expect((await repository.getSettings()).floatingNavLabels, 'labels');
        // Lyric line while seeking (#1422): on by default, saved with the row.
        expect(nav.lyricWhileSeeking, isTrue);
        await repository.saveSettings(nav.copyWith(lyricWhileSeeking: false));
        expect((await repository.getSettings()).lyricWhileSeeking, isFalse);
        await repository.saveSettings(nav.copyWith(lyricWhileSeeking: true));
        expect((await repository.getSettings()).lyricWhileSeeking, isTrue);
        expect(nav.lyricFollowSeeking, isTrue);
        await repository.saveSettings(nav.copyWith(lyricFollowSeeking: false));
        expect((await repository.getSettings()).lyricFollowSeeking, isFalse);
        await repository.saveSettings(nav.copyWith(lyricFollowSeeking: true));
        expect((await repository.getSettings()).lyricFollowSeeking, isTrue);
        expect(nav.largeSeekTime, isTrue);
        await repository.saveSettings(nav.copyWith(largeSeekTime: false));
        expect((await repository.getSettings()).largeSeekTime, isFalse);
        expect(nav.androidAutoLayout, isNull);
        // Waveform seek bar: defaults, stored, unknown keys read as defaults.
        expect(nav.waveformSeekBar, 'always');
        expect(nav.waveformStyle, 'bars');
        expect(nav.waveformShowHandle, isFalse);
        expect(nav.waveformDesktopBar, isFalse);
        expect(AppSettingsModel.waveformSeekBarModes, ['always', 'off']);
        expect(AppSettingsModel.waveformStyles, ['bars', 'mirrored', 'smooth']);
        await dao.updateWaveformSeekBar('off');
        await dao.updateWaveformStyle('smooth');
        await dao.updateWaveformShowHandle(enabled: true);
        await dao.updateWaveformDesktopBar(enabled: true);
        final waveform = await repository.getSettings();
        expect(waveform.waveformSeekBar, 'off');
        expect(waveform.waveformStyle, 'smooth');
        expect(waveform.waveformShowHandle, isTrue);
        expect(waveform.waveformDesktopBar, isTrue);
        await database.customStatement(
          "UPDATE app_settings SET waveform_seek_bar = 'sometimes', "
          "waveform_style = 'zigzag'",
        );
        final waveformUnknown = await repository.getSettings();
        expect(waveformUnknown.waveformSeekBar, 'always');
        // The retired Wi-Fi-only mode reads as on.
        await database.customStatement(
          "UPDATE app_settings SET waveform_seek_bar = 'wifi'",
        );
        expect((await repository.getSettings()).waveformSeekBar, 'always');
        expect(waveformUnknown.waveformStyle, 'bars');
        // Values only a newer build writes read as the defaults.
        await database.customStatement(
          "UPDATE app_settings SET now_playing_layout = 'sideways', "
          "mini_player_style = '', mini_player_progress = 'Ring', "
          "desktop_side_panel_tab = 'lyrics', "
          "desktop_side_panel_style = 'sideways', "
          "lyrics_mode_style = 'sideways', "
          "now_playing_title_align = 'left', "
          "now_playing_card_effect = 'neon'",
        );
        final unknown = await repository.getSettings();
        expect(unknown.nowPlayingLayout, 'coverFirst');
        expect(unknown.miniPlayerStyle, 'floating');
        expect(unknown.miniPlayerProgress, 'ring');
        expect(unknown.desktopSidePanelTab, 'queue');
        expect(unknown.desktopSidePanelOpen, isTrue);
        expect(unknown.desktopSidePanelStyle, 'docked');
        expect(unknown.lyricsModeStyle, 'coverStays');
        expect(unknown.nowPlayingTitleAlign, 'center');
        expect(unknown.nowPlayingCardEffect, NowPlayingCardEffect.shadow);
        expect(unknown.nowPlayingFullCover, isFalse);
        expect(unknown.nowPlayingPushStatusBar, isFalse);
        await database.customStatement(
          "UPDATE app_settings SET now_playing_card_effect = 'glow', "
          'now_playing_full_cover = 1, now_playing_push_status_bar = 1',
        );
        final cover = await repository.getSettings();
        expect(cover.nowPlayingCardEffect, NowPlayingCardEffect.glow);
        expect(cover.nowPlayingFullCover, isTrue);
        expect(cover.nowPlayingPushStatusBar, isTrue);
        await database.customStatement(
          "UPDATE app_settings SET now_playing_title_align = 'start'",
        );
        expect((await repository.getSettings()).nowPlayingTitleAlign, 'start');
        await database.customStatement(
          "UPDATE app_settings SET lyrics_mode_style = 'immersive'",
        );
        expect((await repository.getSettings()).lyricsModeStyle, 'immersive');
        await database.customStatement(
          "UPDATE app_settings SET desktop_side_panel_style = 'floating'",
        );
        expect(
          (await repository.getSettings()).desktopSidePanelStyle,
          'floating',
        );
      },
      skip: !sqliteAvailable,
    );

    test(
      'the retired Just the Music layout reads as Modern, saving other '
      'settings leaves the stored row alone, and Modern keeps its stored id',
      () async {
        expect(
          AppSettingsModel.nowPlayingLayouts,
          isNot(contains('justTheMusic')),
        );
        final dao = database.appSettingsDao;
        await dao.updateNowPlayingLayout('justTheMusic');
        final read = await repository.getSettings();
        expect(read.nowPlayingLayout, 'coverFirst');
        await repository.saveSettings(read.copyWith(fastSeekingEnabled: false));
        expect((await repository.getSettings()).nowPlayingLayout, 'coverFirst');
        // Only a deliberate layout pick rewrites the raw row.
        expect(
          (await database.appSettingsDao.getSettings())?.nowPlayingLayout,
          'justTheMusic',
        );
        // Modern is the renamed Cover First: its stored id is unchanged.
        await dao.updateNowPlayingLayout('coverFirst');
        expect((await repository.getSettings()).nowPlayingLayout, 'coverFirst');
      },
      skip: !sqliteAvailable,
    );

    test('saveSettings leaves the redesign layout columns untouched', () async {
      final dao = database.appSettingsDao;
      final initial = await repository.getSettings();
      await dao.updateNowPlayingLayout('classic');
      await dao.updateMiniPlayerStyle('compact');
      await dao.updateNavBarStyle('docked');
      await dao.updateMiniPlayerProgress('coverRing');
      await dao.updateDesktopSidePanel(open: true, tab: 'info');
      await dao.updateDesktopSidePanelStyle('floating');
      await dao.updateLyricsModeStyle('immersive');
      await dao.updateNowPlayingTitleAlign('start');
      await dao.updateAndroidAutoLayout((_) => '{}');
      await repository.saveSettings(
        initial.copyWith(fastSeekingEnabled: false),
      );
      final stored = await repository.getSettings();
      expect(stored.fastSeekingEnabled, isFalse);
      expect(stored.nowPlayingLayout, 'classic');
      expect(stored.miniPlayerStyle, 'compact');
      expect(stored.navBarStyle, 'docked');
      expect(stored.miniPlayerProgress, 'coverRing');
      expect(stored.desktopSidePanelOpen, isTrue);
      expect(stored.desktopSidePanelTab, 'info');
      expect(stored.desktopSidePanelStyle, 'floating');
      expect(stored.lyricsModeStyle, 'immersive');
      expect(stored.nowPlayingTitleAlign, 'start');
      expect(stored.androidAutoLayout, '{}');
      await repository.resetPlaybackDefaults();
      expect((await repository.getSettings()).androidAutoLayout, '{}');
    }, skip: !sqliteAvailable);

    test(
      'loudness preset roundtrips and an unknown value reads as Normal',
      () async {
        final initial = await repository.getSettings();
        expect(initial.replayGainLoudness, ReplayGainLoudness.normal);
        await repository.saveSettings(
          initial.copyWith(
            replayGainLoudness: ReplayGainLoudness.custom,
            replayGainPreamp: 3.5,
          ),
        );
        final saved = await repository.getSettings();
        expect(saved.replayGainLoudness, ReplayGainLoudness.custom);
        expect(saved.replayGainPreamp, 3.5);
        await database.customStatement(
          "UPDATE app_settings SET replay_gain_loudness = 'louder'",
        );
        expect(
          (await repository.getSettings()).replayGainLoudness,
          ReplayGainLoudness.normal,
        );
      },
      skip: !sqliteAvailable,
    );

    group('setPreferredMixMode', () {
      Future<({bool serverMix, bool lastFm})> mode() async {
        final row = await repository.getSettings();
        return (
          serverMix: row.legacyInstantMixEnabled,
          lastFm: sameVibesLastFmChosen(row.disabledIntegrations),
        );
      }

      test('writes the column and the source entry together', () async {
        await repository.setPreferredMixMode(PreferredMixMode.sameVibesLastFm);
        expect(await mode(), (serverMix: false, lastFm: true));
        await repository.setPreferredMixMode(PreferredMixMode.sameVibesDeezer);
        expect(await mode(), (serverMix: false, lastFm: false));
      }, skip: !sqliteAvailable);

      test('Server Mix keeps the remembered source', () async {
        await repository.setPreferredMixMode(PreferredMixMode.sameVibesLastFm);
        await repository.setPreferredMixMode(PreferredMixMode.legacyInstantMix);
        expect(await mode(), (serverMix: true, lastFm: true));
        await repository.setPreferredMixMode(PreferredMixMode.sameVibesDeezer);
        expect(await mode(), (serverMix: false, lastFm: false));
      }, skip: !sqliteAvailable);

      test('observers never see the column without its entry', () async {
        await repository.setPreferredMixMode(PreferredMixMode.legacyInstantMix);
        final seen = <({bool serverMix, bool lastFm})>[];
        final sub = repository.watchSettings().listen(
          (row) => seen.add((
            serverMix: row.legacyInstantMixEnabled,
            lastFm: sameVibesLastFmChosen(row.disabledIntegrations),
          )),
        );
        await pumpEventQueue();
        seen.clear();
        await repository.setPreferredMixMode(PreferredMixMode.sameVibesLastFm);
        await pumpEventQueue();
        await sub.cancel();
        expect(seen, isNotEmpty);
        expect(seen, everyElement((serverMix: false, lastFm: true)));
      }, skip: !sqliteAvailable);

      test('integration toggles and the update source keep the entry, and '
          'the entry survives them', () async {
        await repository.setPreferredMixMode(PreferredMixMode.sameVibesLastFm);
        await repository.setUpdateSource(UpdateSource.github);
        await repository.setIntegrationEnabled(
          'deezer.topSongs',
          enabled: false,
        );
        await repository.setIntegrationEnabled(
          'lastfm.sameVibes',
          enabled: false,
        );
        expect((await mode()).lastFm, isTrue);
        final row = await repository.getSettings();
        expect(parseDisabledIntegrationKeys(row.disabledIntegrations), {
          sameVibesLastFmSettingsKey,
          UpdateSource.githubSettingsKey,
          'deezer.topSongs',
          'lastfm.sameVibes',
        });
        await repository.setPreferredMixMode(PreferredMixMode.sameVibesDeezer);
        final after = parseDisabledIntegrationKeys(
          (await repository.getSettings()).disabledIntegrations,
        );
        expect(after, isNot(contains(sameVibesLastFmSettingsKey)));
        expect(after, contains(UpdateSource.githubSettingsKey));
        expect(after, contains('lastfm.sameVibes'));
      }, skip: !sqliteAvailable);
    });

    test('similar songs after a Search tap default on, and switched off '
        'stays off through the other writers (#1035)', () async {
      Future<bool> enabled() async => sameVibesFromSearchEnabled(
        (await repository.getSettings()).disabledIntegrations,
      );
      expect(await enabled(), isTrue);
      await repository.setSameVibesFromSearch(enabled: false);
      await repository.setIntegrationEnabled('deezer.topSongs', enabled: false);
      await repository.setUpdateSource(UpdateSource.github);
      await repository.setPreferredMixMode(PreferredMixMode.sameVibesLastFm);
      expect(await enabled(), isFalse);
      await repository.setSameVibesFromSearch(enabled: true);
      expect(await enabled(), isTrue);
      expect(
        parseDisabledIntegrationKeys(
          (await repository.getSettings()).disabledIntegrations,
        ),
        {
          'deezer.topSongs',
          UpdateSource.githubSettingsKey,
          sameVibesLastFmSettingsKey,
        },
      );
    }, skip: !sqliteAvailable);

    test('prefetch next on mobile data defaults on and roundtrips', () async {
      final initial = await repository.getSettings();
      expect(initial.prefetchNextOnMobileData, isTrue);
      await repository.saveSettings(
        initial.copyWith(prefetchNextOnMobileData: false),
      );
      expect(
        (await database.appSettingsDao.getSettings())!.prefetchNextOnMobileData,
        isFalse,
      );
      await repository.saveSettings(initial);
      expect((await repository.getSettings()).prefetchNextOnMobileData, isTrue);
    }, skip: !sqliteAvailable);

    test(
      'playlist destination targeted save survives stale full-row save',
      () async {
        final stale = await repository.getSettings();
        await repository.setPlaylistCreateOnServer(enabled: false);
        expect(
          (await repository.watchSettings().first).playlistCreateOnServer,
          isFalse,
        );
        await repository.saveSettings(stale.copyWith(scrobbleEnabled: false));
        expect(
          (await repository.getSettings()).playlistCreateOnServer,
          isFalse,
        );
        await repository.setPlaylistCreateOnServer(enabled: true);
        final restored = await repository.getSettings();
        expect(restored.playlistCreateOnServer, isTrue);
        expect(restored.scrobbleEnabled, isFalse);
      },
      skip: !sqliteAvailable,
    );

    test(
      'stale generic save preserves appearance, Looks and Home sections',
      () async {
        final stale = await repository.getSettings();
        final dao = database.appSettingsDao;
        final snapshot = AppearanceSnapshot.capture(
          stale.copyWith(
            themeMode: 'light',
            oledForAuto: true,
            colorStyle: 'immersive',
            colorSchemeSeed: 0xFF123456,
            dynamicAlbumColorEnabled: true,
            nightScheduleEnabled: true,
            nightScheduleStartMinutes: 100,
            nightScheduleEndMinutes: 200,
            albumArtShade: true,
            albumArtColoredShade: true,
            colorVividness: 2,
            surfaceDepthLight: 3,
            surfaceDepthDark: -3,
            surfaceTintLight: 2,
            surfaceTintDark: 3,
            controlColor: 'white',
            flatSurfaces: true,
            flatAreas: FlatAreas.fromBits(2),
            cornerStyle: NavisCornerStyle.square,
            nowPlayingBackground: NowPlayingBackground.artwork,
          ),
        );
        await dao.applyAppearanceSnapshot(snapshot);
        await dao.updateDensity(NavisDensity.compact);
        await dao.updateArtistViewMode('list');
        await dao.updateGridArtworkSize('large');
        await dao.updateCoverArtShape('rounded');
        await dao.updateNowPlayingArtShape('circle');
        await dao.updateMiniPlayerArtShape('square');
        await dao.updateArtistCardShape('square');
        await database.customStatement(
          'UPDATE app_settings SET album_grid_density = 6',
        );
        final look = AppearanceLook(id: 'new', name: 'New', snapshot: snapshot);
        await dao.updateAppearanceLooks(
          selectedLookId: look.id,
          looksJson: jsonEncode([look.toJson()]),
        );
        await dao.updateHomeSectionsHidden('["recently_added"]');
        await dao.updateHomeSectionOrder(
          '["recently_added","recently_played"]',
        );
        final before = (await dao.getSettings())!.toJson()..remove('updatedAt');

        await repository.saveSettings(stale.copyWith(scrobbleEnabled: false));

        final saved = await repository.getSettings();
        expect(saved.themeMode, 'light');
        expect(saved.selectedAppearanceLookId, look.id);
        expect(saved.appearanceLooks.single.snapshot, snapshot);
        expect(saved.homeSectionsHidden, ['recently_added']);
        expect(saved.scrobbleEnabled, isFalse);
        final after = (await dao.getSettings())!.toJson()..remove('updatedAt');
        expect(after, {...before, 'scrobbleEnabled': false});
      },
      skip: !sqliteAvailable,
    );

    test(
      'playlist destination defaults on and decodes the stored preference',
      () async {
        expect(
          const AppSettingsModel.defaults().playlistCreateOnServer,
          isTrue,
        );
        expect((await repository.getSettings()).playlistCreateOnServer, isTrue);
        await database.customStatement(
          'UPDATE app_settings SET playlist_create_on_server = 0',
        );
        final settings = await repository.getSettings();
        expect(settings.playlistCreateOnServer, isFalse);
        expect(
          (await repository.watchSettings().first).playlistCreateOnServer,
          isFalse,
        );
        expect(
          settings.copyWith(themeMode: 'light').playlistCreateOnServer,
          isFalse,
        );
        // Unrelated settings saves must not reset the sticky destination.
        await repository.saveSettings(settings.copyWith(themeMode: 'light'));
        expect(
          (await repository.getSettings()).playlistCreateOnServer,
          isFalse,
        );
      },
      skip: !sqliteAvailable,
    );

    test(
      'hidden Home sections distinguish built-in defaults from none',
      () async {
        final dao = database.appSettingsDao;
        await dao.updateHomeSectionOrder(
          jsonEncode(HomeSectionIds.defaultOrder),
        );
        await dao.updateHomeSectionsHidden(null);
        expect(
          HomeSectionIds.resolveHidden(
            (await repository.getSettings()).homeSectionsHidden,
          ),
          HomeSectionIds.defaultHidden,
        );
        await dao.updateHomeSectionsHidden('[]');
        final saved = await repository.getSettings();
        expect(saved.homeSectionsHidden, isEmpty);
        expect(
          HomeSectionIds.resolveHidden(
            saved.homeSectionsHidden,
            persistedOrder: saved.homeSectionOrder,
          ),
          isEmpty,
        );
      },
      skip: !sqliteAvailable,
    );

    test('nothing hidden on Home survives a full save', () async {
      final initial = await repository.getSettings();
      expect(initial.homeSectionsHidden, isNull);
      await database.appSettingsDao.updateHomeSectionsHidden('[]');
      final none = await repository.getSettings();
      expect(none.homeSectionsHidden, isEmpty);
      await repository.saveSettings(none);
      expect((await repository.getSettings()).homeSectionsHidden, isEmpty);
    });

    test(
      'setup preserves concurrent tint and controls unless changed in draft',
      () async {
        final initial = await repository.getSettings();
        final draft = initial.copyWith(
          surfaceTintLight: 3,
          controlColor: 'accent',
        );
        await database.appSettingsDao.updateColorTuning(draft.colorTuning);
        expect(
          (await repository.watchSettings().first).colorTuning,
          const ColorTuning(lightTint: 3, controls: NavisControlColor.accent),
        );
        await database.appSettingsDao.updateColorTuning(
          const ColorTuning(
            lightTint: 5,
            darkTint: 4,
            controls: NavisControlColor.accent,
          ),
        );
        await repository.saveOnboardingChanges(
          draft,
          draft.copyWith(surfaceDepthDark: 2),
        );
        expect(
          (await repository.getSettings()).colorTuning,
          const ColorTuning(
            darkDepth: 2,
            lightTint: 5,
            darkTint: 4,
            controls: NavisControlColor.accent,
          ),
        );
        await repository.saveOnboardingChanges(
          draft,
          draft.copyWith(surfaceTintLight: 1, controlColor: 'white'),
        );
        expect(
          (await repository.getSettings()).colorTuning,
          const ColorTuning(darkDepth: 2, lightTint: 1, darkTint: 4),
        );
      },
      skip: !sqliteAvailable,
    );

    test(
      'color tuning round trips and setup preserves concurrent unchanged axes',
      () async {
        final initial = await repository.getSettings();
        expect(initial.colorVividness, 0);
        expect(initial.surfaceDepthLight, 0);
        final draft = initial.copyWith(
          colorVividness: -3,
          surfaceDepthLight: 4,
        );
        await database.appSettingsDao.updateColorTuning(draft.colorTuning);
        final saved = await repository.getSettings();
        final watched = await repository.watchSettings().first;
        expect(saved.colorVividness, -3);
        expect(saved.surfaceDepthLight, 4);
        expect(watched.colorVividness, -3);
        expect(watched.surfaceDepthLight, 4);
        await database.appSettingsDao.updateColorTuning(
          const ColorTuning(vividness: 2, lightDepth: -5, darkDepth: 3),
        );
        await repository.saveOnboardingChanges(
          saved,
          saved.copyWith(colorVividness: 5),
        );
        final setup = await repository.getSettings();
        expect(setup.colorVividness, 5);
        expect(setup.surfaceDepthLight, -5);
        expect(setup.surfaceDepthDark, 3);
        await repository.saveOnboardingChanges(
          saved,
          saved.copyWith(themeMode: 'light'),
        );
        expect((await repository.getSettings()).colorVividness, 5);
        expect((await repository.getSettings()).surfaceDepthLight, -5);
        await repository.saveOnboardingChanges(
          saved,
          saved.copyWith(surfaceDepthDark: -4),
        );
        final darkEdited = await repository.getSettings();
        expect(
          darkEdited.colorTuning,
          const ColorTuning(vividness: 5, lightDepth: -5, darkDepth: -4),
        );
      },
      skip: !sqliteAvailable,
    );

    test(
      'setup Finish preserves values changed elsewhere after entry',
      () async {
        final initial = await repository.getSettings();
        await repository.saveDesktopPlaybackVolume(
          volume: 0.3,
          lastAudibleVolume: 0.3,
        );
        await database.appSettingsDao.updateColorStyle('immersive');
        await database.appSettingsDao.updateNightSchedule(startMinutes: 1000);
        final draft = initial.copyWith(
          themeMode: 'oled',
          nightScheduleEnabled: true,
          wifiMaxBitRate: 128,
          clearWifiFormat: true,
          albumQueueEnabled: false,
        );
        await repository.saveOnboardingChanges(initial, draft);
        final saved = await repository.getSettings();
        expect(saved.desktopPlaybackVolume, 0.3);
        expect(saved.colorStyle, 'immersive');
        expect(saved.nightScheduleStartMinutes, 1000);
        expect(saved.nightScheduleEnabled, isTrue);
        expect(saved.themeMode, 'oled');
        expect(saved.wifiMaxBitRate, 128);
        expect(saved.wifiFormat, isNull);
        expect(saved.albumQueueEnabled, isFalse);
      },
    );

    test(
      'shade flags round trip independently through save and watch',
      () async {
        final defaults = await repository.getSettings();
        expect(defaults.albumArtShade, isFalse);
        expect(const AppSettingsModel.defaults().albumArtShade, isFalse);
        for (final shade in [false, true]) {
          for (final colored in [false, true]) {
            final draft = defaults.copyWith(
              albumArtShade: shade,
              albumArtColoredShade: colored,
            );
            expect(draft.copyWith(themeMode: 'oled').albumArtShade, shade);
            await database.appSettingsDao.updateAlbumArtShade(enabled: shade);
            await database.appSettingsDao.updateAlbumArtColoredShade(
              enabled: colored,
            );
            final saved = await repository.getSettings();
            final watched = await repository.watchSettings().first;
            final row = (await database.appSettingsDao.getSettings())!;
            expect(saved.albumArtShade, shade);
            expect(saved.albumArtColoredShade, colored);
            expect(watched.albumArtShade, shade);
            expect(watched.albumArtColoredShade, colored);
            expect(row.albumArtShade, shade);
            expect(row.albumArtColoredShade, colored);
          }
        }
      },
      skip: !sqliteAvailable,
    );

    test('setup shade diff preserves concurrent flags until changed', () async {
      final initial = await repository.getSettings();
      await database.appSettingsDao.updateAlbumArtShade(enabled: true);
      await database.appSettingsDao.updateAlbumArtColoredShade(enabled: true);
      await repository.saveOnboardingChanges(
        initial,
        initial.copyWith(themeMode: 'oled'),
      );
      var saved = await repository.getSettings();
      expect(saved.albumArtShade, isTrue);
      expect(saved.albumArtColoredShade, isTrue);
      await repository.saveOnboardingChanges(
        saved,
        saved.copyWith(albumArtShade: false),
      );
      saved = await repository.getSettings();
      expect(saved.albumArtShade, isFalse);
      expect(saved.albumArtColoredShade, isTrue);
      await repository.saveOnboardingChanges(
        saved,
        saved.copyWith(albumArtShade: true, albumArtColoredShade: false),
      );
      saved = await repository.getSettings();
      expect(saved.albumArtShade, isTrue);
      expect(saved.albumArtColoredShade, isFalse);
    }, skip: !sqliteAvailable);

    test('Flat areas and shade round trip and reset independently', () async {
      final initial = await repository.getSettings();
      expect(initial.flatAreas.bits, 7);
      expect(initial.albumArtColoredShade, isFalse);
      for (var bits = 0; bits <= 7; bits++) {
        final areas = FlatAreas.fromBits(bits);
        await database.appSettingsDao.updateFlatAreas(areas.bits);
        await database.appSettingsDao.updateAlbumArtColoredShade(enabled: true);
        final saved = await repository.getSettings();
        expect(saved.flatAreas, areas);
        expect(saved.albumArtColoredShade, isTrue);
        expect((await repository.watchSettings().first).flatAreas, areas);
        expect((await database.appSettingsDao.getSettings())!.flatAreas, bits);
      }
    }, skip: !sqliteAvailable);

    test(
      'setup diffs preserve concurrent area/shade writes until changed',
      () async {
        final initial = await repository.getSettings();
        await database.appSettingsDao.updateFlatAreas(0);
        await database.appSettingsDao.updateAlbumArtColoredShade(enabled: true);
        await repository.saveOnboardingChanges(
          initial,
          initial.copyWith(themeMode: 'oled'),
        );
        var saved = await repository.getSettings();
        expect(saved.flatAreas.bits, 0);
        expect(saved.albumArtColoredShade, isTrue);
        await repository.saveOnboardingChanges(
          initial,
          initial.copyWith(
            flatAreas: const FlatAreas(nowPlaying: false),
            albumArtColoredShade: true,
          ),
        );
        saved = await repository.getSettings();
        expect(saved.flatAreas.bits, 5);
        expect(saved.albumArtColoredShade, isTrue);
        await repository.saveOnboardingChanges(
          saved,
          saved.copyWith(albumArtColoredShade: false),
        );
        expect((await repository.getSettings()).albumArtColoredShade, isFalse);
      },
      skip: !sqliteAvailable,
    );

    test('corner style maps, saves, watches and resets', () async {
      final defaults = await repository.getSettings();
      expect(defaults.cornerStyle, NavisCornerStyle.rounded);
      expect(
        const AppSettingsModel.defaults().cornerStyle,
        NavisCornerStyle.rounded,
      );
      for (final style in NavisCornerStyle.values) {
        await database.appSettingsDao.updateCornerStyle(style.name);
        final targeted = await repository.getSettings();
        expect(targeted.cornerStyle, style);
        expect(targeted.copyWith(themeMode: 'oled').cornerStyle, style);
        await repository.saveSettings(
          targeted.copyWith(scrobbleEnabled: false),
        );
        expect((await repository.getSettings()).cornerStyle, style);
        expect(
          (await database.appSettingsDao.getSettings())!.cornerStyle,
          style.name,
        );
        final savedStyle = style == NavisCornerStyle.square
            ? NavisCornerStyle.soft
            : NavisCornerStyle.square;
        await database.appSettingsDao.updateCornerStyle(savedStyle.name);
        expect(
          (await repository.watchSettings().first).cornerStyle,
          savedStyle,
        );
        expect(
          (await database.appSettingsDao.getSettings())!.cornerStyle,
          savedStyle.name,
        );
      }
      await database.customStatement(
        "UPDATE app_settings SET corner_style = 'unknown'",
      );
      expect(
        (await repository.getSettings()).cornerStyle,
        NavisCornerStyle.rounded,
      );
    }, skip: !sqliteAvailable);

    test('background and density map, save and watch', () async {
      final defaults = await repository.getSettings();
      expect(defaults.nowPlayingBackground, NowPlayingBackground.artwork);
      expect(defaults.density, NavisDensity.comfortable);
      await database.appSettingsDao.updateNowPlayingBackground('artwork');
      await database.appSettingsDao.updateDensity(NavisDensity.compact);
      final targeted = await repository.getSettings();
      expect(targeted.nowPlayingBackground, NowPlayingBackground.artwork);
      expect(targeted.homeDensity, NavisDensity.compact);
      await repository.saveSettings(targeted.copyWith(scrobbleEnabled: false));
      expect(
        (await repository.getSettings()).nowPlayingBackground,
        NowPlayingBackground.artwork,
      );
      for (final background in NowPlayingBackground.values) {
        await database.appSettingsDao.updateNowPlayingBackground(
          background.storageKey,
        );
        await database.appSettingsDao.updateDensity(NavisDensity.compact);
        final watched = await repository.watchSettings().first;
        expect(watched.nowPlayingBackground, background);
        expect(watched.density, NavisDensity.compact);
        final row = (await database.appSettingsDao.getSettings())!;
        expect(row.nowPlayingBackground, background.storageKey);
      }
      await database.customStatement(
        "UPDATE app_settings SET now_playing_background = 'unknown', art_tinted_now_playing = 0, home_density = 'unknown'",
      );
      final unknown = await repository.getSettings();
      expect(unknown.nowPlayingBackground, NowPlayingBackground.artwork);
      expect(unknown.density, NavisDensity.comfortable);
    }, skip: !sqliteAvailable);

    test('keep title versions visible maps and watches', () async {
      expect((await repository.getSettings()).keepTitleVersionVisible, isTrue);
      await database.appSettingsDao.updateKeepTitleVersionVisible(
        enabled: false,
      );
      final settings = await repository.getSettings();
      expect(settings.keepTitleVersionVisible, isFalse);
      expect(
        (await repository.watchSettings().first).keepTitleVersionVisible,
        isFalse,
      );
    }, skip: !sqliteAvailable);

    test('queue end start again maps, saves and watches', () async {
      expect((await repository.getSettings()).queueEndStartAgain, isTrue);
      expect(const AppSettingsModel.defaults().queueEndStartAgain, isTrue);
      await database.customStatement(
        'UPDATE app_settings SET queue_end_start_again = 0',
      );
      expect((await repository.getSettings()).queueEndStartAgain, isFalse);
      expect(
        (await repository.watchSettings().first).queueEndStartAgain,
        isFalse,
      );
      final saved = (await repository.getSettings()).copyWith(
        queueEndStartAgain: true,
      );
      await repository.saveSettings(saved);
      expect((await repository.getSettings()).queueEndStartAgain, isTrue);
    }, skip: !sqliteAvailable);

    test('stale onboarding drafts preserve setup release markers', () async {
      final stale = await repository.getSettings();
      await repository.updateSetupHighlightsSeenRelease('1.5.0');
      await repository.updateSetupCardDismissedRelease('1.5.0');
      await repository.saveSettings(stale.copyWith(scrobbleEnabled: false));
      final saved = await repository.getSettings();
      expect(saved.setupHighlightsSeenRelease, '1.5.0');
      expect(saved.setupCardDismissedRelease, '1.5.0');
      expect(saved.scrobbleEnabled, isFalse);
      final watched = await repository.watchSettings().first;
      expect(watched.setupHighlightsSeenRelease, '1.5.0');
      expect(watched.setupCardDismissedRelease, '1.5.0');
      final cleared = saved.copyWith(
        clearSetupHighlightsSeenRelease: true,
        clearSetupCardDismissedRelease: true,
      );
      expect(cleared.setupHighlightsSeenRelease, isNull);
      expect(cleared.setupCardDismissedRelease, isNull);
      expect(
        saved.copyWith(themeMode: 'oled').setupHighlightsSeenRelease,
        '1.5.0',
      );
    }, skip: !sqliteAvailable);

    test(
      'stale generic saves preserve integration switches and credentials',
      () async {
        await repository.updateListenBrainzConnection(
          tokenValid: true,
          userName: 'fixture',
          scrobblingEnabled: true,
        );
        final stale = await repository.getSettings();
        await repository.setIntegrationEnabled('lrclib.lyrics', enabled: false);
        await repository.setIntegrationEnabled(
          'updates.automatic',
          enabled: false,
        );
        await repository.setPreferredMixMode(PreferredMixMode.legacyInstantMix);
        await repository.setIntegrationEnabled(
          'listenbrainz.scrobbling',
          enabled: false,
        );
        await repository.updateListenBrainzConnection(tokenValid: false);
        await repository.saveSettings(stale.copyWith(scrobbleEnabled: false));
        final saved = await repository.getSettings();
        expect(saved.useLrclib, isFalse);
        expect(saved.updateCheckEnabled, isFalse);
        expect(saved.legacyInstantMixEnabled, isTrue);
        expect(saved.listenBrainzScrobblingEnabled, isFalse);
        expect(saved.listenBrainzTokenValid, isFalse);
        expect(saved.listenBrainzUserName, isNull);
        expect(saved.scrobbleEnabled, isFalse);
      },
      skip: !sqliteAvailable,
    );

    test('a valid token without a user name forgets the old name', () async {
      await repository.updateListenBrainzConnection(
        tokenValid: true,
        userName: 'fixture',
      );
      await repository.updateListenBrainzConnection(
        tokenValid: false,
        keepUserName: true,
      );
      expect((await repository.getSettings()).listenBrainzUserName, 'fixture');

      await repository.updateListenBrainzConnection(tokenValid: true);
      expect((await repository.getSettings()).listenBrainzUserName, isNull);
    }, skip: !sqliteAvailable);

    test('switching scrobbling off drops the waiting listens', () async {
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(id: 's1', title: 'Song'),
      ]);
      final now = DateTime.now();
      for (final provider in ['subsonic', 'listenbrainz']) {
        await database.scrobbleDao.enqueue(
          songId: 's1',
          provider: provider,
          submission: true,
          sessionKey: 'k',
          createdAt: now,
          nextAttemptAt: now,
          expiresAt: now,
        );
      }
      await repository.setIntegrationEnabled(
        'listenbrainz.scrobbling',
        enabled: true,
      );
      expect(await database.scrobbleDao.countEntries(), 2);

      await repository.setIntegrationEnabled(
        'listenbrainz.scrobbling',
        enabled: false,
      );
      final left = await database.select(database.scrobbleQueueTable).get();
      expect(left.map((row) => row.provider), ['subsonic']);
    }, skip: !sqliteAvailable);

    test('stale saves cannot restore a cleared Last.fm key', () async {
      await repository.updateLastFmApiKey('fixture-key');
      final stale = await repository.getSettings();
      await repository.updateLastFmApiKey(null);
      await repository.saveSettings(stale);
      expect((await repository.getSettings()).lastFmApiKey, isNull);
      await repository.setIntegrationEnabled('lrclib.lyrics', enabled: false);
      await repository.updateLastFmApiKey('replacement-fixture-key');
      expect((await repository.getSettings()).useLrclib, isFalse);
    }, skip: !sqliteAvailable);

    test('the key writer writes only the key', () async {
      await repository.setIntegrationEnabled('lrclib.lyrics', enabled: false);
      await repository.updateListenBrainzConnection(
        tokenValid: true,
        userName: 'fixture',
        scrobblingEnabled: true,
      );
      await repository.updateLastFmApiKey('fixture-key');
      final saved = await repository.getSettings();
      expect(saved.lastFmApiKey, 'fixture-key');
      expect(saved.useLrclib, isFalse);
      expect(saved.listenBrainzTokenValid, isTrue);
      expect(saved.listenBrainzUserName, 'fixture');
      expect(saved.listenBrainzScrobblingEnabled, isTrue);
    }, skip: !sqliteAvailable);

    test('persists cached playback preference', () async {
      await repository.saveSettings(
        const AppSettingsModel.defaults().copyWith(cachedPlaybackFirst: true),
      );

      final saved = await repository.getSettings();
      expect(saved.cachedPlaybackFirst, isTrue);

      await repository.resetPlaybackDefaults();
      final reset = await repository.getSettings();
      expect(reset.cachedPlaybackFirst, isFalse);
    }, skip: !sqliteAvailable);

    test(
      'round trips appearance settings and keeps them through a playback reset',
      () async {
        final defaults = await repository.getSettings();
        expect(defaults.oledForAuto, isFalse);
        expect(defaults.nightScheduleEnabled, isFalse);
        expect(defaults.nightScheduleStartMinutes, 1320);
        expect(defaults.nightScheduleEndMinutes, 420);
        expect(defaults.flatSurfaces, isFalse);
        await database.appSettingsDao.updateOledForAuto(enabled: true);
        await database.appSettingsDao.updateNightSchedule(
          enabled: true,
          startMinutes: 1200,
          endMinutes: 480,
        );
        await database.appSettingsDao.updateFlatSurfaces(enabled: true);
        final saved = await repository.getSettings();
        expect(saved.oledForAuto, isTrue);
        expect(saved.nightScheduleEnabled, isTrue);
        expect(saved.nightScheduleStartMinutes, 1200);
        expect(saved.nightScheduleEndMinutes, 480);
        expect(saved.flatSurfaces, isTrue);
        await repository.saveSettings(saved.copyWith(scrobbleEnabled: false));
        final preserved = await repository.getSettings();
        expect(preserved.oledForAuto, isTrue);
        expect(preserved.nightScheduleEnabled, isTrue);
        expect(preserved.nightScheduleStartMinutes, 1200);
        expect(preserved.nightScheduleEndMinutes, 480);
        expect(preserved.flatSurfaces, isTrue);

        await repository.resetPlaybackDefaults();
        final afterPlaybackReset = await repository.getSettings();
        expect(afterPlaybackReset.oledForAuto, isTrue);
        expect(afterPlaybackReset.nightScheduleEnabled, isTrue);
        expect(afterPlaybackReset.flatSurfaces, isTrue);
      },
      skip: !sqliteAvailable,
    );

    test('targeted writer clamps Night schedule minutes', () async {
      await database.appSettingsDao.updateNightSchedule(
        startMinutes: -1,
        endMinutes: 1440,
      );
      final saved = await repository.getSettings();
      expect(saved.nightScheduleStartMinutes, 0);
      expect(saved.nightScheduleEndMinutes, 1439);
    }, skip: !sqliteAvailable);

    test('round trips colour style independently of theme mode', () async {
      final defaults = await repository.getSettings();
      expect(defaults.colorStyle, 'neutral');
      await database.appSettingsDao.updateThemeMode('oled');
      await database.appSettingsDao.updateColorStyle('pastel');

      final saved = await repository.getSettings();
      expect(saved.colorStyle, 'pastel');
      expect(saved.themeMode, 'oled');
      await database.appSettingsDao.updateThemeMode('light');
      expect((await repository.getSettings()).colorStyle, 'pastel');
    }, skip: !sqliteAvailable);

    // The exit writes run together, the page's from a row read before them.
    test('a general save from an older read keeps the newer volume', () async {
      final stale = await repository.getSettings();
      await repository.saveDesktopPlaybackVolume(
        volume: 0.3,
        lastAudibleVolume: 0.3,
      );
      await repository.savePlaybackAdjustments(
        values: const PlaybackAdjustments(speed: 1.5),
        selectedPresetId: null,
      );

      await repository.saveSettings(
        stale.copyWith(lyricFollowSeeking: !stale.lyricFollowSeeking),
      );

      final saved = await repository.getSettings();
      expect(saved.desktopPlaybackVolume, 0.3);
      expect(saved.desktopLastAudibleVolume, 0.3);
      expect(saved.playbackSpeed, 1.5);
      expect(saved.lyricFollowSeeking, !stale.lyricFollowSeeking);
    }, skip: !sqliteAvailable);

    test(
      'persists and normalizes desktop playback volume atomically',
      () async {
        await database.appSettingsDao.updateThemeMode('oled');

        await repository.saveDesktopPlaybackVolume(
          volume: 0.37,
          lastAudibleVolume: 0.37,
        );
        var saved = await repository.getSettings();
        expect(saved.desktopPlaybackVolume, 0.37);
        expect(saved.desktopLastAudibleVolume, 0.37);
        expect(saved.themeMode, 'oled');

        await repository.saveDesktopPlaybackVolume(
          volume: -1,
          lastAudibleVolume: 0,
        );
        saved = await repository.getSettings();
        expect(saved.desktopPlaybackVolume, 0);
        expect(saved.desktopLastAudibleVolume, 1);
      },
      skip: !sqliteAvailable,
    );
  });
}
