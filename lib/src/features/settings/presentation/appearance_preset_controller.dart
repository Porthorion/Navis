import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/common/preset_names.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/appearance_presets.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/color_adjustment.dart';
import 'package:uuid/uuid.dart';
import 'package:navis/src/features/player/presentation/playback_adjustment_controller.dart';

class ColorTuningState {
  const new({required this.tuning});
  final ColorTuning tuning;
}

/// Shares the existing settings stream and preview; serializes targeted writes.
class ColorTuningController extends Notifier<ColorTuningState> {
  final _writes = _WriteLane();

  @override
  ColorTuningState build() {
    ref.listen(effectiveColorTuningProvider, (_, _) => _refresh());
    ref.listen(colorTuningProvider, (_, saved) {
      if (ref.read(colorTuningPreviewProvider) == saved) {
        clearPreview();
      }
    });
    return ColorTuningState(tuning: ref.read(effectiveColorTuningProvider));
  }

  void _refresh() =>
      state = ColorTuningState(tuning: ref.read(effectiveColorTuningProvider));

  void preview(ColorTuning tuning) =>
      ref.read(colorTuningPreviewProvider.notifier).preview(tuning);
  void clearPreview() => ref.read(colorTuningPreviewProvider.notifier).clear();

  Future<PresetFailure?> commit(ColorTuning tuning) {
    preview(tuning);
    return _writes.run(() async {
      try {
        await ref.read(settingsRepositoryProvider).getSettings();
        await ref
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateColorTuning(tuning);
        await _observeSettings(ref, (s) => s.colorTuning == tuning);
        if (ref.mounted) {
          state = ColorTuningState(
            tuning: ref.read(colorTuningPreviewProvider) ?? tuning,
          );
          if (ref.read(colorTuningProvider) ==
              ref.read(colorTuningPreviewProvider)) {
            clearPreview();
          }
        }
        return null;
      } on Object {
        if (ref.mounted && ref.read(colorTuningPreviewProvider) == tuning) {
          clearPreview();
        }
        return PresetFailure.persistence;
      }
    });
  }
}

final colorTuningControllerProvider =
    NotifierProvider<ColorTuningController, ColorTuningState>(
      ColorTuningController.new,
    );

class AppearanceLooksState {
  new(AppSettingsModel settings)
    : looks = List.unmodifiable(settings.appearanceLooks),
      starters = starterAppearanceLooks,
      selectedLookId = isAppearanceLookModified(settings)
          ? null
          : matchingAppearanceLookId(
              settings,
              prefer: activeAppearanceLookBaseline(settings)?.lookId,
            ),
      originLookId = appearanceLookOriginId(settings),
      atInstallDefaults =
          AppearanceSnapshot.capture(settings) == _installDefaults;

  static final _installDefaults = AppearanceSnapshot.capture(
    const AppSettingsModel.defaults(),
  );

  /// The user's saved Looks.
  final List<AppearanceLook> looks;

  /// The built-in Looks, listed ahead of [looks].
  final List<AppearanceLook> starters;
  final String? selectedLookId;

  /// The Look the appearance is on, else (Custom or modified) the one it was
  /// last on.
  final String? originLookId;

  /// Whether every Look value is still what a fresh install starts with, which
  /// matches no Look but is not something the user changed.
  final bool atInstallDefaults;
}

class AppearanceLooksController extends Notifier<AppearanceLooksState> {
  final _writes = _WriteLane();

  /// The Look selected before the last [apply], so Undo returns to it even
  /// when several Looks hold the same appearance.
  String? _selectionBeforeApply;
  AppearanceLookBaseline? _baselineBeforeApply;
  @override
  AppearanceLooksState build() {
    ref.listen(appSettingsProvider, (_, next) {
      final settings = next.asData?.value;
      state = AppearanceLooksState(
        settings ?? const AppSettingsModel.defaults(),
      );
      if (settings != null) _scheduleBaseline(settings);
    });
    final settings = ref.read(appSettingsProvider).asData?.value;
    if (settings != null) _scheduleBaseline(settings);
    return AppearanceLooksState(settings ?? const AppSettingsModel.defaults());
  }

