import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/features/auth/data/server_address_probe.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_fingerprint.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/active_server_address_provider.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:navis/src/utils/run_outside_widget_build.dart';

typedef PingServer = Future<String> Function();

typedef ServerAddressProbe = Future<ServerFingerprint?> Function(
  String url,
  SubsonicAuthConfig auth, {
  required Duration connect,
  required Duration receive,
  ServerFingerprint? expected,
});

final serverAddressProbeProvider = Provider<ServerAddressProbe>(
  (_) => probeServerAddress,
);
final serverAddressDwellProvider = Provider<Duration>(
  (_) => const Duration(minutes: 2),
);
final serverAddressClockProvider = Provider<DateTime Function()>(
  (_) => DateTime.now,
);

/// How often a session on the outside address looks for home again.
final serverAddressHomeRecheckIntervalProvider = Provider<Duration>(
  (_) => const Duration(minutes: 5),
);

/// One more home check after a connectivity change: the LAN route may not be
/// ready when the event fires.
final serverAddressHomeFollowUpDelayProvider = Provider<Duration>(
  (_) => const Duration(seconds: 15),
);

/// A burst of failing requests is one reachability check per this window.
const _transportFailureWindow = Duration(seconds: 5);

final reachabilityRetryIntervalProvider = Provider<Duration>((ref) {
  return const Duration(seconds: 30);
});

final reachabilityQuickRetryIntervalProvider = Provider<Duration>((ref) {
  return const Duration(seconds: 3);
});

final pingServerProvider = Provider<PingServer?>((ref) {
  final api = ref.watch(subsonicApiProvider);
  if (api == null) {
    return null;
  }
  return api.ping;
});

final serverReachabilityControllerProvider =
    NotifierProvider<ServerReachabilityController, ServerReachabilityState>(
      ServerReachabilityController.new,
    );

class ServerReachabilityController extends Notifier<ServerReachabilityState> {
  final _configGate = DeferredListenerGate();
  Timer? _retryTimer;
  Timer? _homeTimer;
  Timer? _homeFollowUp;
  bool _isChecking = false;
  // Set by every trigger that asks "is home back?"; consumed when a check
  // evaluates it, so a trigger that joins a running check is not lost.
  bool _homeRecheckDue = false;
  // A request failed to connect: the next check races both addresses.
  bool _transportFailed = false;
  // The network changed while a check ran: it may have asked the old one.
  bool _networkMoved = false;
  DateTime? _lastSwitchAt;
  // When the phone last joined a network that can reach home (not cellular
  // only). A switch before it is moot: the dwell guards against flapping on
  // one network, and this is a new one.
  DateTime? _networkJoinedAt;
  // Diagnostics only: unlike _lastSwitchAt (the dwell clock, cleared when the
  // addresses change) these survive until the session ends.
  int _switchCount = 0;
  DateTime? _lastSwitchReportedAt;
  Duration? _dwellOverride;
  DateTime? _lastTransportCheckAt;
  String? _addressFingerprint;
  bool _pendingCheck = false;
  bool _hasUnconfirmedFailure = false;
  Future<void>? _inFlightCheck;
  String? _sessionFingerprint;
  bool _hasAuthenticatedSession = false;

