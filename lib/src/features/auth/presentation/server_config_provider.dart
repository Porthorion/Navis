import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_fingerprint.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/app_logger.dart';

final secureCredentialStoreProvider = Provider<SecureCredentialStore>((ref) {
  final backing = FlutterSecureCredentialStore();
  const diagnosticsEnabled = bool.fromEnvironment('NAVIS_SYNC_DIAGNOSTICS');
  const diagnosticsMode = String.fromEnvironment('NAVIS_SYNC_DIAGNOSTICS_MODE');
  if (diagnosticsEnabled && diagnosticsMode == 'clone') {
    // An explicitly isolated Android sidecar can exercise the real headless
    // worker, which reads platform secure storage in another Flutter engine.
    // Ordinary clone diagnostics continue to keep credentials in memory.
    if (Platform.isAndroid &&
        const bool.fromEnvironment(
          'NAVIS_DIAGNOSTICS_ANDROID_WORKER_FIXTURE',
        ) &&
        const String.fromEnvironment('NAVIS_APP_ID_SUFFIX').isNotEmpty) {
      return backing;
    }
    const credentialPath = String.fromEnvironment(
      'NAVIS_SYNC_DIAGNOSTICS_CREDENTIAL_PATH',
    );
    return CloneDiagnosticsCredentialStore(
      backing,
      credentialPath: credentialPath,
    );
  }
  return backing;
});

/// The server profile kept on this device, signed in or not (address and
/// username; never the password). Login offers it after a keep-data sign-out
/// or when the saved password can no longer be read.
final retainedServerProvider = FutureProvider.autoDispose<ServerConfigModel?>(
  (ref) => ref.watch(serverConfigRepositoryProvider).getRetainedServer(),
);

final serverConfigRepositoryProvider = Provider<ServerConfigRepository>((ref) {
  final database = ref.watch(navisDatabaseProvider);
  final credentials = ref.watch(secureCredentialStoreProvider);
  return ServerConfigRepository(database, credentials: credentials);
});

class ServerConfigNotifier extends AsyncNotifier<ServerConfigModel?> {
  StreamSubscription<ServerConfigModel?>? _subscription;

  @override
  Future<ServerConfigModel?> build() async {
    final repository = ref.watch(serverConfigRepositoryProvider);
    _subscription ??= repository.watchActiveServer().listen(
      (server) => state = AsyncData(server),
      onError: (Object error, StackTrace stackTrace) {
        if (error is CredentialReadException && state.value != null) {
          AppLogger.warning(
            'Secure credential stream read failed; keeping the active session.',
          );
          return;
        }
        // During bootstrap, the getActiveServer future owns error reporting
        // and provider backoff. A stream error must not bypass those retries.
        if (!state.isLoading) {
          state = AsyncError(error, stackTrace);
        }
      },
    );
    ref.onDispose(() {
      unawaited(_subscription?.cancel());
      _subscription = null;
    });
    return await repository.getActiveServer();
  }

  Future<void> refresh() async {
    final repository = ref.read(serverConfigRepositoryProvider);
    state = AsyncData(await repository.getActiveServer());
  }

  Future<void> save(ServerConfigModel config) async {
    // A sign-out still running (a chained wipe) would clear these credentials.
    await ref.read(signOutServiceProvider).pendingSignOut;
    final repository = ref.read(serverConfigRepositoryProvider);
    // Read before saving: afterwards the retained row always matches.
    final keptData =
        await repository.compareRetainedServer(config) ==
        RetainedServerMatch.same;
    // Signing back in over kept data checks for updates now instead of waiting
    // for the saved automatic deadline. Recorded before the session event so
    // the one startup pass it starts runs it.
    if (keptData && ref.mounted) {
      ref.read(librarySyncControllerProvider.notifier).catchUpAfterSignIn();
    }
    await repository.save(config);
    await refresh();
    if (ref.read(audioBootstrapControllerProvider.exists)) {
      ref.read(audioBootstrapControllerProvider.notifier).ensureInitialized();
    }
  }

  /// Stores what the primary address just identified itself as.
  Future<void> saveServerFingerprint(ServerFingerprint fingerprint) => ref
      .read(serverConfigRepositoryProvider)
      .saveServerFingerprint(fingerprint);

  /// Sets, replaces or (null) removes the second address. The config change
  /// makes the reachability controller re-check. [fingerprint] is what the
  /// first address just identified itself as.
  Future<void> updateAlternateAddress(
    String? url, {
    required bool isInternal,
    ServerFingerprint? fingerprint,
  }) async {
    final repository = ref.read(serverConfigRepositoryProvider);
    if (fingerprint != null) await saveServerFingerprint(fingerprint);
    await repository.updateAlternateAddress(url, isInternal: isInternal);
    await refresh();
  }

  Future<void> updateLastSynced(DateTime value) async {
    final repository = ref.read(serverConfigRepositoryProvider);
    await repository.updateLastSynced(value);
    await refresh();
  }

  Future<void> updateSyncTimestamps({
    required DateTime lastSynced,
    DateTime? lastFullSyncedAt,
  }) async {
    final repository = ref.read(serverConfigRepositoryProvider);
    await repository.updateSyncTimestamps(
      lastSynced: lastSynced,
      lastFullSyncedAt: lastFullSyncedAt,
    );
    await refresh();
  }
}

final serverConfigProvider =
    AsyncNotifierProvider<ServerConfigNotifier, ServerConfigModel?>(
      ServerConfigNotifier.new,
    );

final serverConfigStateProvider = Provider<AsyncValue<ServerConfigModel?>>((
  ref,
) {
  final state = ref.watch(serverConfigProvider);
  final config = state.asData?.value;
  if (config != null) AppLogger.noteServerHosts(config.serverUrls);
  return state;
});
