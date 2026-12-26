import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/database_location.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:path/path.dart' as p;

/// The proven damage that blocks the database, or null. `NavisApp` swaps its
/// whole UI for the repair page while this is non-null.
final databaseDamageProvider =
    NotifierProvider<DatabaseDamageNotifier, DatabaseDamage?>(
      DatabaseDamageNotifier.new,
    );

class DatabaseDamageNotifier extends Notifier<DatabaseDamage?> {
  @override
  DatabaseDamage? build() {
    final damage = ref.watch(navisDatabaseProvider).damage;
    void mirror() => state = damage.value;
    damage.addListener(mirror);
    ref.onDispose(() => damage.removeListener(mirror));
    return damage.value;
  }
}

/// Whether the library comes from a newer Navis. `NavisApp` then shows only
/// the page asking for an update.
final databaseNewerProvider = NotifierProvider<DatabaseNewerNotifier, bool>(
  DatabaseNewerNotifier.new,
);

class DatabaseNewerNotifier extends Notifier<bool> {
  @override
  bool build() {
    final newer = ref.watch(navisDatabaseProvider).newerFile;
    void mirror() => state = newer.value;
    newer.addListener(mirror);
    ref.onDispose(() => newer.removeListener(mirror));
    return newer.value;
  }
}

enum DatabaseRepairStatus { idle, repairing, failed }

/// Runs the repair a person confirmed on the repair page.
final databaseRepairControllerProvider =
    NotifierProvider<DatabaseRepairController, DatabaseRepairStatus>(
      DatabaseRepairController.new,
    );

class DatabaseRepairController extends Notifier<DatabaseRepairStatus> {
  @override
  DatabaseRepairStatus build() => DatabaseRepairStatus.idle;

  /// The sign-out (or a launch that hit the blocked file) left the playback
  /// bootstrap failed, and nothing else restarts it before a login. Start it
  /// before the app returns, so the new splash overlay first sees
  /// `initializing`, not the stale failure. Not awaited: the page must close.
  void _restartBootstrap() {
    if (!ref.exists(audioBootstrapControllerProvider)) return;
    unawaited(ref.read(audioBootstrapControllerProvider.notifier).retry());
  }

  /// Re-verify, sign out, swap the file, refresh the session, in that order.
  /// The re-verify is the only gate: a file that is clean now (a transient
  /// fault) goes back to the app with nothing destroyed. Any failure leaves
  /// the block in place, so the next tap starts again from the re-verify
  /// (a repair already begun resumes into its `.corrupt` copy).
  Future<void> repair() async {
    if (state == DatabaseRepairStatus.repairing) return;
    state = DatabaseRepairStatus.repairing;
    final database = ref.read(navisDatabaseProvider);
    try {
      switch (await database.reverifyDamage()) {
        case DamageVerdict.clean:
          // The delegate was replaced; streams that failed re-read.
          database.invalidateExternalChanges();
          _restartBootstrap();
          state = DatabaseRepairStatus.idle;
          return;
        case DamageVerdict.unknown:
          // The check could not run (busy, unreadable): never destroy on doubt.
          AppLogger.warning('Database repair stopped: the file check failed.');
          state = DatabaseRepairStatus.failed;
          return;
        case DamageVerdict.damaged:
          break;
      }
      try {
        await ref.read(signOutServiceProvider).signOut(wipeLocalData: false);
      } on Object catch (error) {
        // Its database steps fail fast on a blocked database. A repair ends
        // signed out whatever happened here.
        AppLogger.warning('Repair sign-out failed: ${error.runtimeType}.');
      }
      await database.repairDamagedFile();
      try {
        await ref.read(serverConfigProvider.notifier).refresh();
      } on Object catch (error) {
        AppLogger.warning(
          'Repair session refresh failed: ${error.runtimeType}.',
        );
      }
      _restartBootstrap();
      state = DatabaseRepairStatus.idle;
    } on Object catch (error) {
      AppLogger.warning('Database repair failed: ${error.runtimeType}.');
      state = DatabaseRepairStatus.failed;
    }
  }
}

/// The folder holding the database and its `.corrupt` sets.
final databaseDataFolderProvider = Provider<Future<Directory> Function()>(
  (ref) =>
      () async =>
          (await (ref.read(navisDatabaseProvider).databaseFile ??
                  resolveDatabaseFile()))
              .parent,
);

/// What Get help copies: enough to diagnose, never a statement's arguments.
Future<String> databaseRepairDetails(
  DatabaseDamage damage,
  Directory? folder,
) async {
  var earlier = 0;
  if (folder != null) {
    try {
      final copy = RegExp(r'\.corrupt(\.\d+)?$');
      await for (final entry in folder.list()) {
        if (entry is File && copy.hasMatch(p.basename(entry.path))) earlier++;
      }
    } on Object catch (_) {}
  }
  return [
    'Navis database damage',
    'code ${damage.code}, found while ${damage.stage == 'open' ? 'opening' : 'reading'}',
    if (damage.statement != null) 'statement: ${damage.statement}',
    'at ${damage.at.toUtc().toIso8601String()}',
    if (damage.appVersion != null) 'app version: ${damage.appVersion}',
    'platform: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
    'earlier damaged copies: $earlier',
  ].join('\n');
}
