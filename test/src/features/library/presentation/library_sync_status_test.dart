import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/app_localizations_en.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/library/presentation/library_sync_status.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/navis_theme.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_theme.dart';

// NT1 PR2 A1: the sync ring, its details sheet and the failed-sync card.

class _FakeSync extends LibrarySyncController {
  _FakeSync(this.initial);
  final LibrarySyncState initial;
  int cancels = 0;
  int syncs = 0;

  @override
  LibrarySyncState build() => initial;

  @override
  void cancelSync() {
    cancels++;
    state = const LibrarySyncState(
      status: LibrarySyncStatus.cancelled,
      stage: LibrarySyncStage.completed,
    );
  }

  @override
  Future<LibrarySyncState> syncNow({bool allowMeteredBroadOverride = false}) {
    syncs++;
    state = _running();
    return Future.value(state);
  }

  void set(LibrarySyncState next) => state = next;
}

LibrarySyncState _running({
  LibrarySyncStage stage = LibrarySyncStage.fetchingArtists,
  bool metadataReady = false,
  bool fastPath = false,
  int? processed,
  int? total,
}) => LibrarySyncState(
  status: LibrarySyncStatus.running,
  stage: stage,
  metadataReady: metadataReady,
  fastPathActive: fastPath,
  processed: processed,
  total: total,
);

LibrarySyncState _hydrating({bool fastPath = false}) => _running(
  stage: LibrarySyncStage.fetchingSongs,
  metadataReady: true,
  fastPath: fastPath,
  processed: 62,
  total: 100,
);

LibrarySyncState _failed({
  int attempt = 1,
  String? category,
  String? message = 'Metadata sync failed.',
}) => LibrarySyncState(
  status: LibrarySyncStatus.failed,
  stage: LibrarySyncStage.completed,
  runAttemptId: attempt,
  completedAt: DateTime(2026, 1, 1, 12, attempt),
  failureCategory: category,
  errorMessage: message,
);

final _l10n = AppLocalizationsEn();
late _FakeSync _fake;

Future<void> _pump(
  WidgetTester tester,
  LibrarySyncState initial,
  Widget body, {
  Size size = const Size(390, 844),
  double textScale = 1,
  bool reduceMotion = false,
  bool desktop = false,
  double bottomInset = 0,
  ThemeData? theme,
}) async {
  setAdaptiveTestViewport(tester, size);
  _fake = _FakeSync(initial);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        librarySyncControllerProvider.overrideWith(() => _fake),
        // Retry also pulls an update check; keep it off the network.
        integrationPolicyProvider.overrideWithValue(
          const IntegrationPolicy.denyAll(),
        ),
      ],
      child: MaterialApp(
        theme: theme ?? testTheme(),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            padding: EdgeInsets.only(bottom: bottomInset),
            textScaler: TextScaler.linear(textScale),
            disableAnimations: reduceMotion,
          ),
          child: AdaptiveContextScope(
            adaptiveContext: resolveAdaptiveContext(
              desktopRuntime: desktop,
              viewportSize: size,
              safePadding: EdgeInsets.zero,
            ),
            child: child!,
          ),
        ),
        home: Scaffold(body: body),
      ),
    ),
  );
}

Widget _ring() =>
    const Align(alignment: Alignment.topLeft, child: LibrarySyncRing());

Finder get _indicator => find.descendant(
  of: find.byType(LibrarySyncRing),
  matching: find.byType(CircularProgressIndicator),
);