  /// A Look applied before baselines existed has none: once its Look is
  /// known, capture the current settings as its baseline, after the build. A
  /// baseline stored before the Now Playing keys became Look keys gets them
  /// filled in from the current values.
  void _scheduleBaseline(AppSettingsModel settings) {
    final hasBaseline = activeAppearanceLookBaseline(settings) != null;
    if (hasBaseline
        ? completedAppearanceLookBaseline(settings) == null
        : matchingAppearanceLookId(settings) == null) {
      return;
    }
    unawaited(Future.microtask(_ensureBaseline));
  }

  /// Idempotent: re-reads inside the write lane and writes only without one.
  Future<void> _ensureBaseline() => _writes.run(() async {
    try {
      final settings = await ref.read(settingsRepositoryProvider).getSettings();
      final completed = completedAppearanceLookBaseline(settings);
      if (completed != null) {
        await ref
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateAppearanceLooks(
              selectedLookId: storedAppearanceLookId(settings),
              looksJson: encodeAppearanceLooks(
                settings.appearanceLooks,
                completed,
              ),
            );
        return;
      }
      final id = matchingAppearanceLookId(settings);
      if (activeAppearanceLookBaseline(settings) != null || id == null) return;
      await ref
          .read(navisDatabaseProvider)
          .appSettingsDao
          .updateAppearanceLooks(
            selectedLookId: storedAppearanceLookId(settings, prefer: id),
            looksJson: encodeAppearanceLooks(
              settings.appearanceLooks,
              AppearanceLookBaseline(
                lookId: id,
                // Like an Auto apply: Auto-owned fields stay out.
                snapshot:
                    settings.autoLooksEnabled && settings.themeMode == 'system'
                    ? autoLookSnapshot(AppearanceSnapshot.capture(settings))
                    : AppearanceSnapshot.capture(settings),
              ),
            ),
          );
    } on Object {
      // Retried on the next settings change.
    }
  });

  /// Applies a saved Look and returns the appearance to use for Undo.
  ///
  /// Unknown ids and failed applications return null. [only] narrows what
  /// the Look applies (Auto presets drop the fields Auto owns); such an
  /// automatic apply is not the user's, so it leaves the Undo origin alone.
  Future<AppearanceSnapshot?> apply(
    String id, {
    AppearanceSnapshot Function(AppearanceSnapshot)? only,
  }) => _writes.run(() => _apply(id, only: only));

  /// Puts the appearance back to the Look's baseline: everything it held when
  /// the Look was applied or saved, including keys the Look does not carry,
  /// and keeps that baseline. Falls back to [apply] without a baseline.
  Future<AppearanceSnapshot?> revert(String id) =>
      _writes.run(() => _apply(id, toBaseline: true));

  Future<AppearanceSnapshot?> _apply(
    String id, {
    AppearanceSnapshot Function(AppearanceSnapshot)? only,
    bool toBaseline = false,
  }) async {
    try {
      final settings = await ref.read(settingsRepositoryProvider).getSettings();
      final look = findAppearanceLook(settings, id);
      if (look == null) return null;
      final baseline = activeAppearanceLookBaseline(settings);
      if (only == null) {
        _selectionBeforeApply = appearanceLookOriginId(settings);
        _baselineBeforeApply = baseline;
      }
      final kept = toBaseline && baseline?.lookId == id ? baseline : null;
      return await _applySnapshot(
        kept?.snapshot ?? (only == null ? look.snapshot : only(look.snapshot)),
        select: look.id,
        auto: only != null,
        restoreBaseline: kept,
      );
    } on Object {
      return null;
    }
  }

