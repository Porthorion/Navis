import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/auth/data/server_address_probe.dart';
import 'package:navis/src/features/auth/data/server_connection_service.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_fingerprint.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_connection_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/presentation/server_settings_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/color_adjustment.dart';
import 'package:navis/src/theme/navis_theme.dart';

import '../../../../helpers/test_theme.dart';

class _Service extends ServerConnectionService {
  @override
  Future<ServerConnectionProbeResult> probe({
    required String url,
    required String username,
    required String password,
  }) => throw UnimplementedError();

  @override
  Future<AddressProbeOutcome> checkAddress({
    required String url,
    required String username,
    required String password,
    required String apiVersion,
    required bool useLegacyAuth,
    required ServerAddressRole role,
    ServerFingerprint? expected,
  }) async => url.startsWith('http://')
      ? (status: AddressProbeStatus.unreachable, fingerprint: null)
      : (
          status: AddressProbeStatus.ok,
          fingerprint: (
            type: 'navidrome',
            serverVersion: '0.55.0',
            openSubsonic: true,
            version: null,
            error: null,
          ),
        );
}

class _Config extends ServerConfigNotifier {
  @override
  Future<void> saveServerFingerprint(
    int serverId,
    ServerFingerprint fingerprint,
  ) async {}

  @override
  Future<ServerConfigModel?> build() async => const ServerConfigModel(
    id: 1,
    name: 'porthorion',
    url: 'https://sub.porthorion.com',
    alternateUrl: 'http://192.168.1.20:4533',
    alternateIsInternal: true,
    username: 'khalifa',
    password: 'secret',
    apiVersion: '1.16.1',
  );
}

/// Preview of the second-address UI (#866) on a 360x800 phone at 1.0x and
/// 1.3x text, in an olive dark theme with white controls and the default
/// light theme. The PNGs are layout evidence, like the other preview goldens.
void main() {
  final themes = <String, ThemeData Function()>{
    'dark': () => buildDarkTheme(
      const Color(0xFF8BC34A),
      adjustment: const ColorAdjustment(controls: NavisControlColor.white),
    ),
    'light': () => buildLightTheme(Colors.deepPurple),
  };

  for (final MapEntry(key: themeName, value: theme) in themes.entries) {
    for (final scale in <double>[1.0, 1.3]) {
      testWidgets('second address $themeName ${scale}x', (tester) async {
        debugDesktopRuntimeOverride = false;
        addTearDown(() => debugDesktopRuntimeOverride = null);
        await tester.runAsync(
          (FontLoader(
            navisFontFamily,
          )..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'))).load,
        );
        // Icons render as boxes without the SDK's icon font.
        final icons = File(
          '${Platform.environment['FLUTTER_ROOT']}'
          '/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
        );
        if (icons.existsSync()) {
          await tester.runAsync(() async {
            final bytes = await icons.readAsBytes();
            await (FontLoader(
              'MaterialIcons',
            )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
          });
        }
        tester.view
          ..devicePixelRatio = 2
          ..physicalSize = const Size(720, 1600);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              serverConfigProvider.overrideWith(_Config.new),
              serverConnectionServiceProvider.overrideWithValue(_Service()),
              appSettingsProvider.overrideWith(
                (_) => Stream.value(const AppSettingsModel.defaults()),
              ),
            ],
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: testTheme(theme()),
              localizationsDelegates: navisLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: const ServerSettingsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Test Connection'));
        await tester.pumpAndSettle();
        final tag = '${themeName}_$scale'.replaceAll('.', '_');
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/second_address_card_$tag.png'),
        );
        await tester.ensureVisible(find.byTooltip('Edit Second Address'));
        await tester.tap(find.byTooltip('Edit Second Address'));
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/second_address_sheet_$tag.png'),
        );
        expect(tester.takeException(), isNull);
      });
    }
  }
}
