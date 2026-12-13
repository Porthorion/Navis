import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/database/daos/cache_system_state_dao.dart';
import 'package:navis/src/features/performance/data/performance_channel.dart';
import 'package:navis/src/features/performance/domain/performance_mode.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/sync_diagnostics_overrides.dart';

final performanceChannelProvider = Provider<PerformanceChannel>(
  (_) => const PerformanceChannel(),
);

const Duration _powerPollInterval = Duration(seconds: 30);

/// Performance Mode state: the user's preference (row 4), the device tier
/// (row 5 cache, checked after the first frame) and the power signals (polled
/// every 30 s while the app is resumed). It is a read-time overlay and stores
/// nothing but the preference and the cached tier.
class PerformanceModeController extends Notifier<PerformanceModeState> {
  final Completer<void> _loaded = Completer<void>();
  late final ThermalHysteresis _hysteresis;
  PerformanceModePreference _preference = PerformanceModePreference.auto;
  DeviceTier _tier = DeviceTier.capable;
  int? _storedVerdict;
  DeviceProfile? _profile;
  ThermalLevel _thermal = ThermalLevel.none;
  bool _powerSave = false;
  bool _signalsAvailable = true;
  bool _resumed = true;
  Timer? _poll;

  /// Completes once the stored preference and cached tier are applied.
  Future<void> get ready => _loaded.future;

  /// The profile read by the last check (null on desktop or before it runs).
  DeviceProfile? get profile => _profile;

  @override
  PerformanceModeState build() {
    _hysteresis = ThermalHysteresis(
      hotAt: defaultTargetPlatform == TargetPlatform.iOS
          ? ThermalLevel.severe
          : ThermalLevel.moderate,
    );
    final lifecycle = AppLifecycleListener(
      onStateChange: (next) {
        final resumed = next == AppLifecycleState.resumed;
        if (resumed == _resumed) return;
        _resumed = resumed;
        if (resumed) {
          unawaited(refreshSignals());
        } else {
          _stopPolling();
        }
      },
    );
    ref
      ..onDispose(lifecycle.dispose)
      ..onDispose(_stopPolling)
      ..listen(
        syncDiagnosticsOverridesProvider,
        (_, _) => unawaited(refreshSignals()),
      );
    _resumed =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    unawaited(_load());
    // Never on the startup path: the check runs after the first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (ref.mounted) unawaited(runCheck());
    });
    return const PerformanceModeState();
  }

  Future<void> _load() async {
    try {
      final dao = ref.read(navisDatabaseProvider).cacheSystemStateDao;
      final mode = await dao.getVersion(
        id: CacheSystemStateDao.performanceModeId,
      );
      _storedVerdict = await dao.getVersion(
        id: CacheSystemStateDao.performanceTierId,
      );
      _preference = switch (mode) {
        1 => PerformanceModePreference.on,
        2 => PerformanceModePreference.off,
        _ => PerformanceModePreference.auto,
      };
      _tier = decodeTierVerdict(_storedVerdict);
      _publish();
    } on Object catch (error) {
      // Unreadable rows mean Auto with a capable tier: the check re-decides.
      AppLogger.warning(
        'Performance Mode rows unreadable: ${error.runtimeType}',
      );
    } finally {
      if (!_loaded.isCompleted) _loaded.complete();
    }
  }

  void _publish() {
    if (!ref.mounted) return;
    final next = PerformanceModeState(
      preference: _preference,
      tier: ref.read(syncDiagnosticsOverridesProvider).performanceTier ?? _tier,
      thermal: _thermal,
      thermalHot: _hysteresis.hot,
      powerSave: _powerSave,
    );
    if (next != state) state = next;
  }

  /// The user's choice. Auto deletes the row; it is never written by the
  /// automatic signals.
  Future<void> setPreference(PerformanceModePreference preference) async {
    await ready;
    if (!ref.mounted) return;
    final dao = ref.read(navisDatabaseProvider).cacheSystemStateDao;
    switch (preference) {
      case PerformanceModePreference.auto:
        await dao.clearVersion(id: CacheSystemStateDao.performanceModeId);
      case PerformanceModePreference.on:
        await dao.markVersion(1, id: CacheSystemStateDao.performanceModeId);
      case PerformanceModePreference.off:
        await dao.markVersion(2, id: CacheSystemStateDao.performanceModeId);
    }
    _preference = preference;
    _publish();
  }

  /// The device check: reads the profile, classifies it and caches the
  /// verdict in row 5 only when the verdict or the check version changed. A
  /// missing profile (desktop, tests, a platform error) keeps the cached tier.
  /// Then starts reading the power signals.
  Future<void> runCheck() async {
    await ready;
    if (!ref.mounted) return;
    final profile = await ref
        .read(performanceChannelProvider)
        .getPerformanceProfile();
    if (!ref.mounted) return;
    if (profile != null) {
      _profile = profile;
      _tier = classifyDevice(profile);
      final verdict = encodeTierVerdict(_tier);
      AppLogger.info(
        'Performance check v$kPerformanceCheckVersion: tier=${_tier.name} '
        'profile=${profile.toJson()}',
      );
      if (verdict != _storedVerdict) {
        _storedVerdict = verdict;
        try {
          await ref
              .read(navisDatabaseProvider)
              .cacheSystemStateDao
              .markVersion(verdict, id: CacheSystemStateDao.performanceTierId);
        } on Object catch (error) {
          AppLogger.warning(
            'Performance tier cache write failed: ${error.runtimeType}',
          );
        }
      }
    }
    await refreshSignals();
  }

  /// Reads the power state now and applies it (diagnostics overrides win
  /// over the platform). The 30 s poll and a resume call this.
  Future<void> refreshSignals() async {
    await ready;
    if (!ref.mounted) return;
    final overrides = ref.read(syncDiagnosticsOverridesProvider);
    final power = _signalsAvailable
        ? await ref.read(performanceChannelProvider).getPowerState()
        : null;
    if (!ref.mounted) return;
    if (power == null &&
        overrides.thermal == null &&
        overrides.powerSave == null) {
      // No signal source (desktop, tests): stop asking.
      _signalsAvailable = false;
    }
    _thermal = overrides.thermal ?? power?.thermal ?? ThermalLevel.none;
    _powerSave = overrides.powerSave ?? power?.powerSave ?? false;
    _hysteresis.update(_thermal, ref.read(nowProvider)());
    _publish();
    _startPolling();
  }

  void _startPolling() {
    if (!_resumed || !_signalsAvailable || _poll != null) return;
    _poll = Timer.periodic(
      _powerPollInterval,
      (_) => unawaited(refreshSignals()),
    );
  }

  void _stopPolling() {
    _poll?.cancel();
    _poll = null;
  }
}

final performanceModeProvider =
    NotifierProvider<PerformanceModeController, PerformanceModeState>(
      PerformanceModeController.new,
    );

/// Whether Performance Mode is on right now (Off wins, then On, then Auto's
/// weak-device, thermal and battery-saver signals).
final performanceModeActiveProvider = Provider<bool>(
  (ref) => ref.watch(performanceModeProvider.select((state) => state.active)),
);

/// Dynamic Album Colour as the app should apply it: the stored setting, but
/// off for as long as Performance Mode is active. The stored setting itself
/// (`dynamicAlbumColorEnabledProvider`) is never touched.
final effectiveDynamicAlbumColorProvider = Provider<bool>(
  (ref) =>
      ref.watch(dynamicAlbumColorEnabledProvider) &&
      !ref.watch(performanceModeActiveProvider),
);
