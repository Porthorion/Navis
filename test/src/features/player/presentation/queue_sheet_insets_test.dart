// Q1: on a portrait phone the queue's Shuffle / Save as Playlist / Clear sit in
// a labelled bottom bar that clears the system gesture area. Other hosts keep
// the header actions. The real shell overlay is covered in
// test/src/routing/app_shell_navigation_b_desktop_player_mini_rails_test.dart ('phone queue bar (Q1)').
import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/queue_shuffle_controls.dart';
import 'package:navis/src/features/player/presentation/queue_sheet.dart';
import 'package:navis/src/features/player/presentation/queue_up_next_list.dart';
import 'package:navis/src/features/player/presentation/queue_track_row.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';

class _QueueStub extends QueueController {
  new(this.ids);
  final List<String> ids;
  @override
  List<String> build() => ids;
}

const _barKey = ValueKey<String>('queueBottomBar');
const _saveKey = ValueKey<String>('queueBarSave');
const _clearKey = ValueKey<String>('queueBarClear');

PlaybackSnapshot _snapshot(int count, {RadioStationMetadata? radio}) {
  final ids = <String>[for (var i = 1; i <= count; i++) 'song-$i'];
  return PlaybackSnapshot(
    queueSongIds: ids,
    currentSongId: ids.isEmpty ? null : ids.first,
    currentIndex: ids.isEmpty ? null : 0,
    playing: false,
    processingState: AudioProcessingState.ready,
    position: Duration.zero,
    duration: Duration.zero,
    bufferedPosition: Duration.zero,
    shuffleMode: AudioServiceShuffleMode.none,
    repeatMode: AudioServiceRepeatMode.none,
    radioStation: radio,
  );
}