  /// Restores the captured appearance, including automatic nullable settings.
  ///
  /// Returns null on success or [PresetFailure.persistence] on failure.
  Future<PresetFailure?> restore(AppearanceSnapshot previous) =>
      _writes.run(() async {
        try {
          await _applySnapshot(
            previous,
            select: _selectionBeforeApply,
            // Back to an appearance that was on no Look: do not keep the
            // Look Undo came from as its origin.
            forgetOrigin: _selectionBeforeApply == null,
            restoreBaseline: _baselineBeforeApply,
          );
          return null;
        } on Object {
          return PresetFailure.persistence;
        }
      });

  Future<AppearanceSnapshot> _applySnapshot(
    AppearanceSnapshot snapshot, {
    String? select,
    bool forgetOrigin = false,
    bool auto = false,
    AppearanceLookBaseline? restoreBaseline,
  }) async {
    final dao = ref.read(navisDatabaseProvider).appSettingsDao;
    final repository = ref.read(settingsRepositoryProvider);
    late AppSettingsModel applied;
    final previous = await dao.transaction(() async {
      final before = AppearanceSnapshot.capture(await repository.getSettings());
      await dao.applyAppearanceSnapshot(snapshot);
      applied = await repository.getSettings();
      final selected = forgetOrigin
          ? matchingAppearanceLookId(applied)
          : storedAppearanceLookId(applied, prefer: select);
      // The Look is now what the values were set to: that is its baseline,
      // except for what Auto owns, or an Undo that goes back to an old one.
      final full = AppearanceSnapshot.capture(applied);
      final baseline = selected == null
          ? null
          : restoreBaseline?.lookId == selected
          ? restoreBaseline
          : AppearanceLookBaseline(
              lookId: selected,
              snapshot: auto ? autoLookSnapshot(full) : full,
            );
      await dao.updateAppearanceLooks(
        selectedLookId: selected,
        looksJson: encodeAppearanceLooks(applied.appearanceLooks, baseline),
      );
      // Re-read: copyWith cannot clear the selection.
      applied = await repository.getSettings();
      return before;
    });
    if (ref.mounted) ref.read(colorTuningPreviewProvider.notifier).clear();
    await _observeSettings(
      ref,
      (s) =>
          AppearanceSnapshot.capture(s) == AppearanceSnapshot.capture(applied),
    );
    if (ref.mounted) state = AppearanceLooksState(applied);
    return previous;
  }

  Future<PresetResult<AppearanceLook>> saveAsNew(String name) =>
      _save(name: name);
  Future<PresetFailure?> update(String id) async =>
      (await _save(id: id)).failure;
  Future<PresetFailure?> rename(String id, String name) async =>
      (await _save(id: id, name: name, renameOnly: true)).failure;

  Future<PresetResult<AppearanceLook>> _save({
    String? id,
    String? name,
    bool renameOnly = false,
  }) => _writes.run(() async {
    try {
      final settings = await ref.read(settingsRepositoryProvider).getSettings();
      final old = settings.appearanceLooks.where((p) => p.id == id).firstOrNull;
      // Starters are not stored, so they are never an update or rename target.
      if (id != null && old == null) {
        return const PresetResult.failure(PresetFailure.notFound);
      }
      final label = name ?? old!.name;
      final failure = validatePresetName(
        label,
        presets: settings.appearanceLooks.map((p) => (id: p.id, name: p.name)),
        excludingId: id,
        // Update keeps the stored name, so a legacy Look named like a starter
        // can still be updated; only a new or changed name is reserved.
        reservedNames: name == null
            ? const {'default'}
            : reservedAppearanceLookNames,
      );
      if (failure != null) {
        return PresetResult.failure(failure);
      }
      final look = AppearanceLook(
        id: id ?? const Uuid().v4(),
        name: label.trim(),
        snapshot: renameOnly
            ? old!.snapshot
            : AppearanceSnapshot.capture(settings),
      );
      final looks = [...settings.appearanceLooks];
      final index = looks.indexWhere((p) => p.id == id);
      if (index < 0) {
        looks.add(look);
      } else {
        looks[index] = look;
      }
      // Saving or updating selects that Look; a rename keeps the selection.
      await _write(
        settings.copyWith(appearanceLooks: looks),
        prefer: renameOnly ? null : look.id,
        // A save or update makes the Look match the values; a rename keeps it.
        baseline: renameOnly
            ? settings.appearanceLookBaseline
            : AppearanceLookBaseline(lookId: look.id, snapshot: look.snapshot),
      );
      return PresetResult.success(look);
    } on Object {
      return const PresetResult.failure(PresetFailure.persistence);
    }
  });