  @override
  ServerReachabilityState build() {
    ref.onDispose(_cancelTimers);

    final configState = ref.read(serverConfigStateProvider).asData?.value;
    _hasAuthenticatedSession = configState != null;
    _sessionFingerprint = configState == null
        ? null
        : _toSessionFingerprint(configState);
    _addressFingerprint = configState == null
        ? null
        : _toAddressFingerprint(configState);

    if (_hasAuthenticatedSession) {
      unawaited(Future<void>.microtask(_checkReachability));
    }

    ref.listen<AsyncValue<ServerConfigModel?>>(
      serverConfigStateProvider,
      (_, next) => runOutsideWidgetBuild(
        ref,
        _configGate,
        () => _onServerConfigChanged(next),
      ),
    );

    // The API client appears shortly after the session (its credentials are
    // read asynchronously): check as soon as it exists rather than at the
    // next retry, which kept "Server unreachable" up for up to 30 seconds
    // after signing in.
    ref.listen<PingServer?>(pingServerProvider, (previous, next) {
      if (previous == null &&
          next != null &&
          _hasAuthenticatedSession &&
          state.status != ServerReachabilityStatus.online) {
        unawaited(_checkReachability());
      }
    });

    ref.listen<AsyncValue<List<ConnectivityResult>>>(connectivityProvider, (
      previous,
      next,
    ) {
      if (!_hasAuthenticatedSession || next.isLoading) {
        return;
      }
      // The network type derives from this same event: a check run inside the
      // notification pass can still read the previous type (cellular drops
      // home from the probe order). Wait for the derived providers, as the
      // config-change path does.
      // Only a move onto Wi-Fi or ethernet is a new network; an interface
      // added or dropped beside a LAN link (VPN, mobile) is the same one.
      bool onLan(AsyncValue<List<ConnectivityResult>>? value) =>
          value?.asData?.value.any(
            (r) =>
                r == ConnectivityResult.wifi ||
                r == ConnectivityResult.ethernet,
          ) ??
          false;
      final joinedLan = onLan(next) && !onLan(previous);
      unawaited(
        Future<void>.microtask(() {
          if (!ref.mounted) return null;
          if (joinedLan && !_isCellularOnly) {
            _networkJoinedAt = ref.read(serverAddressClockProvider)();
          }
          if (_inFlightCheck != null) _networkMoved = true;
          return retryNow();
        }),
      );
      if (_hasAlternate) {
        _armHomeCheck(ref.read(serverAddressHomeFollowUpDelayProvider));
      }
    });

    return const ServerReachabilityState(
      status: ServerReachabilityStatus.checking,
    );
  }

  void _onServerConfigChanged(AsyncValue<ServerConfigModel?> next) {
    if (next.isLoading && !next.hasValue) {
      return;
    }

    final config = next.asData?.value;
    if (config == null) {
      _hasAuthenticatedSession = false;
      _hasUnconfirmedFailure = false;
      _sessionFingerprint = null;
      _addressFingerprint = null;
      _homeRecheckDue = false;
      _transportFailed = false;
      _networkMoved = false;
      _lastSwitchAt = null;
      _networkJoinedAt = null;
      _switchCount = 0;
      _lastSwitchReportedAt = null;
      _dwellOverride = null;
      _cancelTimers();
      state = const ServerReachabilityState(
        status: ServerReachabilityStatus.checking,
      );
      return;
    }

    final fingerprint = _toSessionFingerprint(config);
    final addresses = _toAddressFingerprint(config);
    if (_sessionFingerprint == fingerprint) {
      // Saving a second address (or editing it) changes no sign-in detail but
      // must be probed now.
      if (_addressFingerprint != addresses) {
        _addressFingerprint = addresses;
        _homeRecheckDue = true;
        // The role reseeds to the primary address: the last switch is moot.
        _lastSwitchAt = null;
        _networkJoinedAt = null;
        unawaited(
          Future<void>.microtask(() {
            _syncHomeTimer();
            // Not retryNow: a running check asked the old addresses, so this
            // one is queued even when that check fails for the first time.
            return _checkReachability();
          }),
        );
      }
      return;
    }

    _addressFingerprint = addresses;
    _lastSwitchAt = null;
    _networkJoinedAt = null;
    _switchCount = 0;
    _lastSwitchReportedAt = null;
    _dwellOverride = null;
    _homeRecheckDue = false;
    _transportFailed = false;
    _networkMoved = false;
    _hasAuthenticatedSession = true;
    _hasUnconfirmedFailure = false;
    _sessionFingerprint = fingerprint;
    _cancelTimers();
    state = state.copyWith(
      status: ServerReachabilityStatus.checking,
      consecutiveFailureCount: 0,
      clearErrorMessage: true,
    );
    // The transport config and the active address are derived providers that
    // follow this listener in the same notification pass; with a second
    // address on either side of the change, check once they have caught up.
    if (_hasAlternate || config.alternateUrl != null) {
      unawaited(Future<void>.microtask(_checkReachability));
    } else {
      unawaited(_checkReachability());
    }
  }