/// Pumps a [QueueSheet] the way the shell overlay hosts it: bottom-aligned,
/// full width, in a window with the given system insets.
Future<ScrollController> _pump(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  double viewPaddingBottom = 0,
  double gestureBottom = 0,
  double keyboard = 0,
  double? textScale,
  bool desktopRuntime = false,
  bool embedded = false,
  PlaybackSnapshot? snapshot,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.viewPadding = FakeViewPadding(bottom: viewPaddingBottom);
  // The keyboard zeroes `padding.bottom` but never `viewPadding.bottom`.
  tester.view.padding = FakeViewPadding(
    bottom: keyboard > 0 ? 0 : viewPaddingBottom,
  );
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
  tester.view.systemGestureInsets = FakeViewPadding(bottom: gestureBottom);
  if (textScale != null) {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
  }
  debugDesktopRuntimeOverride = desktopRuntime;
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    debugDesktopRuntimeOverride = null;
  });
  final snap = snapshot ?? _snapshot(30);
  final controller = ScrollController();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        playerStateProvider.overrideWithValue(snap),
        appSettingsProvider.overrideWithValue(
          const AsyncData(AppSettingsModel.defaults()),
        ),
        queueProvider.overrideWith(() => _QueueStub(snap.queueSongIds)),
        songByIdProvider.overrideWith(
          (ref, id) => Stream.value(
            SongsTableData(
              isProvisional: false,
              isExternal: false,
              id: id,
              title: 'Track $id',
              albumId: 'album',
              artistName: 'Artist',
              albumName: 'Album',
              duration: 180,
            ),
          ),
        ),
      ],
      child: MaterialApp(
        // Tests render in Ahem (1 em per glyph), about twice as wide as the
        // real font; a small label size keeps the bar's fit check realistic.
        theme: ThemeData(
          textTheme: const TextTheme(labelLarge: TextStyle(fontSize: 6)),
        ),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Align(
          alignment: Alignment.bottomCenter,
          child: FractionallySizedBox(
            heightFactor: 0.95,
            widthFactor: 1,
            child: QueueSheet(
              scrollController: controller,
              embeddedMode: embedded,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  return controller;
}

Finder _inBar(Finder finder) =>
    find.descendant(of: find.byKey(_barKey), matching: finder);

/// The list's bottom padding: the phone path is the F2 list, every other host
/// the old reorderable list.
double _listPadding(WidgetTester tester) =>
    find.byType(QueueUpNextList).evaluate().isNotEmpty
    ? tester.widget<QueueUpNextList>(find.byType(QueueUpNextList)).bottomPadding
    : tester
          .widget<ReorderableListView>(find.byType(ReorderableListView))
          .padding!
          .resolve(TextDirection.ltr)
          .bottom;

bool _enabled(WidgetTester tester, Key key) {
  final button = tester.widget(find.byKey(key));
  return button is IconButton
      ? button.onPressed != null
      : (button as ButtonStyleButton).onPressed != null;
}

void main() {
  group('phone portrait', () {
    testWidgets(
      'Android: the bar buttons sit above the gesture inset and 12 dp more',
      (tester) async {
        final controller = await _pump(
          tester,
          viewPaddingBottom: 24,
          gestureBottom: 32,
        );
        final bar = tester.getRect(find.byKey(_barKey));
        expect(bar.bottom, 844, reason: 'the bar runs under the gesture bar');
        expect(bar.height, greaterThanOrEqualTo(56 + 12 + 32));
        for (final key in const [_saveKey, _clearKey]) {
          expect(
            tester.getRect(find.byKey(key)).bottom,
            lessThanOrEqualTo(844 - 32 - 12),
            reason: '$key',
          );
        }
        expect(find.byKey(QueueShuffleToggle.toggleKey), findsOneWidget);
        expect(
          tester.getRect(find.byKey(QueueShuffleToggle.toggleKey)).bottom,
          lessThanOrEqualTo(844 - 32 - 12),
        );
        // The header keeps pill, close and title only.
        expect(find.byIcon(Icons.playlist_add), findsOneWidget);
        expect(_inBar(find.byIcon(Icons.playlist_add)), findsOneWidget);
        expect(find.byIcon(Icons.clear_all), findsOneWidget);
        expect(_inBar(find.byIcon(Icons.clear_all)), findsOneWidget);
        expect(find.byKey(QueueShuffleToggle.toggleKey), findsOneWidget);
        expect(
          _inBar(find.byKey(QueueShuffleToggle.toggleKey)),
          findsOneWidget,
        );

        // The list ends above the bar: the last row scrolls fully clear of it.
        // The extent is estimated until the rows are laid out: jump twice.
        for (var i = 0; i < 3; i++) {
          controller.jumpTo(controller.position.maxScrollExtent);
          await tester.pumpAndSettle();
        }
        final list = tester.getRect(find.byType(CustomScrollView));
        expect(list.bottom, lessThanOrEqualTo(bar.top));
        final last = tester.getRect(find.byType(QueueTrackRow).last);
        expect(last.bottom, lessThanOrEqualTo(bar.top));
        expect(_listPadding(tester), 8);
        // Labelled at 1.0x text.
        expect(_inBar(find.text('Clear')), findsOneWidget);
        expect(_inBar(find.text('Save as Playlist')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('three-button navigation: viewPadding 48, gesture 0', (
      tester,
    ) async {
      await _pump(tester, viewPaddingBottom: 48);
      expect(
        tester.getRect(find.byKey(_clearKey)).bottom,
        lessThanOrEqualTo(844 - 48 - 12),
      );
    });

    testWidgets('Android with no reported inset keeps the 24 dp floor', (
      tester,
    ) async {
      await _pump(tester);
      expect(
        tester.getRect(find.byKey(_clearKey)).bottom,
        lessThanOrEqualTo(844 - 24 - 12),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('iOS: viewPadding 34, no floor', (tester) async {
      await _pump(tester, viewPaddingBottom: 34);
      final clear = tester.getRect(find.byKey(_clearKey));
      expect(clear.bottom, lessThanOrEqualTo(844 - 34 - 12));
      expect(clear.bottom, greaterThan(844 - 34 - 12 - 20));
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('the keyboard does not move the bar', (tester) async {
      await _pump(tester, viewPaddingBottom: 34);
      final before = tester.getRect(find.byKey(_clearKey));
      await _pump(tester, viewPaddingBottom: 34, keyboard: 300);
      final after = tester.getRect(find.byKey(_clearKey));
      expect(after, before);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('text scale 2.0: no overflow, controls stay labelled', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, viewPaddingBottom: 24, textScale: 2);
      expect(tester.takeException(), isNull);
      for (final (key, label) in [
        (QueueShuffleToggle.toggleKey, 'Shuffle'),
        (_saveKey, 'Save as Playlist'),
        (_clearKey, 'Clear'),
      ]) {
        final data = tester.getSemantics(find.byKey(key)).getSemanticsData();
        expect(
          '${data.label}|${data.tooltip}',
          contains(label),
          reason: '$key',
        );
      }
      // Still above the inset at the largest scale.
      expect(
        tester.getRect(find.byKey(_clearKey)).bottom,
        lessThanOrEqualTo(844 - 24 - 12),
      );
      expect(
        tester.getSemantics(find.byKey(_clearKey)).flagsCollection.isButton,
        isTrue,
      );
      semantics.dispose();
    });

    testWidgets('empty queue: Save and Clear disabled, Shuffle hidden', (
      tester,
    ) async {
      await _pump(tester, snapshot: _snapshot(0));
      expect(find.byKey(QueueShuffleToggle.toggleKey), findsNothing);
      expect(_enabled(tester, _saveKey), isFalse);
      expect(_enabled(tester, _clearKey), isFalse);
      // Save sits left, Clear right.
      expect(
        tester.getRect(find.byKey(_saveKey)).left,
        lessThan(tester.getRect(find.byKey(_clearKey)).left),
      );
    });

    testWidgets('radio: Save and Clear disabled, Shuffle hidden', (
      tester,
    ) async {
      await _pump(
        tester,
        snapshot: _snapshot(
          0,
          radio: const RadioStationMetadata(
            stationId: 'radio-1',
            stationName: 'Test Radio',
            streamUrl: 'https://example.com/radio',
          ),
        ),
      );
      expect(find.byKey(QueueShuffleToggle.toggleKey), findsNothing);
      expect(_enabled(tester, _saveKey), isFalse);
      expect(_enabled(tester, _clearKey), isFalse);
    });
  });

  group('other hosts keep the header actions', () {
    testWidgets(
      'tablet 1280x800 touch: header actions, list pad includes inset',
      (tester) async {
        await _pump(tester, size: const Size(1280, 800), viewPaddingBottom: 30);
        expect(find.byKey(_barKey), findsNothing);
        expect(find.byIcon(Icons.playlist_add), findsOneWidget);
        expect(find.byIcon(Icons.clear_all), findsOneWidget);
        expect(find.byKey(QueueShuffleToggle.toggleKey), findsOneWidget);
        expect(_listPadding(tester), 80 + 30);
      },
    );

    testWidgets('desktop 1280x800: header actions, list padding stays 80', (
      tester,
    ) async {
      await _pump(
        tester,
        size: const Size(1280, 800),
        viewPaddingBottom: 30,
        desktopRuntime: true,
      );
      expect(find.byKey(_barKey), findsNothing);
      expect(find.byIcon(Icons.playlist_add), findsOneWidget);
      expect(_listPadding(tester), 80);
    });

    for (final embedded in const [true, false]) {
      testWidgets('phone landscape 844x390 (embedded: $embedded): header '
          'actions, no bar, no overflow', (tester) async {
        await _pump(
          tester,
          size: const Size(844, 390),
          viewPaddingBottom: 24,
          embedded: embedded,
        );
        expect(find.byKey(_barKey), findsNothing);
        expect(find.byIcon(Icons.playlist_add), findsOneWidget);
        expect(find.byIcon(Icons.clear_all), findsOneWidget);
        if (embedded) expect(_listPadding(tester), 80);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('embedded panel on a portrait phone keeps the header actions', (
      tester,
    ) async {
      await _pump(tester, viewPaddingBottom: 24, embedded: true);
      expect(find.byKey(_barKey), findsNothing);
      expect(find.byIcon(Icons.playlist_add), findsOneWidget);
      expect(_listPadding(tester), 80);
    });
  });
}
