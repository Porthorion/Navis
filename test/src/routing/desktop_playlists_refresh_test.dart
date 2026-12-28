import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/navis_refresh_indicator.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/library/presentation/detail_load_states.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/routing/app_router.dart';
import 'package:navis/src/routing/app_routes.dart';

import '../../helpers/test_theme.dart';
import 'app_shell_navigation_harness.dart';

// Refreshing Library > Playlists on desktop with a keyboard or a mouse (#1693).

const _wide = Size(1440, 900);
const _narrow = Size(820, 640);

const _playlist = PlaylistsTableData(
  id: 'road',
  name: 'Road Trip',
  songCount: 3,
  duration: 600,
  owner: 'alice',
  isPublic: false,
  isLocal: false,
  readOnly: false,
);

/// How often the playlist list was asked for, and the answer to give next;
/// [reads] counts the reads of the stored list.
class _Refreshes {
  int count = 0;
  int reads = 0;
  Completer<void>? held;
}

Future<_Refreshes> _openPlaylists(
  WidgetTester tester, {
  required Size size,
  bool desktop = true,
  List<PlaylistsTableData> playlists = const [_playlist],
  bool failFirstRead = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  SnStaticLibrarySyncController.syncNowCalls = 0;
  final refreshes = _Refreshes();
  final container = snCreateContainerWithDatabase(
    overrides: [
      ...snAuthenticatedShellOverrides(desktopRuntime: desktop),
      playlistListProvider.overrideWith(
        (ref) => ++refreshes.reads == 1 && failFirstRead
            ? Stream.error(StateError('no database'))
            : Stream.value(playlists),
      ),
      playlistSyncProvider.overrideWith((ref) {
        refreshes.count++;
        return refreshes.held?.future ?? Future<void>.value();
      }),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: testNavisApp),
  );
  await tester.pumpAndSettle();
  container.read(appRouterProvider).go(AppRoutes.librarySection('playlists'));
  await tester.pumpAndSettle();
  return refreshes;
}

Future<void> _pressRefreshShortcut(WidgetTester tester) async {
  final modifier =
      Theme.of(tester.element(find.byType(Scaffold).first)).platform ==
          TargetPlatform.macOS
      ? LogicalKeyboardKey.metaLeft
      : LogicalKeyboardKey.controlLeft;
  await tester.sendKeyDownEvent(modifier);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
  await tester.sendKeyUpEvent(modifier);
  await tester.pumpAndSettle();
}

final _desktops = TargetPlatformVariant(<TargetPlatform>{
  TargetPlatform.linux,
  TargetPlatform.macOS,
});

void main() {
  for (final size in [_wide, _narrow]) {
    testWidgets('Ctrl/Cmd+R refreshes the library on Playlists at $size, '
        'wherever the focus is', (tester) async {
      await _openPlaylists(tester, size: size);
      int calls() => SnStaticLibrarySyncController.syncNowCalls;

      await _pressRefreshShortcut(tester);
      expect(calls(), 1, reason: 'just opened');

      final row = find.descendant(
        of: find.byKey(const ValueKey<String>('libraryDesktopPage')),
        matching: find.text('Road Trip'),
      );
      Focus.of(tester.element(row)).requestFocus();
      await tester.pumpAndSettle();
      await _pressRefreshShortcut(tester);
      expect(calls(), 2, reason: 'focus on a row');

      await tester.tapAt(Offset(size.width - 40, size.height / 2));
      await tester.pumpAndSettle();
      await _pressRefreshShortcut(tester);
      expect(calls(), 3, reason: 'after a click on empty space');

      // The focus stays in the field after filtering, so it works there too.
      final field = find.byType(TextField).first;
      await tester.enterText(field, 'road');
      await tester.pumpAndSettle();
      await _pressRefreshShortcut(tester);
      expect(calls(), 4, reason: 'focus in the filter field');
      expect(tester.widget<TextField>(field).controller!.text, 'road');
    }, variant: _desktops);

    for (final (state, playlists) in [
      ('list', const [_playlist]),
      ('empty state', const <PlaylistsTableData>[]),
    ]) {
      testWidgets('desktop $size has one Refresh button, $state', (
        tester,
      ) async {
        final refreshes = await _openPlaylists(
          tester,
          size: size,
          playlists: playlists,
        );
        final button = find.byType(DetailRefreshButton);
        expect(button, findsOneWidget);
        expect(find.byTooltip('Refresh'), findsOneWidget);
        final before = refreshes.count;

        await tester.tap(button);
        await tester.pumpAndSettle();

        expect(refreshes.count, before + 1);
        expect(tester.takeException(), isNull);
      }, variant: _desktops);
    }
  }

  testWidgets('the Refresh button works from the keyboard, spins while it '
      'runs and comes back after a failure', (tester) async {
    final semantics = tester.ensureSemantics();
    final refreshes = await _openPlaylists(tester, size: _wide);
    final button = find.byType(DetailRefreshButton);
    IconButton iconButton() => tester.widget<IconButton>(
      find.descendant(of: button, matching: find.byType(IconButton)),
    );
    expect(
      tester.getSemantics(button),
      isSemantics(isButton: true, tooltip: 'Refresh'),
    );
    final before = refreshes.count;
    final held = refreshes.held = Completer<void>();

    Focus.of(tester.element(find.byIcon(Icons.refresh))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(refreshes.count, before + 1);
    expect(iconButton().onPressed, isNull);
    expect(
      find.byKey(const ValueKey<String>('detail-refresh-running')),
      findsOneWidget,
    );

    held.completeError(StateError('offline'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(tester.takeException(), isNull);
    expect(iconButton().onPressed, isNotNull);
    await tester.pumpAndSettle(const Duration(seconds: 6));
    semantics.dispose();
  }, variant: _desktops);

  // The two ways a person refreshes: the desktop button and the touch pull.
  for (final (way, size, desktop, platform) in [
    ('button', _wide, true, TargetPlatform.linux),
    ('pull', const Size(390, 844), false, TargetPlatform.android),
  ]) {
    Future<void> refresh(WidgetTester tester) async {
      if (desktop) {
        await tester.tap(find.byType(DetailRefreshButton));
      } else {
        await tester.fling(
          find.byType(NavisRefreshIndicator),
          const Offset(0, 400),
          1000,
        );
      }
      // The pull asks only once its indicator has snapped into place.
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
    }

    testWidgets('every failed $way shows one notice', (tester) async {
      final refreshes = await _openPlaylists(
        tester,
        size: size,
        desktop: desktop,
      );
      final notice = find.text(
        lookupAppLocalizations(const Locale('en')).playlistsLoadError,
      );

      for (var attempt = 1; attempt <= 2; attempt++) {
        final held = refreshes.held = Completer<void>();
        await refresh(tester);
        expect(notice, findsNothing, reason: 'attempt $attempt still runs');

        held.completeError(StateError('offline'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(notice, findsOneWidget, reason: 'attempt $attempt failed');

        // An error notice stays until it is closed.
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();
        expect(notice, findsNothing, reason: 'attempt $attempt closed');
        // A rebuild of the page tells nothing again.
        tester.view.physicalSize = Size(size.width - attempt, size.height);
        await tester.pumpAndSettle();
        expect(notice, findsNothing, reason: 'after a rebuild');
      }
    }, variant: TargetPlatformVariant.only(platform));

    testWidgets('the $way reads the stored list again after that failed', (
      tester,
    ) async {
      final refreshes = await _openPlaylists(
        tester,
        size: size,
        desktop: desktop,
        failFirstRead: true,
      );
      final error = find.byKey(
        const ValueKey<String>('library-playlists-load-error'),
      );
      expect(error, findsOneWidget);
      expect(refreshes.reads, 1);
      final asked = refreshes.count;

      await refresh(tester);
      await tester.pumpAndSettle();

      expect(refreshes.reads, 2);
      expect(refreshes.count, asked + 1);
      expect(error, findsNothing);
      expect(find.text('Road Trip'), findsWidgets);
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('a phone keeps pull to refresh and gets no button', (
    tester,
  ) async {
    await _openPlaylists(tester, size: const Size(390, 844), desktop: false);

    expect(find.text('Road Trip'), findsOneWidget);
    expect(find.byType(DetailRefreshButton), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