  /// Checks the server now, for example from the offline glyph's retry.
  ///
  /// Joins a check that is already running instead of starting another
  /// ping. The status stays as it is until the check finishes, so the
  /// offline glyph stays up while it runs.
  Future<void> retryNow() {
    if (_hasAlternate) _homeRecheckDue = true;
    return _inFlightCheck ?? _checkReachability();
  }

  /// Joins the running check, or starts one. Unlike [retryNow] it asks for no
  /// home re-check, so joining queues no second check that would skip the
  /// confirmation of a first failure.
  Future<void> joinCheck() => _inFlightCheck ?? _checkReachability();

  /// The active client failed to connect. With a second address that may
  /// mean the network changed under us, so check now (joining a running
  /// check); a burst of failures counts once per [_transportFailureWindow].
  /// A single address has nothing to switch to: no extra check.
  ///
  /// Only while online: when nothing answers, the 30 s retry is the check, and
  /// every failing request must not burn the retry banner's limit.
  void onTransportFailure() {
    if (!ref.mounted ||
        !_hasAuthenticatedSession ||
        !_hasAlternate ||
        state.status != ServerReachabilityStatus.online) {
      return;
    }
    final now = ref.read(serverAddressClockProvider)();
    final last = _lastTransportCheckAt;
    if (last != null && now.difference(last) < _transportFailureWindow) return;
    _lastTransportCheckAt = now;
    _transportFailed = true;
    unawaited(_inFlightCheck ?? _checkReachability());
  }

  /// Address switches since the session started, and the last one (diagnostics).
  int get switchCount => _switchCount;
  DateTime? get lastSwitchAt => _lastSwitchReportedAt;

  /// Looks for home now (diagnostics). [dwell] replaces the dwell for the next
  /// check only, so a test can move back without waiting it out.
  Future<void> recheckHome({Duration? dwell}) async {
    // A check already running was started before this request: wait it (and
    // any follow-up it queued) out, then run one that starts after the request.
    while (_inFlightCheck != null) {
      await _inFlightCheck;
    }
    // Without an alternate there is no dwell to override, and an unconsumed
    // value would apply to a later session's first check.
    _dwellOverride = _hasAlternate ? dwell : null;
    await retryNow();
  }

  bool get _hasAlternate =>
      ref.read(serverTransportConfigProvider)?.alternateUrl != null;

