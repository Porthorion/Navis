import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/daos/play_queue_dao.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart' as schema;
import 'package:navis/src/features/settings/data/settings_repository.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/routing/desktop_window_controller.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import '../../helpers/damaged_database_fakes.dart';
import '../features/player/data/navis_audio_handler_navigation_harness.dart';

/// Settings that cannot be read: the database is proven damaged.
class _DamagedSettingsRepository implements SettingsRepository {
  new([this.error]);

  final Object? error;

  @override
  Future<AppSettingsModel> getSettings() => Future.error(
    error ?? DatabaseDamagedException(DamagedDatabaseFake.testDamage()),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeWindowManagerAdapter implements WindowManagerAdapter {
  new({required this.bounds, this.maximized = false});
  Rect bounds;
  bool maximized;
  Size minimumSize = Size.zero;
  Size maximumSize = const Size(-1, -1);
  double aspectRatio = 0;
  bool resizable = true;
  bool alwaysOnTop = false;
  bool preventClose = false;
  int closeCalls = 0;
  bool shown = false;
  int hideCalls = 0;
  int hidesDone = 0;
  final events = <String>[];
  bool fullScreen = false;
  Rect? fullScreenBounds;
  Rect? windowedBounds;
  Exception? hideError;
  Exception? fullScreenError;
  bool emitsLeaveEvent = true;
  Future<void> Function()? onHide;
  int unmaximizeCalls = 0;
  WindowListener? listener;
  final Completer<void> _closed = Completer<void>();

  @override
  void addListener(WindowListener listener) {
    this.listener = listener;
  }

  @override
  Future<void> center() async {}

  @override
  Future<void> close() async {
    closeCalls++;
    if (!_closed.isCompleted) {
      _closed.complete();
    }
  }

  Future<void> get closed => _closed.future;

  @override
  Future<void> hide() async {
    events.add('hide');
    hideCalls++;
    try {
      await onHide?.call();
      final error = hideError;
      if (error != null) throw error;
    } finally {
      hidesDone++;
    }
  }

  @override
  Future<bool> isFullScreen() async {
    final error = fullScreenError;
    if (error != null) throw error;
    return fullScreen;
  }

  @override
  Future<void> setFullScreen(bool isFullScreen) async {
    events.add('setFullScreen($isFullScreen)');
    if (isFullScreen || !emitsLeaveEvent) return;
    // The real exit animates; the event arrives after the bounds settle.
    Future<void>.delayed(const Duration(milliseconds: 20), () {
      fullScreen = false;
      bounds = windowedBounds ?? bounds;
      events.add('leaveFullScreen');
      listener?.onWindowLeaveFullScreen();
    });
  }

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<Rect> getBounds() async {
    events.add('getBounds');
    return bounds;
  }

  @override
  Future<bool> isMaximized() async => maximized;

  @override
  Future<void> maximize() async {
    maximized = true;
  }

  @override
  Future<void> focus() async {}

  @override
  Future<void> setAspectRatio(double aspectRatio) async {
    this.aspectRatio = aspectRatio;
  }

  @override
  Future<void> setAlwaysOnTop(bool alwaysOnTop) async {
    this.alwaysOnTop = alwaysOnTop;
  }

  @override
  Future<void> setPreventClose(bool preventClose) async {
    this.preventClose = preventClose;
  }

  @override
  Future<void> setBounds(Rect bounds) async {
    this.bounds = bounds;
  }

  @override
  Future<void> setMaximumSize(Size size) async {
    maximumSize = size;
  }

  @override
  Future<void> setMinimumSize(Size size) async {
    minimumSize = size;
  }

  @override
  Future<void> setResizable(bool resizable) async {
    this.resizable = resizable;
  }

  @override
  Future<void> show() async => shown = true;

  @override
  Future<void> unmaximize() async {
    unmaximizeCalls++;
    maximized = false;
  }

  @override
  Future<void> waitUntilReadyToShow(
    WindowOptions options,
    Future<void> Function() callback,
  ) async {
    await callback();
  }

  @override
  void removeListener(WindowListener listener) {
    if (this.listener == listener) {
      this.listener = null;
    }
  }
}

/// Row saves run [gate] first.
class _UnreliableQueueDao extends PlayQueueDao {
  new(super.attachedDatabase);
  Future<void> Function()? gate;

  @override
  Future<void> savePlaybackState({
    int? currentIndex,
    schema.ShuffleMode shuffleMode = schema.ShuffleMode.off,
    schema.RepeatMode repeatMode = schema.RepeatMode.off,
    int positionMs = 0,
  }) async {
    await gate?.call();
    await super.savePlaybackState(
      currentIndex: currentIndex,
      shuffleMode: shuffleMode,
      repeatMode: repeatMode,
      positionMs: positionMs,
    );
  }
}

class _FakeScreenRetrieverAdapter implements ScreenRetrieverAdapter {
  new(this.displays);

  List<Display> displays;
  ScreenListener? listener;

  @override
  void addListener(ScreenListener listener) {
    this.listener = listener;
  }

  @override
  Future<List<Display>> getAllDisplays() async => displays;

  @override
  void removeListener(ScreenListener listener) {
    if (this.listener == listener) this.listener = null;
  }

  void emit(String eventName) => listener?.onScreenEvent(eventName);
}

void main() {
  test('platformMaximumSize keeps macOS zoom from collapsing the window', () {
    const unbounded = Size(-1, -1);
    expect(platformMaximumSize(unbounded, isMacOS: false), unbounded);
    expect(
      platformMaximumSize(unbounded, isMacOS: true),
      const Size(100000, 100000),
    );
    expect(
      platformMaximumSize(const Size(800, -1), isMacOS: true),
      const Size(800, 100000),
    );
  });

  group('DesktopWindowController', () {
    late NavisDatabase database;
    late SettingsRepository repository;
    late Directory tempDir;
    late File stateFile;

    setUp(() async {
      database = NavisDatabase(NativeDatabase.memory());
      repository = SettingsRepository(database.appSettingsDao);
      tempDir = await Directory.systemTemp.createTemp('navis-mini-window-test');
      stateFile = File('${tempDir.path}/window_state.json');
    });

    tearDown(() async {
      await database.close();
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'entering Mini Player snapshots Desktop bounds and persists mode',
      () async {
        final adapter = _FakeWindowManagerAdapter(
          bounds: const Rect.fromLTWH(40, 50, 1366, 900),
        );
        final controller = DesktopWindowController(
          desktopRuntime: true,
          stateFile: stateFile,
          settingsRepository: repository,
          adapter: adapter,
        );

        await controller.initialize();
        adapter.bounds = const Rect.fromLTWH(40, 50, 1366, 900);
        await controller.setMiniPlayerMode(true);

        expect(controller.mode, DesktopWindowMode.miniPlayer);
        expect(adapter.minimumSize, kDesktopMiniPlayerMinimumSize);
        expect(adapter.maximumSize, const Size(-1, -1));
        expect(adapter.aspectRatio, 0);
        expect(adapter.bounds.size, DesktopWindowController.miniDefaultSize);

        final persisted = DesktopWindowStateRecord.fromJson(
          await _readJson(stateFile),
        );
        expect(persisted.activeMode, DesktopWindowMode.miniPlayer);
        expect(persisted.normalBounds?.bounds.size, const Size(1366, 900));

        expect(persisted.version, DesktopWindowStateRecord.currentVersion);
      },
    );

    test(
      'a damaged database does not cost the window its controller',
      () async {
        final adapter = _FakeWindowManagerAdapter(
          bounds: const Rect.fromLTWH(40, 50, 1366, 900),
        );
        final controller = DesktopWindowController(
          desktopRuntime: true,
          stateFile: stateFile,
          settingsRepository: _DamagedSettingsRepository(),
          adapter: adapter,
        );

        await controller.initialize();

        expect(controller.mode, DesktopWindowMode.desktop);
        expect(adapter.shown, isTrue);
      },
    );

    test(
      'a raw settings read error does not cost the window its controller',
      () async {
        final adapter = _FakeWindowManagerAdapter(
          bounds: const Rect.fromLTWH(40, 50, 1366, 900),
        );
        final controller = DesktopWindowController(
          desktopRuntime: true,
          stateFile: stateFile,
          settingsRepository: _DamagedSettingsRepository(StateError('sqlite')),
          adapter: adapter,
        );

        await controller.initialize();

        expect(controller.mode, DesktopWindowMode.desktop);
        expect(adapter.shown, isTrue);
      },
    );

    test('exiting Mini Player restores maximized Desktop state', () async {
      final adapter = _FakeWindowManagerAdapter(
        bounds: const Rect.fromLTWH(40, 50, 1366, 900),
        maximized: true,
      );
      final controller = DesktopWindowController(
        desktopRuntime: true,
        stateFile: stateFile,
        settingsRepository: repository,
        adapter: adapter,
      );

      await controller.initialize();
      adapter.bounds = const Rect.fromLTWH(20, 20, 1280, 820);
      await controller.setMiniPlayerMode(true);

      adapter.bounds = const Rect.fromLTWH(80, 90, 920, 412);
      await controller.setMiniPlayerMode(false);

      expect(controller.mode, DesktopWindowMode.desktop);
      expect(adapter.maximized, isTrue);
      expect(adapter.minimumSize, DesktopWindowController.normalMinSize);
      expect(adapter.maximumSize, const Size(-1, -1));
      expect(adapter.aspectRatio, 0);

      expect(adapter.alwaysOnTop, isFalse);
    });

    test('Mini Player persists position with canonical default size', () async {
      final adapter = _FakeWindowManagerAdapter(
        bounds: const Rect.fromLTWH(20, 20, 1280, 820),
      );
      final controller = DesktopWindowController(
        desktopRuntime: true,
        stateFile: stateFile,
        settingsRepository: repository,
        adapter: adapter,
      );

      await controller.initialize();
      adapter.bounds = const Rect.fromLTWH(20, 20, 1280, 820);
      await controller.setMiniPlayerMode(true);
      adapter.bounds = const Rect.fromLTWH(100, 120, 700, 400);
      controller.onWindowResized();
      await Future<void>.delayed(const Duration(milliseconds: 520));

      final persisted = DesktopWindowStateRecord.fromJson(
        await _readJson(stateFile),
      );
      expect(persisted.normalBounds?.bounds.size, const Size(1280, 820));
      expect(persisted.miniBounds, isNotNull);
      expect(persisted.miniBounds!.bounds.topLeft, const Offset(100, 120));
      expect(
        persisted.miniBounds!.bounds.size,
        DesktopWindowController.miniDefaultSize,
      );
    });

    test(
      'startup restores the last Desktop bounds after closing in Mini Player',
      () async {
        final firstAdapter = _FakeWindowManagerAdapter(
          bounds: const Rect.fromLTWH(70, 90, 1440, 880),
        );
        final firstController = DesktopWindowController(
          desktopRuntime: true,
          stateFile: stateFile,
          settingsRepository: repository,
          adapter: firstAdapter,
        );
        await firstController.initialize();
        expect(firstController.restorationSource, 'fallback');
        expect(firstController.stateRecordVersion, 3);
        expect(firstController.lastPersistenceCompleted, isTrue);
        await firstController.setBoundsForDiagnostics(
          const Rect.fromLTWH(70, 90, 1440, 880),
        );
        await firstController.setMiniPlayerMode(true);
        firstAdapter.bounds = const Rect.fromLTWH(120, 150, 700, 400);
        firstController.onWindowClose();
        await firstAdapter.closed;
        expect(firstAdapter.closeCalls, 1);
        expect(firstAdapter.preventClose, isFalse);

        final restartedAdapter = _FakeWindowManagerAdapter(
          bounds: const Rect.fromLTWH(120, 150, 700, 400),
        );
        final restartedController = DesktopWindowController(
          desktopRuntime: true,
          stateFile: stateFile,
          settingsRepository: repository,
          adapter: restartedAdapter,
        );
        await restartedController.initialize();

        expect(restartedController.mode, DesktopWindowMode.desktop);
        expect(restartedController.restorationSource, 'saved');
        expect(restartedController.stateRecordVersion, 3);
        expect(restartedController.lastPersistenceCompleted, isTrue);
        expect(restartedAdapter.bounds, const Rect.fromLTWH(70, 90, 1440, 880));
        expect(restartedAdapter.alwaysOnTop, isFalse);
      },
    );

    group('close', () {
      // Persisting does real file I/O, which an event-queue pump does not await.
      Future<void> settle() =>
          Future<void>.delayed(const Duration(milliseconds: 150));

      // Persisting comes before the hide, so on a slow runner wait for the
      // hide to finish instead of a fixed delay.
      Future<void> untilHidden(
        _FakeWindowManagerAdapter adapter,
        int calls,
      ) async {
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (adapter.hidesDone < calls && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        // Let the controller finish its own close bookkeeping after the hide.
        await Future<void>.delayed(Duration.zero);
      }

      Future<(_FakeWindowManagerAdapter, DesktopWindowController)> start({
        required bool hideOnClose,
        Duration fullScreenExitTimeout = const Duration(seconds: 3),
      }) async {
        final adapter = _FakeWindowManagerAdapter(
          bounds: const Rect.fromLTWH(70, 90, 1440, 880),
        );
        final controller = DesktopWindowController(
          desktopRuntime: true,
          stateFile: stateFile,
          settingsRepository: repository,
          adapter: adapter,
          hideOnClose: hideOnClose,
          fullScreenExitTimeout: fullScreenExitTimeout,
        );
        await controller.initialize();
        return (adapter, controller);
      }

      test(
        'on macOS hides the window, keeps it closable, and persists',
        () async {
          final (adapter, controller) = await start(hideOnClose: true);
          adapter.bounds = const Rect.fromLTWH(100, 120, 1300, 800);

          controller.onWindowClose();
          await untilHidden(adapter, 1);
          controller.onWindowClose();
          await untilHidden(adapter, 2);

          expect(adapter.hideCalls, 2);
          expect(adapter.closeCalls, 0);
          expect(adapter.preventClose, isTrue);
          final persisted = jsonDecode(
            await stateFile.readAsString(),
          ) as Map<String, dynamic>;
          expect((persisted['normalBounds'] as Map)['x'], 100);
        },
      );

      test('on macOS persists before it hides', () async {
        final (adapter, controller) = await start(hideOnClose: true);
        adapter.bounds = const Rect.fromLTWH(100, 120, 1300, 800);
        Object? persistedAtHide;
        adapter.onHide = () async {
          persistedAtHide = (jsonDecode(
            await stateFile.readAsString(),
          ) as Map<String, dynamic>)['normalBounds'];
        };
        adapter.events.clear();

        controller.onWindowClose();
        await untilHidden(adapter, 1);

        expect(adapter.events.last, 'hide');
        expect(adapter.events, contains('getBounds'));
        expect((persistedAtHide! as Map)['x'], 100);
      });

      test(
        'on macOS leaves full screen before persisting and hiding',
        () async {
          final (adapter, controller) = await start(hideOnClose: true);
          adapter
            ..windowedBounds = const Rect.fromLTWH(100, 120, 1300, 800)
            ..bounds = const Rect.fromLTWH(0, 0, 1440, 900)
            ..fullScreen = true
            ..events.clear();

          controller.onWindowClose();
          controller.onWindowClose(); // the same close, not a second exit
          await untilHidden(adapter, 1);
          await settle(); // a duplicate close would hide again by now

          expect(
            adapter.events.where((e) => e == 'setFullScreen(false)'),
            hasLength(1),
          );
          expect(
            adapter.events.indexOf('leaveFullScreen'),
            lessThan(adapter.events.indexOf('getBounds')),
          );
          expect(adapter.events.last, 'hide');
          expect(adapter.hideCalls, 1);
          final persisted = jsonDecode(
            await stateFile.readAsString(),
          ) as Map<String, dynamic>;
          expect((persisted['normalBounds'] as Map)['width'], 1300);
        },
      );

      test(
        'on macOS a failing full-screen query still persists and hides',
        () async {
          final (adapter, controller) = await start(hideOnClose: true);
          adapter.fullScreenError = Exception('no window');
          adapter.bounds = const Rect.fromLTWH(100, 120, 1300, 800);

          controller.onWindowClose();
          await untilHidden(adapter, 1);

          expect(adapter.hideCalls, 1);
          final persisted = jsonDecode(
            await stateFile.readAsString(),
          ) as Map<String, dynamic>;
          expect((persisted['normalBounds'] as Map)['x'], 100);
        },
      );

      test('on macOS a missed full-screen exit times out, hides, and a later close works', () async {
        final (adapter, controller) = await start(
          hideOnClose: true,
          fullScreenExitTimeout: const Duration(milliseconds: 50),
        );
        adapter
          ..fullScreen = true
          ..emitsLeaveEvent = false
          ..events.clear();

        controller.onWindowClose();
        await untilHidden(adapter, 1);

        expect(
          adapter.events,
          containsAllInOrder(['setFullScreen(false)', 'getBounds', 'hide']),
        );
        expect(adapter.hideCalls, 1);

        adapter.fullScreen = false;
        controller.onWindowClose();
        await untilHidden(adapter, 2);
        expect(adapter.hideCalls, 2);
      });

      test('on macOS a failing hide is logged, not thrown', () async {
        final (adapter, controller) = await start(hideOnClose: true);
        adapter.hideError = Exception('no window');

        controller.onWindowClose();
        await untilHidden(adapter, 1);

        expect(adapter.hideCalls, 1);
      });

      test(
        'on macOS hides from the Mini Player and persists its bounds',
        () async {
          final (adapter, controller) = await start(hideOnClose: true);
          await controller.setMiniPlayerMode(true);
          adapter.bounds = const Rect.fromLTWH(120, 150, 700, 400);

          controller.onWindowClose();
          await untilHidden(adapter, 1);

          expect(controller.isMiniPlayerMode, isTrue);
          expect(adapter.hideCalls, 1);
          expect(adapter.closeCalls, 0);
          final persisted = jsonDecode(
            await stateFile.readAsString(),
          ) as Map<String, dynamic>;
          expect((persisted['miniBounds'] as Map)['x'], 120);
        },
      );

      test('playback is saved before the window closes', () async {
        final (adapter, controller) = await start(hideOnClose: false);
        final saving = Completer<void>();
        controller.beforeExit = () => saving.future;

        controller.onWindowClose();
        await settle();
        expect(adapter.closeCalls, 0);

        saving.complete();
        await adapter.closed;
      });

      test('closing twice runs the exit step once', () async {
        final (adapter, controller) = await start(hideOnClose: false);
        var exits = 0;
        controller.beforeExit = () async => exits++;

        controller.onWindowClose();
        controller.onWindowClose();
        await adapter.closed;

        expect(exits, 1);
        expect(adapter.closeCalls, 1);
      });

      test('on macOS a hide saves playback without waiting for it', () async {
        final (adapter, controller) = await start(hideOnClose: true);
        var saves = 0;
        controller.savePlayback = () {
          saves++;
          return Completer<void>().future;
        };

        var exits = 0;
        controller.beforeExit = () async => exits++;

        controller.onWindowClose();
        await untilHidden(adapter, 1);
        expect(adapter.hideCalls, 1);
        expect(saves, 1);
        expect(exits, 0, reason: 'the app keeps running, and casting');
      });

      // The whole way out: this controller and a real audio handler (#1556).
      for (final database in ['works', 'hangs', 'throws']) {
        test('closing after Next when the database $database', () async {
          final (adapter, controller) = await start(hideOnClose: false);
          late _UnreliableQueueDao dao;
          final (handler, player, db) = await createHandler(
            tempDir,
            3,
            desktopRuntimeOverride: true,
            createPlayQueueDao: (db) => dao = _UnreliableQueueDao(db),
          );
          player.simulateProgress = true;
          controller.beforeExit = handler.savePlaybackNow;
          await handler.replaceQueue(['song-0', 'song-1', 'song-2']);
          await handler.debugFlushQueuePersistence();
          final stuck = Completer<void>();
          if (database == 'hangs') dao.gate = () => stuck.future;
          if (database == 'throws') dao.gate = () => throw StateError('disk');
          await handler.skipToNext();

          controller.onWindowClose();
          await adapter.closed.timeout(const Duration(seconds: 5));
          expect(
            (await db.playQueueDao.getQueueState())!.currentIndex,
            database == 'works' ? 1 : 0,
          );

          dao.gate = null;
          stuck.complete();
          await handler.disposeHandler();
          await db.close();
        });
      }

      test('elsewhere still closes the window once', () async {
        final (adapter, controller) = await start(hideOnClose: false);

        controller.onWindowClose();
        controller.onWindowClose();
        await adapter.closed;

        expect(adapter.closeCalls, 1);
        expect(adapter.hideCalls, 0);
        expect(adapter.preventClose, isFalse);
      });
    });

    test(
      'startup ignores legacy Focus Player mode and opens Desktop View',
      () async {
        await repository.saveSettings(
          const AppSettingsModel.defaults().copyWith(
            desktopFocusPlayerModeEnabled: true,
          ),
        );
        await stateFile.writeAsString(
          '{"version":2,"activeMode":"focusPlayer","focusBounds":{"x":0,"y":0,"width":1400,"height":900}}',
        );

        final adapter = _FakeWindowManagerAdapter(
          bounds: const Rect.fromLTWH(0, 0, 1200, 800),
        );
        final controller = DesktopWindowController(
          desktopRuntime: true,
          stateFile: stateFile,
          settingsRepository: repository,
          adapter: adapter,
        );

        await controller.initialize();

        expect(controller.mode, DesktopWindowMode.desktop);
        expect(adapter.bounds.size, const Size(1200, 760));
      },
    );

    test('resize crossing produces one settled transition request', () async {
      final adapter = _FakeWindowManagerAdapter(
        bounds: const Rect.fromLTWH(0, 0, 1200, 760),
      );
      final controller = DesktopWindowController(
        desktopRuntime: true,
        stateFile: stateFile,
        settingsRepository: repository,
        adapter: adapter,
      );
      await controller.initialize();

      controller.updateViewportSize(const Size(799, 599));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(controller.transitionRequest, isNull);
      controller.updateViewportSize(const Size(790, 590));
      await Future<void>.delayed(const Duration(milliseconds: 430));

      expect(
        controller.transitionRequest?.direction,
        DesktopWindowTransitionDirection.enterMiniPlayer,
      );
      await controller.resolveTransition(switchMode: true);
      expect(controller.mode, DesktopWindowMode.miniPlayer);
      expect(controller.transitionRequest, isNull);
    });

    test('always-on-top applies only while Mini Player is active', () async {
      final adapter = _FakeWindowManagerAdapter(
        bounds: const Rect.fromLTWH(0, 0, 1200, 760),
      );
      final controller = DesktopWindowController(
        desktopRuntime: true,
        stateFile: stateFile,
        settingsRepository: repository,
        adapter: adapter,
      );
      await controller.initialize();
      await controller.setMiniAlwaysOnTop(true);
      expect(adapter.alwaysOnTop, isFalse);

      await controller.setMiniPlayerMode(true);
      expect(adapter.alwaysOnTop, isTrue);
      await controller.setMiniPlayerMode(false);
      expect(adapter.alwaysOnTop, isFalse);
    });

    test(
      'unavailable always-on-top never enables a misleading Mini Player pin',
      () async {
        final adapter = _FakeWindowManagerAdapter(
          bounds: const Rect.fromLTWH(0, 0, 1200, 760),
        );
        final controller = DesktopWindowController(
          desktopRuntime: true,
          stateFile: stateFile,
          settingsRepository: repository,
          adapter: adapter,
          alwaysOnTopSupported: false,
        );
        await controller.initialize();
        await controller.setMiniPlayerMode(true);
        await controller.setMiniAlwaysOnTop(true);

        expect(controller.supportsMiniAlwaysOnTop, isFalse);
        expect(controller.miniAlwaysOnTop, isFalse);
        expect(adapter.alwaysOnTop, isFalse);
      },
    );

    test('a small display still starts in Desktop View', () async {
      final adapter = _FakeWindowManagerAdapter(
        bounds: const Rect.fromLTWH(0, 0, 700, 500),
      );
      final screens = _FakeScreenRetrieverAdapter(const <Display>[
        Display(
          id: 'small',
          size: Size(700, 500),
          visiblePosition: Offset.zero,
          visibleSize: Size(700, 500),
        ),
      ]);
      final controller = DesktopWindowController(
        desktopRuntime: true,
        stateFile: stateFile,
        settingsRepository: repository,
        adapter: adapter,
        screenAdapter: screens,
      );

      await controller.initialize();
      expect(controller.mode, DesktopWindowMode.desktop);
      expect(controller.desktopViewAvailable, isFalse);
      expect(adapter.bounds.size, const Size(1200, 760));
    });

    test(
      'off-screen bounds follow the display with greatest intersection',
      () async {
        await stateFile.writeAsString(
          jsonEncode(
            DesktopWindowStateRecord(
              version: DesktopWindowStateRecord.currentVersion,
              activeMode: DesktopWindowMode.desktop,
              normalBounds: const DesktopWindowSnapshot(
                Rect.fromLTWH(2100, 100, 1000, 700),
              ),
            ).toJson(),
          ),
        );
        final adapter = _FakeWindowManagerAdapter(
          bounds: const Rect.fromLTWH(0, 0, 1200, 760),
        );
        final screens = _FakeScreenRetrieverAdapter(const <Display>[
          Display(
            id: 'primary',
            size: Size(1920, 1080),
            visiblePosition: Offset.zero,
            visibleSize: Size(1920, 1040),
          ),
          Display(
            id: 'secondary',
            size: Size(1600, 900),
            visiblePosition: Offset(1920, 0),
            visibleSize: Size(1600, 860),
          ),
        ]);
        final controller = DesktopWindowController(
          desktopRuntime: true,
          stateFile: stateFile,
          settingsRepository: repository,
          adapter: adapter,
          screenAdapter: screens,
        );

        await controller.initialize();
        expect(adapter.bounds.left, greaterThanOrEqualTo(1920));
        expect(adapter.bounds.right, lessThanOrEqualTo(3520));
        expect(adapter.bounds.top, greaterThanOrEqualTo(0));
        expect(adapter.bounds.bottom, lessThanOrEqualTo(860));
      },
    );

    test('display removal brings the current window back on screen', () async {
      final adapter = _FakeWindowManagerAdapter(
        bounds: const Rect.fromLTWH(2200, 100, 1000, 700),
      );
      final screens = _FakeScreenRetrieverAdapter(<Display>[
        const Display(
          id: 'primary',
          size: Size(1920, 1080),
          visiblePosition: Offset.zero,
          visibleSize: Size(1920, 1040),
        ),
        const Display(
          id: 'secondary',
          size: Size(1600, 900),
          visiblePosition: Offset(1920, 0),
          visibleSize: Size(1600, 860),
        ),
      ]);
      final controller = DesktopWindowController(
        desktopRuntime: true,
        stateFile: stateFile,
        settingsRepository: repository,
        adapter: adapter,
        screenAdapter: screens,
      );
      await controller.initialize();
      adapter.bounds = const Rect.fromLTWH(2200, 100, 1000, 700);

      screens.displays = <Display>[screens.displays.first];
      screens.emit('display-removed');
      await Future<void>.delayed(Duration.zero);

      expect(adapter.bounds.left, greaterThanOrEqualTo(0));
      expect(adapter.bounds.right, lessThanOrEqualTo(1920));
      expect(adapter.bounds.bottom, lessThanOrEqualTo(1040));
    });

    test('keeping Mini Player restores its canonical default bounds', () async {
      final adapter = _FakeWindowManagerAdapter(
        bounds: const Rect.fromLTWH(20, 20, 1200, 760),
      );
      final controller = DesktopWindowController(
        desktopRuntime: true,
        stateFile: stateFile,
        settingsRepository: repository,
        adapter: adapter,
      );
      await controller.initialize();
      await controller.setMiniPlayerMode(true);
      final compactBounds = adapter.bounds;
      adapter.bounds = const Rect.fromLTWH(20, 20, 900, 700);
      controller.updateViewportSize(adapter.bounds.size);
      await Future<void>.delayed(const Duration(milliseconds: 430));

      await controller.resolveTransition(switchMode: false);

      expect(controller.mode, DesktopWindowMode.miniPlayer);
      expect(adapter.bounds.size, compactBounds.size);
      controller.updateViewportSize(adapter.bounds.size);
      expect(controller.transitionRequest, isNull);
    });

    test('mode cycles preserve valid Desktop bounds and always re-enter canonical Mini Player', () async {
      final adapter = _FakeWindowManagerAdapter(
        bounds: const Rect.fromLTWH(30, 40, 1200, 760),
      );
      final controller = DesktopWindowController(
        desktopRuntime: true,
        stateFile: stateFile,
        settingsRepository: repository,
        adapter: adapter,
      );
      await controller.initialize();
      adapter.bounds = const Rect.fromLTWH(30, 40, 1366, 820);
      controller.onWindowResized();
      await Future<void>.delayed(const Duration(milliseconds: 520));

      adapter.bounds = const Rect.fromLTWH(30, 40, 799, 599);
      controller.updateViewportSize(adapter.bounds.size);
      await Future<void>.delayed(const Duration(milliseconds: 430));
      await controller.resolveTransition(switchMode: true);

      expect(controller.mode, DesktopWindowMode.miniPlayer);
      expect(adapter.bounds.size, DesktopWindowController.miniDefaultSize);

      adapter.bounds = const Rect.fromLTWH(30, 40, 900, 700);
      controller.updateViewportSize(adapter.bounds.size);
      await Future<void>.delayed(const Duration(milliseconds: 430));
      await controller.resolveTransition(switchMode: true);

      expect(controller.mode, DesktopWindowMode.desktop);
      expect(adapter.bounds.size, const Size(1366, 820));

      await controller.setMiniPlayerMode(true);
      expect(controller.mode, DesktopWindowMode.miniPlayer);
      expect(adapter.bounds.size, DesktopWindowController.miniDefaultSize);
      controller.updateViewportSize(adapter.bounds.size);
      expect(controller.transitionRequest, isNull);
    });

    test(
      'undersized Mini Player automatically restores valid bounds',
      () async {
        final adapter = _FakeWindowManagerAdapter(
          bounds: const Rect.fromLTWH(20, 20, 1200, 760),
        );
        final controller = DesktopWindowController(
          desktopRuntime: true,
          stateFile: stateFile,
          settingsRepository: repository,
          adapter: adapter,
        );
        await controller.initialize();
        await controller.setMiniPlayerMode(true);
        final validBounds = adapter.bounds;

        adapter.bounds = const Rect.fromLTWH(20, 20, 392, 184);
        controller.updateViewportSize(adapter.bounds.size);
        await Future<void>.delayed(const Duration(milliseconds: 430));

        expect(controller.mode, DesktopWindowMode.miniPlayer);
        expect(controller.transitionRequest, isNull);
        expect(adapter.bounds, validBounds);
      },
    );

    test('diagnostic resize clears native maximization even when its full-state flag is false', () async {
      final adapter = _FakeWindowManagerAdapter(
        bounds: const Rect.fromLTWH(0, 0, 2560, 600),
      );
      final controller = DesktopWindowController(
        desktopRuntime: true,
        stateFile: stateFile,
        settingsRepository: repository,
        adapter: adapter,
      );
      await controller.setBoundsForDiagnostics(
        const Rect.fromLTWH(45, 45, 800, 600),
      );
      expect(adapter.unmaximizeCalls, 1);
      expect(adapter.bounds.size, const Size(800, 600));
    });

    test('diagnostic resize deterministically exits maximized state', () async {
      final adapter = _FakeWindowManagerAdapter(
        bounds: const Rect.fromLTWH(0, 0, 1440, 900),
      )..maximized = true;
      final controller = DesktopWindowController(
        desktopRuntime: true,
        stateFile: stateFile,
        settingsRepository: repository,
        adapter: adapter,
      );

      await controller.setBoundsForDiagnostics(
        const Rect.fromLTWH(45, 45, 800, 600),
      );

      expect(adapter.maximized, isFalse);
      expect(adapter.bounds, const Rect.fromLTWH(45, 45, 800, 600));
    });

    test(
      'diagnostic resize gate restores the last valid Desktop bounds',
      () async {
        final adapter = _FakeWindowManagerAdapter(
          bounds: const Rect.fromLTWH(45, 45, 1200, 760),
        );
        final controller = DesktopWindowController(
          desktopRuntime: true,
          stateFile: stateFile,
          settingsRepository: repository,
          adapter: adapter,
        );
        await controller.initialize();
        await controller.setBoundsForDiagnostics(
          const Rect.fromLTWH(45, 45, 800, 600),
        );
        await controller.setBoundsForDiagnostics(
          const Rect.fromLTWH(45, 45, 799, 599),
        );
        controller.updateViewportSize(const Size(799, 599));
        await Future<void>.delayed(const Duration(milliseconds: 430));

        await controller.resolveTransition(switchMode: false);

        expect(adapter.bounds, const Rect.fromLTWH(45, 45, 800, 600));
      },
    );
  });
}

Future<Object?> _readJson(File file) async {
  return await (file.existsSync()
      ? file.readAsString().then(jsonDecode)
      : null);
}
