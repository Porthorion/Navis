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
}