  Future<void> _checkReachability() async {
    if (!ref.mounted || !_hasAuthenticatedSession) {
      return;
    }
    if (_isChecking) {
      _pendingCheck = true;
      return;
    }

    // With a second address the check probes the addresses themselves (a
    // dead home address must fail in seconds, not through the client's 15 s
    // connect timeout and retry); the client only follows the chosen role.
    final alternateConfig = _alternateConfig;
    var ping = ref.read(pingServerProvider);
    if (!_hasAuthenticatedSession) {
      return;
    }
    if (alternateConfig == null && ping == null) {
      // No client for the session yet: nothing has been tried, so this is
      // not "unreachable". The pingServerProvider listener checks once the
      // client exists.
      state = state.copyWith(
        status: ServerReachabilityStatus.checking,
        clearErrorMessage: true,
      );
      return;
    }

    if (state.status != ServerReachabilityStatus.offline) {
      _cancelRetryTimer();
    }
    final sessionFingerprint = _sessionFingerprint;
    _isChecking = true;
    final check = Completer<void>();
    _inFlightCheck = check.future;
    var awaitsConfirmation = false;
    try {
      if (alternateConfig != null) {
        if (!await _checkAddresses(alternateConfig, sessionFingerprint)) return;
      } else {
        try {
          await ping!();
        } on Object {
          if (!ref.mounted || sessionFingerprint != _sessionFingerprint) return;
          final currentPing = ref.read(pingServerProvider);
          if (ping == currentPing) rethrow;
          // A retired client's failure says nothing about the current connection.
          if (currentPing == null) return;
          ping = currentPing;
          await ping();
        }
        if (!ref.mounted || sessionFingerprint != _sessionFingerprint) {
          return;
        }
      }
      _publishOnline();
    } on Object catch (error) {
      if (!ref.mounted || sessionFingerprint != _sessionFingerprint) {
        return;
      }
      if (alternateConfig == null && ping != ref.read(pingServerProvider)) {
        // Bound immediate replacement recovery to one follow-up per check.
        _scheduleQuickRetryTimer();
        return;
      }
      final now = ref.read(serverAddressClockProvider)();
      if (state.status != ServerReachabilityStatus.offline &&
          !_hasUnconfirmedFailure) {
        _hasUnconfirmedFailure = true;
        state = state.copyWith(
          status: ServerReachabilityStatus.checking,
          lastCheckedAt: now,
          clearErrorMessage: true,
        );
        _scheduleQuickRetryTimer();
        awaitsConfirmation = true;
        return;
      }
      state = state.copyWith(
        status: ServerReachabilityStatus.offline,
        lastCheckedAt: now,
        lastErrorMessage: _toUserSafeError(error),
        passwordRefused: error is SubsonicAuthException,
        consecutiveFailureCount: state.consecutiveFailureCount + 1,
      );
      _scheduleRetryTimer();
    } finally {
      _isChecking = false;
      _inFlightCheck = null;
      check.complete();
      // A home re-check (or transport failure) reported while this check ran has
      // not been served. After a first failure the quick retry serves it: a
      // check at once would count the same blip as its own confirmation.
      if ((_homeRecheckDue || _transportFailed) &&
          _hasAlternate &&
          !awaitsConfirmation) {
        _pendingCheck = true;
      }
      // The first failure of a check the network moved under says nothing
      // about the new one: ask now, as a first try again.
      if (_networkMoved && awaitsConfirmation && _hasAlternate) {
        _hasUnconfirmedFailure = false;
        _pendingCheck = true;
      }
      _networkMoved = false;
      if (_pendingCheck && ref.mounted) {
        _pendingCheck = false;
        unawaited(_checkReachability());
      }
    }
  }

  void _publishOnline() {
    _hasUnconfirmedFailure = false;
    final now = ref.read(serverAddressClockProvider)();
    state = state.copyWith(
      status: ServerReachabilityStatus.online,
      lastCheckedAt: now,
      lastOnlineAt: now,
      consecutiveFailureCount: 0,
      clearErrorMessage: true,
    );
    _cancelRetryTimer();
    // A single-address config (an alternate was just removed) has no home
    // timer; outside-active with a home address needs one.
    _syncHomeTimer();
  }

  /// Cellular without a VPN: the home address cannot answer.
  bool get _isCellularOnly =>
      ref.read(networkTypeProvider) == NetworkType.cellular &&
      !(ref
              .read(connectivityProvider)
              .asData
              ?.value
              .contains(ConnectivityResult.vpn) ??
          false);

  /// The transport config, when the session has a second address.
  ServerConfigModel? get _alternateConfig {
    final config = ref.read(serverTransportConfigProvider);
    return config?.alternateUrl == null ? null : config;
  }

