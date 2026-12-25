import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/navis_density.dart';
import 'package:navis/src/features/settings/domain/now_playing_background.dart';

void main() {
  test('background storage keys round trip and unknown values use tinted', () {
    for (final background in NowPlayingBackground.values) {
      expect(NowPlayingBackground.parse(background.storageKey), background);
    }
    expect(NowPlayingBackground.parse(null), NowPlayingBackground.artwork);
    expect(NowPlayingBackground.parse(''), NowPlayingBackground.artwork);
    expect(NowPlayingBackground.parse('unknown'), NowPlayingBackground.artwork);
  });

  test(
    'density storage keys round trip and unknown values use comfortable',
    () {
      for (final density in NavisDensity.values) {
        expect(NavisDensity.parse(density.storageKey), density);
      }
      expect(NavisDensity.parse(null), NavisDensity.comfortable);
      expect(NavisDensity.parse(''), NavisDensity.comfortable);
      expect(NavisDensity.parse('unknown'), NavisDensity.comfortable);
    },
  );

  test('model copy preserves typed background and density', () {
    const defaults = AppSettingsModel.defaults();
    final artwork = defaults.copyWith(
      nowPlayingBackground: NowPlayingBackground.artwork,
      homeDensity: NavisDensity.compact,
    );
    expect(artwork.homeDensity, NavisDensity.compact);
    expect(
      artwork.copyWith(themeMode: 'light').nowPlayingBackground,
      NowPlayingBackground.artwork,
    );
    expect(
      artwork
          .copyWith(nowPlayingBackground: NowPlayingBackground.plain)
          .nowPlayingBackground,
      NowPlayingBackground.plain,
    );
  });

  test('a Floating phone bar draws a stored Docked mini player Floating', () {
    for (final (mini, nav, phone, shown) in [
      ('docked', 'floating', true, 'floating'),
      ('docked', 'docked', true, 'docked'),
      // Tablets and desktop keep the default bar value and have no bar.
      ('docked', 'floating', false, 'docked'),
      ('compact', 'floating', true, 'compact'),
      ('floating', 'docked', true, 'floating'),
    ]) {
      final settings = const AppSettingsModel.defaults().copyWith(
        miniPlayerStyle: mini,
        navBarStyle: nav,
      );
      expect(
        settings.miniPlayerStyleFor(phoneNavBar: phone),
        shown,
        reason: '$mini, $nav, $phone',
      );
    }
  });
}