  Future<PresetFailure?> delete(String id) => _writes.run(() async {
    try {
      final settings = await ref.read(settingsRepositoryProvider).getSettings();
      if (!settings.appearanceLooks.any((p) => p.id == id)) {
        return PresetFailure.notFound;
      }
      await _write(
        settings.copyWith(
          appearanceLooks: settings.appearanceLooks
              .where((p) => p.id != id)
              .toList(),
        ),
        baseline: settings.appearanceLookBaseline?.lookId == id
            ? null
            : settings.appearanceLookBaseline,
      );
      return null;
    } on Object {
      return PresetFailure.persistence;
    }
  });

  /// Clears both libraries after commands already in either controller's lane.
  Future<void> deleteAllPresets() => _writes.run(() async {
    await ref
        .read(playbackAdjustmentsProvider.notifier)
        .resetPresets(
          ref.read(navisDatabaseProvider).appSettingsDao.deleteAllPresets,
        );
    final settings = await _observeSettings(
      ref,
      (s) =>
          s.appearanceLooks.isEmpty &&
          s.playbackPresets.isEmpty &&
          s.selectedAppearanceLookId == null &&
          s.selectedPlaybackPresetId == null,
    );
    if (ref.mounted) state = AppearanceLooksState(settings);
  });

  Future<void> _write(
    AppSettingsModel settings, {
    String? prefer,
    AppearanceLookBaseline? baseline,
  }) async {
    await ref
        .read(navisDatabaseProvider)
        .appSettingsDao
        .updateAppearanceLooks(
          selectedLookId: storedAppearanceLookId(settings, prefer: prefer),
          looksJson: encodeAppearanceLooks(settings.appearanceLooks, baseline),
        );
    final observed = await _observeSettings(
      ref,
      (s) =>
          jsonEncode(s.appearanceLooks.map((p) => p.toJson()).toList()) ==
          jsonEncode(settings.appearanceLooks.map((p) => p.toJson()).toList()),
    );
    if (ref.mounted) state = AppearanceLooksState(observed);
  }
}

final appearanceLooksControllerProvider =
    NotifierProvider<AppearanceLooksController, AppearanceLooksState>(
      AppearanceLooksController.new,
    );

class _WriteLane {
  Future<void> _tail = Future<void>.value();
  Future<T> run<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return result;
  }
}

/// A temporary subscription to the existing provider also keeps command-only
/// diagnostics callers active while the committed row reaches the UI stream.
Future<AppSettingsModel> _observeSettings(
  Ref ref,
  bool Function(AppSettingsModel) matches,
) async {
  final completion = Completer<AppSettingsModel>();
  final subscription = ref.container.listen(appSettingsProvider, (_, next) {
    if (completion.isCompleted) return;
    if (next case AsyncData(:final value) when matches(value)) {
      completion.complete(value);
    } else if (next case AsyncError(:final error, :final stackTrace)) {
      completion.completeError(error, stackTrace);
    }
  }, fireImmediately: true);
  final removeDispose = ref.onDispose(() {
    subscription.close();
    if (!completion.isCompleted) {
      completion.completeError(StateError('Appearance controller disposed'));
    }
  });
  try {
    return await completion.future;
  } finally {
    subscription.close();
    removeDispose();
  }
}