  /// Finds the address to use and, if it is not the active one, switches to
  /// it before the caller publishes `online` (playback recovery keys on that
  /// publication and must find the client already on the new address).
  /// Returns false when the result is stale (session or addresses changed
  /// while probing; a new check is queued); throws when no address answers.
  ///
  /// Probes start together and the most preferred answer wins, so a home
  /// address that black-holes costs its own window (3 s), not a serial 3 s
  /// plus the outside probe. Failover is immediate; only the voluntary move
  /// from outside back to home waits out the dwell, and joining a new
  /// (non-cellular) network skips it: the dwell guards against flapping on one
  /// network.
  Future<bool> _checkAddresses(
    ServerConfigModel config,
    String? sessionFingerprint,
  ) async {
    final active = ref.read(activeServerAddressProvider);
    final networkType = ref.read(networkTypeProvider);
    final cellularOnly = _isCellularOnly;
    // Cellular-only links cannot reach home: it is never probed there.
    final order = [
      for (final role in addressOrder(config, networkType, vpn: !cellularOnly))
        if (!cellularOnly || role != ServerAddressRole.internal) role,
    ];
    final homeDue = _homeRecheckDue;
    _homeRecheckDue = false;
    final transportFailed = _transportFailed;
    _transportFailed = false;
    final now = ref.read(serverAddressClockProvider)();
    final lastSwitch = _lastSwitchAt;
    final Duration dwell =
        _dwellOverride ?? ref.read(serverAddressDwellProvider);
    _dwellOverride = null;
    final joinedAt = _networkJoinedAt;
    final dwellElapsed =
        lastSwitch == null ||
        (joinedAt != null && joinedAt.isAfter(lastSwitch)) ||
        now.difference(lastSwitch) >= dwell;

    // Which addresses to ask first (all at once, best answer wins). A trigger
    // that says "the network may have changed" (homeDue) also races the
    // other address while home is active: resuming after leaving home must
    // not wait out home's window and then the outside probe, one after the
    // other, inside the 5 s reconcile budget. A failed request does the same,
    // but inside the dwell the active address stays preferred.
    final List<ServerAddressRole> first;
    if (state.status != ServerReachabilityStatus.online ||
        !order.contains(active) ||
        (homeDue && (active == ServerAddressRole.internal || dwellElapsed)) ||
        (transportFailed && dwellElapsed)) {
      first = order;
    } else if (transportFailed) {
      first = [active, ...order.where((role) => role != active)];
    } else {
      first = [active];
    }
    if (homeDue &&
        active != ServerAddressRole.internal &&
        order.contains(ServerAddressRole.internal) &&
        !dwellElapsed) {
      // The dwell keeps us outside for now; look again when it has passed.
      if (_homeFollowUp == null) {
        _armHomeCheck(dwell - now.difference(lastSwitch));
      }
    }

    final urls = {for (final role in order) role: urlFor(config, role)};
    final auth = SubsonicAuthConfig(
      username: config.username,
      password: config.password,
      apiVersion: config.apiVersion,
      authType: config.useLegacyAuth
          ? SubsonicAuthType.legacyPassword
          : SubsonicAuthType.token,
    );
    final probe = ref.read(serverAddressProbeProvider);
    // The primary address defines the server; another address gets the
    // credentials only if it shows the same fingerprint, and never when none
    // is stored (see probeServerAddress).
    final primary = primaryRole(config);
    final stored = storedServerFingerprint(
      ref.read(serverConfigStateProvider).asData?.value?.capabilitiesJson,
    );
    final results = <ServerAddressRole, bool>{};
    Future<ServerFingerprint?> ask(ServerAddressRole role) {
      if (role != primary && stored == null) return Future.value();
      final window = probeTimeoutsFor(role);
      return probe(
            urls[role]!,
            auth,
            connect: window.connect,
            receive: window.receive,
            expected: role == primary ? null : stored,
          )
          // A black hole answers neither connect nor receive timeout.
          .timeout(window.receive)
          .onError<Object>((_, _) => null)
          .then((shown) {
            results[role] = shown != null;
            return shown;
          });
    }

    Future<(ServerAddressRole, ServerFingerprint)?> firstReachable(
      List<ServerAddressRole> roles,
    ) async {
      final answers = {for (final role in roles) role: ask(role)};
      for (final role in roles) {
        final shown = await answers[role];
        if (shown != null) return (role, shown);
      }
      return null;
    }

    final found =
        await firstReachable(first) ??
        await firstReachable(
          order.where((role) => !first.contains(role)).toList(),
        );
    final winner = found?.$1;
    // One line per check settles, on a device, which trigger moved us where.
    AppLogger.info(
      'Address check: network=${networkType.name} cellularOnly=$cellularOnly '
      'active=${active.name} homeDue=$homeDue transportFailed=$transportFailed '
      'dwellElapsed=$dwellElapsed order=${order.map((r) => r.name).join(',')} '
      'asked=${first.map((r) => r.name).join(',')} '
      'results=${results.entries.map((e) => '${e.key.name}:${e.value ? 'ok' : 'miss'}').join(',')} '
      'winner=${winner?.name ?? 'none'}',
    );

    final current = ref.mounted
        ? ref.read(serverTransportConfigProvider)
        : null;
    if (!ref.mounted ||
        sessionFingerprint != _sessionFingerprint ||
        current == null ||
        (winner != null && urlFor(current, winner) != urls[winner])) {
      // The session or an address changed meanwhile: this answer is about a
      // different server or address. Ask again with the current config.
      _pendingCheck = true;
      return false;
    }
    if (winner == null) {
      throw const SubsonicConnectionException('No server address answered.');
    }
    if (winner == primary &&
        canIdentifyServer(found!.$2) &&
        found.$2 != stored) {
      unawaited(_rememberFingerprint(config.id!, found.$2));
    }
    if (winner != active) {
      ref.read(activeServerAddressProvider.notifier).use(winner);
      _lastSwitchAt = now;
      _switchCount++;
      _lastSwitchReportedAt = now;
      AppLogger.info('Address switch: ${active.name} -> ${winner.name}');
      // Rebuild the client on the new address now, not at its next reader.
      ref.read(subsonicApiProvider);
    }
    return true;
  }

