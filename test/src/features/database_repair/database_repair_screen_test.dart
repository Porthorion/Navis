import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/app.dart';
import 'package:navis/src/common_widgets/navis_icon.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/login_screen.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/database_repair/database_repair_provider.dart';
import 'package:navis/src/features/database_repair/database_repair_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:path/path.dart' as p;

import '../../../helpers/damaged_database_fakes.dart';

class _SignOut implements SignOutService {
  @override
  Future<void> get pendingSignOut async {}

  @override
  Future<void> signOut({required bool wipeLocalData}) async {}
}

/// What the sign-out leaves behind: a failed bootstrap that only a restart
/// (the repair's `retry()`) brings back.
class _FailedBootstrap extends AudioBootstrapController {
  @override
  AudioBootstrapState build() => const AudioBootstrapState.failed('stopped');

  @override
  Future<void> retry() async =>
      state = const AudioBootstrapState(status: AudioBootstrapStatus.ready);
}

class _ServerConfig extends ServerConfigNotifier {
  /// Holds the session refresh, the repair's last step, until completed.
  static Completer<void>? refreshGate;

  @override
  Future<ServerConfigModel?> build() async => null;

  @override
  Future<void> refresh() async => await refreshGate?.future;
}

const _seed = Color(0xFFFFFFFF);

Widget _host(
  DamagedDatabaseFake database,
  ThemeData theme, {
  bool desktop = false,
  Future<bool> Function(String)? openFolder,
  Directory? dataFolder,
  List<Override> extra = const <Override>[],
}) => ProviderScope(
  overrides: <Override>[
    navisDatabaseProvider.overrideWithValue(database),
    signOutServiceProvider.overrideWithValue(_SignOut()),
    serverConfigProvider.overrideWith(_ServerConfig.new),
    if (dataFolder != null)
      databaseDataFolderProvider.overrideWithValue(() async => dataFolder),
    ...extra,
  ],
  child: MaterialApp(
    theme: theme,
    localizationsDelegates: navisLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: DatabaseRepairScreen(
      desktop: desktop,
      openFolder: openFolder ?? (_) async => true,
    ),
  ),
);

