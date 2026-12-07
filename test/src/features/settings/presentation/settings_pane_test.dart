import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/routing/app_routes.dart';

void main() {
  group('settingsTwoPane gate', () {
    bool desktop(double width) => settingsTwoPane(
      desktopShell: true,
      phoneFormFactor: false,
      landscape: true,
      windowWidth: width,
    );
    bool touch(double width, {bool landscape = true, bool phone = false}) =>
        settingsTwoPane(
          desktopShell: false,
          phoneFormFactor: phone,
          landscape: landscape,
          windowWidth: width,
        );

    test('desktop windows from 950 are two-pane, monotonic to 1920', () {
      for (final width in <double>[960, 1050, 1280, 1920]) {
        expect(desktop(width), isTrue, reason: '$width');
      }
      for (final width in <double>[800, 900, 949]) {
        expect(desktop(width), isFalse, reason: '$width');
      }
      var seen = false;
      for (var width = 900.0; width <= 1920; width += 10) {
        seen = seen || desktop(width);
        expect(desktop(width), seen, reason: '$width');
      }
    });

    test('touch needs a landscape tablet window of 1100 or more', () {
      expect(touch(1194), isTrue);
      expect(touch(1280), isTrue);
      expect(touch(1032), isFalse);
      expect(touch(834, landscape: false), isFalse);
      expect(touch(1194, landscape: false), isFalse);
      expect(touch(844, phone: true), isFalse);
      expect(touch(1280, phone: true), isFalse);
    });
  });

  test('gutter is 48 on wide desktop windows and 32 elsewhere', () {
    expect(settingsPaneGutter(desktopShell: true, windowWidth: 1280), 48);
    expect(settingsPaneGutter(desktopShell: true, windowWidth: 1200), 48);
    expect(settingsPaneGutter(desktopShell: true, windowWidth: 1199), 32);
    expect(settingsPaneGutter(desktopShell: false, windowWidth: 1400), 32);
  });

  group('settingsPageAt', () {
    SettingsPage? at(String location) => settingsPageAt(Uri.parse(location));

    test('every page selects itself, shortcuts selects Desktop', () {
      for (final page in SettingsPage.values) {
        expect(
          at(page.location),
          page == SettingsPage.shortcuts ? SettingsPage.desktop : page,
          reason: page.name,
        );
      }
    });

    test('the root selects Playback and sub-pages select their parent', () {
      expect(at(AppRoutes.settings), SettingsPage.playback);
      expect(at('${AppRoutes.settings}/'), SettingsPage.playback);
      expect(at(AppearancePage.shape.location), SettingsPage.appearance);
      expect(at(AppRoutes.changelog), SettingsPage.about);
      expect(at(AppRoutes.privacy), SettingsPage.about);
      expect(at(AppRoutes.matchFlow), SettingsPage.playback);
      expect(at('${AppRoutes.equalizer}?x=1'), SettingsPage.equalizer);
    });

    test('cast device settings highlight Playback; other places none', () {
      expect(at(AppRoutes.castDeviceSettings('dev-1')), SettingsPage.playback);
      expect(at(AppRoutes.library), isNull);
      expect(at(AppRoutes.home), isNull);
      // A shared prefix is not a page: downloads is not desktop.
      expect(at(SettingsPage.downloads.location), SettingsPage.downloads);
    });
  });

  group('settingsPaneLayout', () {
    ({double gutter, double pageColumn, double? previewColumn}) layout(
      double body, {
      bool desktop = true,
      double? window,
    }) => settingsPaneLayout(
      body: body,
      desktopShell: desktop,
      windowWidth: window ?? body + 240,
    );

    test('1920 desktop: 360 preview beside 736 of options', () {
      final l = layout(1699, window: 1920);
      expect((l.gutter, l.pageColumn, l.previewColumn), (48, 1128, 360));
      expect(
        l.pageColumn - kSettingsPaneGap - l.previewColumn!,
        736,
        reason: 'options column',
      );
    });

    test('1280 desktop with the full sidebar: the band, 632 page column', () {
      final l = layout(1040, window: 1280);
      expect((l.gutter, l.pageColumn, l.previewColumn), (48, 632, null));
    });

    test('1280 with the icon sidebar: 288 preview beside 480 of options', () {
      final l = layout(1208, window: 1280);
      expect(l.previewColumn, 288);
      expect(l.pageColumn - kSettingsPaneGap - l.previewColumn!, 480);
    });

    test('touch landscape keeps the 32 gutter', () {
      final l = layout(1100, desktop: false, window: 1194);
      expect((l.gutter, l.pageColumn, l.previewColumn), (32, 724, 240));
    });

    test('the band replaces the column below 1100 of body', () {
      expect(layout(1099).previewColumn, isNull);
      expect(layout(1100).previewColumn, isNotNull);
      final d960 = layout(888, window: 960);
      expect(
        (d960.gutter, d960.pageColumn, d960.previewColumn),
        (32, 512, null),
      );
    });

    test('the page column stops growing at the group max width', () {
      final wide = layout(3000, window: 3240);
      expect(
        wide.pageColumn,
        kSettingsPaneMaxWidth - kSettingsIndexWidth - kSettingsPaneGap,
      );
      expect(wide.previewColumn, kSettingsPreviewColumnMax);
    });
  });
}