  Future<void> _rememberFingerprint(
    int serverId,
    ServerFingerprint fingerprint,
  ) async {
    final repository = ref.read(serverConfigRepositoryProvider);
    try {
      await repository.saveServerFingerprint(serverId, fingerprint);
    } on Object {
      // Not stored: the home address stays refused until the next contact.
      AppLogger.warning('Could not store the server fingerprint.');
    }
  }

  /// One more home check after [delay]: a connectivity change (the LAN route
  /// may not be ready at the event) or the end of the dwell.
  void _armHomeCheck(Duration delay) {
    _homeFollowUp?.cancel();
    _homeFollowUp = Timer(delay, () {
      _homeFollowUp = null;
      _lookForHome();
    });
  }

  /// A home timer fired. While a first failure waits for its quick retry,
  /// that retry looks for home: a check now would confirm the failure early.
  void _lookForHome() {
    _homeRecheckDue = true;
    if (_hasUnconfirmedFailure &&
        state.status == ServerReachabilityStatus.checking) {
      return;
    }
    unawaited(joinCheck());
  }

  /// While outside is active and home exists, look for home periodically.
  /// Cellular-only links cannot reach home; a backgrounded app that is not
  /// playing has nobody to benefit.
  void _syncHomeTimer() {
    final wanted =
        _hasAuthenticatedSession &&
        _hasAlternate &&
        ref.read(activeServerAddressProvider) == ServerAddressRole.external;
    if (!wanted) {
      _homeTimer?.cancel();
      _homeTimer = null;
      return;
    }
    _homeTimer ??= Timer.periodic(
      ref.read(serverAddressHomeRecheckIntervalProvider),
      (_) {
        final visible =
            ref.read(librarySyncForegroundProvider) ||
            (ref.read(audioHandlerProvider)?.snapshot.defersBackgroundSync ??
                false);
        if (_isCellularOnly || !visible) return;
        _lookForHome();
      },
    );
  }

  String _toSessionFingerprint(ServerConfigModel config) {
    return '${config.url}|${config.username}|${config.apiVersion}|${config.useLegacyAuth}';
  }

  String _toAddressFingerprint(ServerConfigModel config) {
    return '${config.alternateUrl}|${config.alternateIsInternal}';
  }

  void _scheduleQuickRetryTimer() {
    _cancelRetryTimer();
    _retryTimer = Timer(ref.read(reachabilityQuickRetryIntervalProvider), () {
      _retryTimer = null;
      unawaited(_checkReachability());
    });
  }

  void _scheduleRetryTimer() {
    if (_retryTimer != null) {
      return;
    }

    final interval = ref.read(reachabilityRetryIntervalProvider);
    _retryTimer = Timer.periodic(interval, (_) {
      unawaited(_checkReachability());
    });
  }

  void _cancelRetryTimer() {
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  void _cancelTimers() {
    _cancelRetryTimer();
    _homeTimer?.cancel();
    _homeTimer = null;
    _homeFollowUp?.cancel();
    _homeFollowUp = null;
  }

  String _toUserSafeError(Object error) {
    return switch (error) {
      SubsonicConnectionException() => 'Could not reach the server.',
      SubsonicAuthException() => 'Authentication failed.',
      SubsonicApiException() => 'Server request failed.',
      _ => 'Could not reach the server.',
    };
  }
}
