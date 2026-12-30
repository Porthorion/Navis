import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';

/// HTTP statuses a server sends for overload or maintenance, which can pass
/// on their own.
const _transientHttpStatuses = <int>{429, 502, 503, 504, 530};

const _maxRetries = 3;
const _firstRetryDelay = Duration(milliseconds: 200);

/// How Navis retries a provider that failed, for every `ProviderContainer`.
///
/// Riverpod 3 retries any failed provider up to ten times by default (about
/// 40 seconds with its backoff) and reports the attempts as loading, so a
/// page whose server rejects a request showed loading placeholders for that
/// long and asked the server again each time. Only failures that can pass on
/// their own (a dropped connection, a server that is busy or restarting) are
/// retried, three times within about 1.4 seconds; any other error is shown at
/// once. The Subsonic client already retries a transient request once.
Duration? navisProviderRetry(int retryCount, Object error) {
  if (retryCount >= _maxRetries || !isTransientProviderError(error)) {
    return null;
  }
  return _firstRetryDelay * (1 << retryCount);
}

/// Whether [error] may succeed when the same request is made again shortly.
bool isTransientProviderError(Object error) => switch (error) {
  SubsonicConnectionException() ||
  SocketException() ||
  CredentialReadException() ||
  TimeoutException() => true,
  SubsonicGenericException(:final code?) => _transientHttpStatuses.contains(
    code,
  ),
  _ => false,
};

/// Runs a provider's [load] and, if it fails because the server is away, loads
/// it again when the server is back: a list fetched once per API client would
/// otherwise keep its error until a retry by hand.
///
/// One reload for each change to online, also when the load only fails after
/// that change. A list that loaded, and an error the server itself gave, stay.
///
/// A failure while the status still says online asks for one check: with a
/// single address nothing else pings then, so an outage only this list noticed
/// would never end in a change to online.
///
/// Accepted limits: there is one reload per change to online (so a server whose
/// ping answers before its lists do keeps the error), and a failure that joins
/// a ping started before the outage gets no check of its own.
Future<T> reloadWhenServerReturns<T>(Ref ref, Future<T> Function() load) async {
  var failed = false;
  var returned = false;
  // Deferred so a reachability change cannot invalidate while a widget builds.
  void reload() => unawaited(
    Future<void>(() {
      if (ref.mounted) ref.invalidateSelf();
    }),
  );
  // Joins a running check, so lists failing together cause one ping.
  void check() => unawaited(
    Future<void>(() {
      if (!ref.mounted) return;
      final status = ref.read(serverReachabilityControllerProvider).status;
      if (status != ServerReachabilityStatus.online) return;
      unawaited(
        ref.read(serverReachabilityControllerProvider.notifier).joinCheck(),
      );
    }),
  );
  // Only the status: a paused provider gets just the last change back, and
  // every good ping is a new state.
  ref.listen(
    serverReachabilityControllerProvider.select((state) => state.status),
    (_, status) {
      returned = status == ServerReachabilityStatus.online;
      if (returned && failed) reload();
    },
  );
  try {
    return await load();
  } on Object catch (error) {
    if (isTransientProviderError(error)) {
      failed = true;
      returned ? reload() : check();
    }
    rethrow;
  }
}