void main() {
  final themes = <String, ThemeData>{
    'light': buildLightTheme(_seed),
    'dark': buildDarkTheme(_seed),
    'OLED': buildOledTheme(_seed),
  };

  for (final MapEntry(key: name, value: theme) in themes.entries) {
    for (final size in const [Size(390, 844), Size(1280, 800)]) {
      testWidgets(
        'renders in $name at ${size.width.toInt()} px with a database '
        'whose every query throws',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            _host(DamagedDatabaseFake(), theme, desktop: size.width > 800),
          );
          await tester.pumpAndSettle();

          expect(find.text('Navis Needs to Repair Itself'), findsOneWidget);
          expect(find.byType(NavisIcon), findsOneWidget);
          expect(find.widgetWithText(FilledButton, 'Repair'), findsOneWidget);
          expect(find.widgetWithText(TextButton, 'Get Help'), findsOneWidget);
          expect(find.byType(CircularProgressIndicator), findsNothing);
          expect(tester.takeException(), isNull);
          // The copy the owner approved: what is lost and what is kept.
          expect(find.textContaining('Reload your library'), findsOneWidget);
          expect(
            find.textContaining('playlists and radio stations'),
            findsOneWidget,
          );
          expect(find.textContaining('Not on your server'), findsOneWidget);
          expect(find.textContaining('Settings › Downloads'), findsOneWidget);
        },
      );
    }
  }

  testWidgets('while repairing the progress sits inside the disabled button', (
    tester,
  ) async {
    final gate = Completer<void>();
    final database = DamagedDatabaseFake()..reverifyGate = gate.future;
    await tester.pumpWidget(_host(database, themes['light']!));
    await tester.tap(find.widgetWithText(FilledButton, 'Repair'));
    await tester.pump();

    final button = find.byType(FilledButton);
    expect(
      find.descendant(of: button, matching: find.text('Repairing…')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: button,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    // No ring around the icon and no separate status line.
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Repairing…'), findsOneWidget);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    expect(
      tester.widget<TextButton>(find.byType(TextButton)).onPressed,
      isNull,
    );
    expect(find.textContaining("couldn't finish"), findsNothing);

    gate.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('a failed repair shows the retry text above the buttons and '
      'keeps the block', (tester) async {
    final database = DamagedDatabaseFake()
      ..repairFailures.add(const FileSystemException('locked'));
    await tester.pumpWidget(_host(database, themes['dark']!));
    await tester.tap(find.widgetWithText(FilledButton, 'Repair'));
    await tester.pumpAndSettle();

    expect(
      find
          .text(
            "Navis couldn't finish the repair. Close any other Navis windows "
            'and try again.',
          )
          .hitTestable(),
      findsOneWidget,
    );
    expect(find.byType(CircularProgressIndicator), findsNothing);
    final repair = find.widgetWithText(FilledButton, 'Repair');
    expect(tester.widget<FilledButton>(repair).onPressed, isNotNull);
    expect(database.damage.value, isNotNull);

    await tester.tap(repair);
    await tester.pumpAndSettle();
    expect(database.repairCalls, 2);
    expect(find.textContaining("couldn't finish"), findsNothing);
  });

  // The failure text used to be the last child of the scroll body, below the
  // fold on a 1184x721 window or a short phone (#964, Windows runtime pass).
  for (final size in const [Size(1184, 721), Size(390, 640)]) {
    for (final unknown in const [true, false]) {
      testWidgets('the failure text and both buttons stay on screen at '
          '${size.width.toInt()}x${size.height.toInt()} after '
          '${unknown ? 'an unverifiable file check' : 'a failed repair'}', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final database = DamagedDatabaseFake(
          verdict: unknown ? DamageVerdict.unknown : DamageVerdict.damaged,
        );
        if (!unknown) {
          database.repairFailures.add(const FileSystemException('locked'));
        }
        await tester.pumpWidget(
          _host(database, themes['light']!, desktop: size.width > 800),
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Repair'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('databaseRepairFailure')).hitTestable(),
          findsOneWidget,
        );
        expect(
          find.widgetWithText(FilledButton, 'Repair').hitTestable(),
          findsOneWidget,
        );
        expect(
          find.widgetWithText(TextButton, 'Get Help').hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('Get help copies the details and, on desktop, opens the data '
      'folder', (tester) async {
    final folder = Directory.systemTemp.createTempSync('navis-help-');
    addTearDown(() => folder.deleteSync(recursive: true));
    File(p.join(folder.path, 'navis.sqlite.sqlite.corrupt'))
        .writeAsStringSync('');
    File(p.join(folder.path, 'navis.sqlite.sqlite.corrupt.1'))
        .writeAsStringSync('');
    File(p.join(folder.path, 'navis.sqlite.sqlite.corrupt.1-wal'))
        .writeAsStringSync('');
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final opened = <String>[];
    await tester.pumpWidget(
      _host(
        DamagedDatabaseFake(),
        themes['light']!,
        desktop: true,
        dataFolder: folder,
        openFolder: (path) async {
          opened.add(path);
          return true;
        },
      ),
    );
    expect(
      find.text('Get help: copies the error details and opens the data folder'),
      findsOneWidget,
    );
    // Listing the folder is real file I/O, which fake time never finishes.
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(TextButton, 'Get Help'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();

    expect(opened, <String>[folder.path]);
    expect(copied, contains('code 11'));
    expect(copied, contains('SELECT * FROM "artists"'));
    expect(copied, contains('earlier damaged copies: 2'));
    expect(find.text('Details copied'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('Get help on mobile only copies', (tester) async {
    final folder = Directory.systemTemp.createTempSync('navis-help-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final opened = <String>[];
    await tester.pumpWidget(
      _host(
        DamagedDatabaseFake(),
        themes['light']!,
        dataFolder: folder,
        openFolder: (path) async {
          opened.add(path);
          return true;
        },
      ),
    );
    expect(find.text('Get help: copies the error details'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(TextButton, 'Get Help'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();

    expect(opened, isEmpty);
    expect(find.text('Details copied'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('NavisApp shows the repair page as soon as the database is '
      'damaged, before it reads any setting', (tester) async {
    final database = DamagedDatabaseFake(damaged: false);
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          navisDatabaseProvider.overrideWithValue(database),
          signOutServiceProvider.overrideWithValue(_SignOut()),
          serverConfigProvider.overrideWith(_ServerConfig.new),
        ],
        child: const NavisApp(),
      ),
    );
    await tester.pump();
    expect(find.byType(DatabaseRepairScreen), findsNothing);

    database.damageValue = DamagedDatabaseFake.testDamage();
    await tester.pump();
    await tester.pump();

    expect(find.byType(DatabaseRepairScreen), findsOneWidget);
    expect(find.text('Navis Needs to Repair Itself'), findsOneWidget);

    // Repair swaps the file; the page stays until the session refresh ended,
    // then the app comes back.
    final gate = _ServerConfig.refreshGate = Completer<void>();
    addTearDown(() => _ServerConfig.refreshGate = null);
    await tester.tap(find.widgetWithText(FilledButton, 'Repair'));
    await tester.pump();
    await tester.pump();
    expect(
      database.damage.value,
      isNull,
      reason: 'the file is already swapped',
    );
    expect(find.byType(DatabaseRepairScreen), findsOneWidget);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(DatabaseRepairScreen), findsNothing);
  });

  testWidgets('after a repair the login page shows, not the playback recovery '
      'overlay of the sign-out-failed bootstrap', (tester) async {
    final database = DamagedDatabaseFake();
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          navisDatabaseProvider.overrideWithValue(database),
          signOutServiceProvider.overrideWithValue(_SignOut()),
          serverConfigProvider.overrideWith(_ServerConfig.new),
          serverConfigStateProvider.overrideWithValue(const AsyncData(null)),
          audioBootstrapControllerProvider.overrideWith(_FailedBootstrap.new),
        ],
        child: const NavisApp(
          requirePlaybackBootstrap: true,
          schedulePlaybackBootstrap: false,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byType(DatabaseRepairScreen), findsOneWidget);
    // main() starts the bootstrap at launch, so the repair finds it existing.
    ProviderScope.containerOf(tester.element(find.byType(DatabaseRepairScreen)))
        .read(audioBootstrapControllerProvider);

    await tester.tap(find.widgetWithText(FilledButton, 'Repair'));
    await tester.pump();
    await tester.pump();
    // The recovery card appears after a 5 s delay.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();

    expect(find.byType(DatabaseRepairScreen), findsNothing);
    expect(find.text('Playback Is Taking Longer Than Usual'), findsNothing);
    expect(find.byType(LoginScreen), findsOneWidget);
  });
}