Future<void> _openDetails(WidgetTester tester) async {
  await tester.tap(find.byType(LibrarySyncRing));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

Future<void> _set(WidgetTester tester, LibrarySyncState next) async {
  _fake.set(next);
  await tester.pump();
}

void main() {
  group('LibrarySyncRing', () {
    for (final (name, state) in [
      ('idle', const LibrarySyncState.idle()),
      (
        'cancelled',
        const LibrarySyncState(
          status: LibrarySyncStatus.cancelled,
          stage: LibrarySyncStage.completed,
        ),
      ),
      (
        'succeeded',
        const LibrarySyncState(
          status: LibrarySyncStatus.succeeded,
          stage: LibrarySyncStage.completed,
        ),
      ),
      ('silent databaseBusy', _failed(category: 'databaseBusy')),
    ]) {
      testWidgets('is hidden for $name', (tester) async {
        await _pump(tester, state, _ring());
        expect(find.byType(IconButton), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsNothing);
      });
    }

    testWidgets('a stage-running sync spins with no value', (tester) async {
      await _pump(tester, _running(), _ring());
      expect(
        tester.widget<CircularProgressIndicator>(_indicator).value,
        isNull,
      );
      expect(tester.getSize(find.byType(IconButton)), const Size(48, 48));
    });

    testWidgets('durable hydration shows its share', (tester) async {
      await _pump(tester, _hydrating(), _ring());
      expect(
        tester.widget<CircularProgressIndicator>(_indicator).value,
        closeTo(0.62, 0.001),
      );
    });

    testWidgets('the fast path stays indeterminate', (tester) async {
      await _pump(tester, _hydrating(fastPath: true), _ring());
      expect(
        tester.widget<CircularProgressIndicator>(_indicator).value,
        isNull,
      );
    });

    testWidgets('a failure shows the warning icon', (tester) async {
      await _pump(tester, _failed(), _ring());
      expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
      expect(find.byTooltip(_l10n.syncSettingsStatusFailed), findsOneWidget);
    });

    testWidgets('reduce motion swaps the spinner for a static glyph', (
      tester,
    ) async {
      await _pump(tester, _running(), _ring(), reduceMotion: true);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byIcon(Icons.sync_rounded), findsOneWidget);
    });

    testWidgets('the label is the running label, not a live region', (
      tester,
    ) async {
      final state = _running();
      await _pump(tester, state, _ring());
      final label = librarySyncLabel(_l10n, state);
      expect(find.byTooltip(label), findsOneWidget);
      final semantics = tester.getSemantics(find.byType(IconButton));
      expect(semantics.tooltip, label);
      // ignore: deprecated_member_use, tests the old flag API until it is removed
      expect(semantics.hasFlag(SemanticsFlag.isLiveRegion), isFalse);
    });
  });

  group('LibrarySyncDetails', () {
    testWidgets('running shows the label and Cancel cancels', (tester) async {
      final state = _running();
      await _pump(tester, state, _ring());
      await _openDetails(tester);
      expect(find.byType(LibrarySyncDetails), findsOneWidget);
      expect(find.text(_l10n.librarySyncDetailsTitle), findsOneWidget);
      expect(find.text(_l10n.librarySyncStageArtists), findsOneWidget);
      await tester.tap(find.byKey(LibrarySyncDetails.cancelKey));
      expect(_fake.cancels, 1);
    });

    // The test font is wide: this puts two buttons in a row, as the real font
    // does on a phone.
    const sideBySide = 0.6;

    // A double press lands on what took the button's place.
    Future<void> doubleTap(WidgetTester tester, Finder button) async {
      final spot = tester.getCenter(button);
      await tester.tapAt(spot);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.tapAt(spot);
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('a double tap on Retry leaves the new sync running', (
      tester,
    ) async {
      await _pump(tester, _failed(), _ring(), textScale: sideBySide);
      await _openDetails(tester);
      await doubleTap(tester, find.byKey(LibrarySyncDetails.retryKey));
      expect(_fake.syncs, 1);
      expect(_fake.cancels, 0);

      // The same buttons with new numbers do not start the wait again.
      await _set(tester, _hydrating());
      await tester.tap(find.byKey(LibrarySyncDetails.cancelKey));
      expect(_fake.cancels, 1);
    });

    testWidgets('a double tap on Cancel does not open Sync Settings', (
      tester,
    ) async {
      await _pump(tester, _running(), _ring(), textScale: sideBySide);
      await _openDetails(tester);
      // The first press on a freshly opened window works at once.
      await doubleTap(tester, find.byKey(LibrarySyncDetails.cancelKey));
      expect(_fake.cancels, 1);
      expect(tester.takeException(), isNull);
      expect(find.byType(LibrarySyncDetails), findsOneWidget);
    });

    testWidgets('a determinate run shows its percentage', (tester) async {
      await _pump(tester, _hydrating(), _ring());
      await _openDetails(tester);
      expect(find.text('62%'), findsOneWidget);
    });

    testWidgets('failed shows the detail and Retry starts a sync', (
      tester,
    ) async {
      await _pump(tester, _failed(message: 'Server unreachable.'), _ring());
      await _openDetails(tester);
      expect(find.text('Server unreachable.'), findsOneWidget);
      await tester.tap(find.byKey(LibrarySyncDetails.retryKey));
      await tester.pump();
      expect(_fake.syncs, 1);
    });

    testWidgets('failed without a message shows the fallback', (tester) async {
      await _pump(tester, _failed(message: null), _ring());
      await _openDetails(tester);
      expect(find.text(_l10n.librarySyncFailureFallback), findsOneWidget);
    });

    testWidgets('follows the live state and stays open', (tester) async {
      await _pump(tester, _running(), _ring());
      await _openDetails(tester);
      expect(find.byKey(LibrarySyncDetails.cancelKey), findsOneWidget);

      await _set(
        tester,
        const LibrarySyncState(
          status: LibrarySyncStatus.succeeded,
          stage: LibrarySyncStage.completed,
        ),
      );
      expect(find.byType(LibrarySyncDetails), findsOneWidget);
      expect(find.text(_l10n.syncSettingsStatusSucceeded), findsOneWidget);
      expect(find.byKey(LibrarySyncDetails.cancelKey), findsNothing);

      await _set(tester, _running());
      expect(find.byKey(LibrarySyncDetails.cancelKey), findsOneWidget);
    });

    testWidgets('cancelling mid-run leaves a neutral status line', (
      tester,
    ) async {
      await _pump(tester, _running(), _ring());
      await _openDetails(tester);
      await _set(
        tester,
        const LibrarySyncState(
          status: LibrarySyncStatus.cancelled,
          stage: LibrarySyncStage.completed,
        ),
      );
      expect(
        find.descendant(
          of: find.byType(LibrarySyncDetails),
          matching: find.text(_l10n.syncSettingsStatusCancelled),
        ),
        findsOneWidget,
      );
      expect(find.text(_l10n.syncSettingsTitle), findsOneWidget);
    });

    testWidgets('a silent failure never says the last sync succeeded', (
      tester,
    ) async {
      await _pump(tester, _running(), _ring());
      await _openDetails(tester);
      await _set(tester, _failed(category: 'databaseBusy'));
      expect(find.byType(LibrarySyncDetails), findsOneWidget);
      expect(find.text(_l10n.syncSettingsStatusSucceeded), findsNothing);
      expect(find.text(_l10n.syncSettingsStatusFailed), findsNothing);
      expect(find.text(_l10n.syncSettingsStatusDeferred), findsOneWidget);
      expect(find.text(_l10n.syncSettingsTitle), findsOneWidget);
    });

    testWidgets('desktop opens a window-centred popover on the mini fill', (
      tester,
    ) async {
      await _pump(
        tester,
        _failed(),
        _ring(),
        size: const Size(1280, 800),
        desktop: true,
      );
      await tester.tap(find.byType(LibrarySyncRing));
      await tester.pumpAndSettle();
      final popover = find.byKey(
        const ValueKey<String>('desktopAnchoredPopover'),
      );
      expect(tester.getCenter(popover).dx, closeTo(640, 1));
      expect(
        tester.widget<Material>(popover).color,
        miniDockFill(tester.element(find.byType(LibrarySyncDetails))),
      );
    });

    // SY1: the surface keeps one outer size while its content changes.
    final phases = <String, LibrarySyncState>{
      'preparing': _running(stage: LibrarySyncStage.preparing),
      'artists': _running(total: 40, processed: 3),
      'hydrating': _hydrating(),
      'fast path': _hydrating(fastPath: true),
      'failed': _failed(),
      'failed long': _failed(message: 'x' * 400),
      'failed no message': _failed(message: null),
      'succeeded': const LibrarySyncState(
        status: LibrarySyncStatus.succeeded,
        stage: LibrarySyncStage.completed,
      ),
      'cancelled': const LibrarySyncState(
        status: LibrarySyncStatus.cancelled,
        stage: LibrarySyncStage.completed,
      ),
      'idle': const LibrarySyncState(
        status: LibrarySyncStatus.idle,
        stage: LibrarySyncStage.idle,
      ),
    };
    final surfaces = <String, ({Size size, double text, bool desktop})>{
      'phone 390': (size: const Size(390, 844), text: 1, desktop: false),
      'phone 320': (size: const Size(320, 640), text: 1, desktop: false),
      'phone 390 text 2.0': (
        size: const Size(390, 844),
        text: 2,
        desktop: false,
      ),
      'desktop 1280': (size: const Size(1280, 800), text: 1, desktop: true),
    };
    for (final MapEntry(key: name, value: surface) in surfaces.entries) {
      testWidgets('keeps one outer size across every phase ($name)', (
        tester,
      ) async {
        await _pump(
          tester,
          _running(),
          _ring(),
          size: surface.size,
          textScale: surface.text,
          desktop: surface.desktop,
        );
        await tester.tap(find.byType(LibrarySyncRing));
        await tester.pump(const Duration(seconds: 1));
        final shell = surface.desktop
            ? find.byKey(const ValueKey<String>('desktopAnchoredPopover'))
            : find.byType(BottomSheet);
        final opened = tester.getSize(shell);
        for (final MapEntry(key: phase, value: state) in phases.entries) {
          await _set(tester, state);
          await tester.pump(const Duration(seconds: 1));
          expect(
            tester.getSize(shell),
            opened,
            reason: 'the surface resized for "$phase" on $name',
          );
          expect(tester.takeException(), isNull, reason: phase);
        }
      });
    }

    for (final state in [_running(), _failed(message: 'x' * 200)]) {
      testWidgets('fits at text scale 2 on a phone (${state.status.name})', (
        tester,
      ) async {
        await _pump(tester, state, _ring(), textScale: 2);
        await _openDetails(tester);
        expect(find.byType(LibrarySyncDetails), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  // #1846: the window in the new design.
  group('the sync window', () {
    LibrarySyncState songs({
      LibrarySyncMode? mode = LibrarySyncMode.forceFull,
      double? rate = 5,
      int processed = 1240,
      int total = 2000,
      int? pending,
      bool fastPath = false,
    }) => LibrarySyncState(
      status: LibrarySyncStatus.running,
      stage: LibrarySyncStage.fetchingSongs,
      mode: mode,
      metadataReady: true,
      processed: processed,
      total: total,
      pendingHydrationCount: pending,
      hydrationThroughputAlbumsPerSecond: rate,
      fastPathActive: fastPath,
      songIndexEntriesScanned: 1240,
    );

    // The ring shows only while running or failed: open, then move on.
    Future<void> open(WidgetTester tester, LibrarySyncState state) async {
      await _pump(tester, _running(), _ring());
      await _openDetails(tester);
      await _set(tester, state);
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('a full sync lists its steps at song details', (tester) async {
      final semantics = tester.ensureSemantics();
      for (final mode in [
        LibrarySyncMode.forceFull,
        LibrarySyncMode.fullInitial,
      ]) {
        expect(librarySyncShowsSteps(songs(mode: mode)), isTrue);
      }
      await open(tester, songs());
      expect(find.text('About 3 min left'), findsOneWidget);
      expect(find.text('1,240 of 2,000 albums'), findsOneWidget);
      expect(find.text('You can keep this open or close it.'), findsOneWidget);
      for (final (label, state) in [
        ('Artists', 'Done'),
        ('Albums', 'Done'),
        ('Song Details', 'Running'),
        ('Liked Items and Playlists', 'Waiting'),
      ]) {
        expect(
          tester.getSemantics(find.text(label)),
          isSemantics(value: state),
          reason: label,
        );
      }
      semantics.dispose();
    });

    testWidgets('the fast path counts songs and gives no time', (tester) async {
      await open(tester, songs(fastPath: true));
      expect(find.text('1,240 songs found'), findsOneWidget);
      expect(find.textContaining('min left'), findsNothing);
      expect(find.text(_l10n.librarySyncStageSongs), findsOneWidget);
    });

    for (final (name, state) in [
      (
        'a one-playlist refresh',
        songs(mode: LibrarySyncMode.incremental, processed: 0, total: 1),
      ),
      ('a run of unknown mode', songs(mode: null)),
      (
        'an album refresh',
        const LibrarySyncState(
          status: LibrarySyncStatus.running,
          stage: LibrarySyncStage.fetchingAlbums,
          mode: LibrarySyncMode.incremental,
          metadataReady: true,
        ),
      ),
      for (final stage in [
        LibrarySyncStage.fetchingArtists,
        LibrarySyncStage.fetchingAlbums,
      ])
        (
          'a full sync at ${stage.name}',
          LibrarySyncState(
            status: LibrarySyncStatus.running,
            stage: stage,
            mode: LibrarySyncMode.forceFull,
          ),
        ),
    ]) {
      testWidgets('$name has no step list', (tester) async {
        await open(tester, state);
        expect(find.text('Song Details'), findsNothing);
        expect(find.text('Liked Items and Playlists'), findsNothing);
      });
    }

    test('time left is never zero, negative or endless', () {
      for (final state in [
        songs(rate: null),
        songs(rate: 0),
        songs(rate: -1),
        songs(rate: double.infinity),
        songs(rate: double.nan),
        songs(rate: 5e-324),
        songs(processed: 2000),
        songs(processed: 2001),
        songs(pending: 0),
        songs(fastPath: true),
      ]) {
        expect(librarySyncMinutesLeft(state), isNull);
      }
      expect(librarySyncMinutesLeft(songs(processed: 1999)), 1);
      // Albums the run gave up on are not left to do.
      expect(librarySyncMinutesLeft(songs(pending: 300)), 1);
      expect(_l10n.librarySyncMinutesLeft(1500), 'About 1,500 min left');
    });

    const done = LibrarySyncState(
      status: LibrarySyncStatus.succeeded,
      stage: LibrarySyncStage.completed,
    );

    testWidgets('finished says the library is up to date', (tester) async {
      await open(tester, done);
      expect(find.text('Last sync succeeded'), findsOneWidget);
      expect(find.text('Your library is up to date.'), findsOneWidget);
    });

    // A check on mobile data succeeds while its changes still wait.
    for (final (name, state, line) in [
      (
        'changes wait',
        done.copyWith(
          updatesAvailable: true,
          freshness: LibrarySyncFreshness.verificationPending,
        ),
        _l10n.syncSettingsUpdatesAvailable,
      ),
      (
        'a repair is recommended',
        done.copyWith(freshness: LibrarySyncFreshness.repairRecommended),
        null,
      ),
      (
        'the server is scanning',
        done.copyWith(updatesAvailable: true, scanDeferred: true),
        null,
      ),
    ]) {
      testWidgets('finished never claims up to date while $name', (
        tester,
      ) async {
        await open(tester, state);
        expect(find.text('Last sync succeeded'), findsOneWidget);
        expect(find.text('Your library is up to date.'), findsNothing);
        if (line != null) expect(find.text(line), findsOneWidget);
      });
    }

    for (final (total, rate, line) in [
      (3540, 1.0, 'About 59 min left'),
      (3600, 1.0, 'About 1 hr left'),
      (3601, 1.0, 'About 2 hr left'),
      (760, .02, 'About 11 hr left'),
    ]) {
      testWidgets('time left reads $line', (tester) async {
        await open(tester, songs(processed: 0, total: total, rate: rate));
        expect(find.text(line), findsOneWidget);
      });
    }

    testWidgets('one album is not plural', (tester) async {
      await open(tester, songs(processed: 0, total: 1));
      expect(find.text('0 of 1 album'), findsOneWidget);
    });

    testWidgets('failed gives the reason and the downloads note', (
      tester,
    ) async {
      await open(tester, _failed());
      expect(find.text('Last sync failed'), findsOneWidget);
      expect(find.text('Metadata sync failed.'), findsOneWidget);
      expect(find.text('Your downloads still play.'), findsOneWidget);
    });

    testWidgets('the title keeps its place when a run ends', (tester) async {
      await open(tester, songs());
      final box = tester.getRect(find.byType(LibrarySyncDetails));
      for (final (title, state) in [
        (_l10n.librarySyncDetailsTitle, songs()),
        (_l10n.syncSettingsStatusFailed, _failed()),
        (_l10n.syncSettingsStatusSucceeded, done),
      ]) {
        await _set(tester, state);
        await tester.pump(const Duration(seconds: 1));
        expect(
          tester.getTopLeft(find.text(title)).dx,
          closeTo(box.left + 24 + 56 + 16, .5),
          reason: title,
        );
      }
    });

    final states = <String, LibrarySyncState>{
      'steps': songs(),
      'artists': _running(),
      'finished': done,
      'failed': _failed(),
      'cancelled': const LibrarySyncState(
        status: LibrarySyncStatus.cancelled,
        stage: LibrarySyncStage.completed,
      ),
    };
    for (final (name, size, text, desktop) in [
      ('phone 390', const Size(390, 844), 1.0, false),
      ('phone 320', const Size(320, 640), 1.0, false),
      ('phone 320 text 2', const Size(320, 640), 2.0, false),
      ('popover', const Size(1280, 800), 1.0, true),
      ('popover text 2', const Size(1280, 800), 2.0, true),
    ]) {
      testWidgets('keeps both edges in every state ($name)', (tester) async {
        await _pump(
          tester,
          _running(),
          _ring(),
          size: size,
          textScale: text,
          desktop: desktop,
        );
        await _openDetails(tester);
        for (final MapEntry(key: phase, value: state) in states.entries) {
          await _set(tester, state);
          await tester.pump(const Duration(seconds: 1));
          expect(tester.takeException(), isNull, reason: phase);
          final box = tester.getRect(find.byType(LibrarySyncDetails));
          final inside = find.descendant(
            of: find.byType(LibrarySyncDetails),
            matching: find.byWidgetPredicate(
              (w) => w is Text || w is FilledButton,
            ),
          );
          for (final element in inside.evaluate()) {
            final rect = tester.getRect(find.byWidget(element.widget));
            expect(rect.left, greaterThanOrEqualTo(box.left + 24 - .5));
            expect(rect.right, lessThanOrEqualTo(box.right - 24 + .5));
          }
          final buttons = find.byType(FilledButton);
          final rects = [
            for (var i = 0; i < buttons.evaluate().length; i++)
              tester.getRect(buttons.at(i)),
          ];
          for (final rect in rects) {
            expect(rect.height, greaterThanOrEqualTo(48), reason: phase);
            expect(rect.width, closeTo(rects.first.width, .5), reason: phase);
          }
          expect(rects.first.left, closeTo(box.left + 24, .5), reason: phase);
          expect(rects.last.right, closeTo(box.right - 24, .5), reason: phase);
          final header = find.byKey(LibrarySyncDetails.headerKey);
          expect(tester.getRect(header).left, closeTo(box.left + 24, .5));
          expect(tester.getRect(header).right, closeTo(box.right - 24, .5));
          if (state.status == LibrarySyncStatus.cancelled) {
            expect(
              tester
                  .getTopLeft(find.text(_l10n.syncSettingsStatusCancelled))
                  .dx,
              closeTo(box.left + 24, .5),
            );
          }
        }
      });
    }

    for (final (name, size, desktop, inset) in [
      ('phone 390', const Size(390, 844), false, 0.0),
      ('phone 390 with a home bar', const Size(390, 844), false, 34.0),
      ('popover', const Size(1280, 800), true, 0.0),
    ]) {
      testWidgets('the steps fit without scrolling ($name)', (tester) async {
        // The built-in test font is far wider than Inter.
        final inter = FontLoader(navisFontFamily)
          ..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'));
        await inter.load();
        await _pump(
          tester,
          songs(),
          _ring(),
          theme: buildDarkTheme(Colors.deepPurple),
          size: size,
          desktop: desktop,
          bottomInset: inset,
        );
        await _openDetails(tester);
        final scroll = tester.state<ScrollableState>(
          find.descendant(
            of: find.byType(LibrarySyncDetails),
            matching: find.byType(Scrollable),
          ),
        );
        expect(scroll.position.maxScrollExtent, 0);
      });
    }
  });

  group('LibrarySyncFailedCard', () {
    Widget cards() => const Column(
      children: [LibrarySyncFailedCard(), LibrarySyncFailedCard()],
    );

    testWidgets('shows a failure with Retry', (tester) async {
      await _pump(tester, _failed(), const LibrarySyncFailedCard());
      expect(find.byKey(LibrarySyncFailedCard.bannerKey), findsOneWidget);
      expect(find.text(_l10n.syncSettingsStatusFailed), findsOneWidget);
      expect(find.text('Metadata sync failed.'), findsOneWidget);
      await tester.tap(find.byKey(LibrarySyncFailedCard.retryKey));
      await tester.pump();
      expect(_fake.syncs, 1);
    });

    testWidgets('dismiss hides every mounted card until a new failure', (
      tester,
    ) async {
      await _pump(tester, _failed(), cards());
      expect(find.byKey(LibrarySyncFailedCard.bannerKey), findsNWidgets(2));
      await tester.tap(find.byKey(LibrarySyncFailedCard.dismissKey).first);
      await tester.pump();
      expect(find.byKey(LibrarySyncFailedCard.bannerKey), findsNothing);

      await _set(tester, _failed(attempt: 2));
      expect(find.byKey(LibrarySyncFailedCard.bannerKey), findsNWidgets(2));
    });

    testWidgets('a silent failure shows nothing', (tester) async {
      await _pump(
        tester,
        _failed(category: 'databaseBusy'),
        const LibrarySyncFailedCard(),
      );
      expect(find.byKey(LibrarySyncFailedCard.bannerKey), findsNothing);
    });

    testWidgets('a long failure fits at text scale 2 on a phone', (
      tester,
    ) async {
      await _pump(
        tester,
        _failed(message: 'Could not reach the server. ' * 8),
        const LibrarySyncFailedCard(),
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
      final card = tester.getRect(find.byType(MiniDockCard));
      expect(card.height, greaterThanOrEqualTo(56));
      expect(card.left, 12);
    });
  });
}
