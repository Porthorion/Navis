import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/navis_section_header.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';
import 'package:navis/src/features/auth/data/server_address_probe.dart';
import 'package:navis/src/features/auth/data/server_connection_service.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_fingerprint.dart';
import 'package:navis/src/features/auth/presentation/active_server_address_provider.dart';
import 'package:navis/src/features/auth/presentation/login_screen.dart'
    show InsecureHttpWarning;
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/sign_out_phase_text.dart';
import 'package:navis/src/features/auth/presentation/server_connection_provider.dart';
import 'package:navis/src/features/auth/presentation/server_url_validation.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';

class ServerSettingsScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<ServerSettingsScreen> createState() =>
      _ServerSettingsScreenState();
}

class _ServerSettingsScreenState extends ConsumerState<ServerSettingsScreen> {
  bool _isTestingConnection = false;
  bool _isSigningOut = false;

  /// What "Test connection" found per address, until the addresses change.
  Map<ServerAddressRole, AddressProbeStatus> _addressStatus = const {};

  bool get _isBusy => _isTestingConnection || _isSigningOut;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final configAsync = ref.watch(serverConfigStateProvider);
    final transition = ref.watch(sessionTransitionProvider);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;
    final activeRole = ref.watch(activeServerAddressProvider);
    final sectionGap = desktopMode
        ? const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(),
          )
        : const SizedBox(height: 12);

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !desktopMode,
        leading: desktopMode
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                icon: const Icon(Icons.arrow_back),
                onPressed: () =>
                    NavService.back(context, fallback: AppRoutes.settings),
              )
            : null,
        title: Text(l10n.serverSettingsTitle),
      ),
      body: Theme(
        data: desktopMode
            ? theme.copyWith(
                cardTheme: const CardThemeData(
                  color: Colors.transparent,
                  elevation: 0,
                  margin: EdgeInsets.zero,
                  shadowColor: Colors.transparent,
                  surfaceTintColor: Colors.transparent,
                  shape: RoundedRectangleBorder(),
                ),
              )
            : theme,
        child: configAsync.when(
          data: (config) {
            if (config == null) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    l10n.serverSettingsNotAuthenticated,
                    textAlign: TextAlign.center,
                  ),
                ),
              );
            }

            final testConnectionAction = FilledButton.tonal(
              style: NavisColorStyleData.tonalStyleOf(context),
              onPressed: _isBusy ? null : () => _testConnection(config),
              child: _isTestingConnection
                  ? const SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(l10n.serverSettingsTestConnection),
            );
            final signOutAction = FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: cs.error,
                foregroundColor: cs.onError,
              ),
              onPressed: _isBusy
                  ? null
                  : () => _showSignOutConfirmation(context),
              child: _isSigningOut
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        SizedBox(
                          height: 18,
                          width: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: cs.onError,
                          ),
                        ),
                        if (transition.phaseText(l10n)
                            case final phase?) ...<Widget>[
                          const SizedBox(width: 12),
                          Flexible(child: Text(phase)),
                        ],
                      ],
                    )
                  : Text(l10n.serverSettingsSignOut),
            );

            return SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1040),
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      desktopMode ? 24 : 16,
                      desktopMode ? 24 : 16,
                      desktopMode ? 24 : 16,
                      16,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        // ── Server section ──────────────────────────────────────
                        NavisSectionHeader(
                          title: l10n.configurationServerSection,
                          compact: true,
                          maxLines: null,
                          padding: const EdgeInsetsDirectional.only(
                            start: 4,
                            bottom: 2,
                          ),
                        ),
                        const SizedBox(height: 8),

                        // Connection info card
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  l10n.serverSettingsCurrentConnection,
                                  style: theme.textTheme.titleMedium,
                                ),
                                const SizedBox(height: 12),
                                if (config.alternateUrl == null)
                                  _ServerInfoRow(
                                    label: l10n.serverSettingsUrlLabel,
                                    value: config.url,
                                  )
                                else
                                  for (final role in const [
                                    ServerAddressRole.internal,
                                    ServerAddressRole.external,
                                  ])
                                    _ServerInfoRow(
                                      label: role == ServerAddressRole.internal
                                          ? l10n.loginRoleHome
                                          : l10n.loginRoleOutside,
                                      value: urlFor(config, role),
                                      notes: <String>[
                                        if (role == activeRole)
                                          l10n.serverSettingsAddressInUse,
                                        if (_addressStatus[role]
                                            case final status?)
                                          switch (status) {
                                            AddressProbeStatus.ok =>
                                              l10n.serverSettingsAddressReachable,
                                            AddressProbeStatus.authFailed =>
                                              l10n.serverSettingsAddressSignInFailed,
                                            _ =>
                                              l10n.serverSettingsAddressNotReachable,
                                          },
                                      ],
                                    ),
                                _ServerInfoRow(
                                  label: l10n.serverSettingsUsernameLabel,
                                  value: config.username,
                                ),
                                if (config.name != null)
                                  _ServerInfoRow(
                                    label: l10n.serverSettingsNameLabel,
                                    value: config.name!,
                                  ),
                                _ServerInfoRow(
                                  label: l10n.serverSettingsApiVersionLabel,
                                  value: config.apiVersion,
                                ),
                                _ServerInfoRow(
                                  label: l10n.serverSettingsAuthModeLabel,
                                  value: config.useLegacyAuth
                                      ? l10n.serverSettingsAuthModeLegacy
                                      : l10n.serverSettingsAuthModeToken,
                                ),
                                Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: TextButton(
                                    style: TextButton.styleFrom(
                                      minimumSize: const Size(0, 48),
                                    ),
                                    onPressed: _isBusy
                                        ? null
                                        : () => _editSecondAddress(config),
                                    child: Text(
                                      config.alternateUrl == null
                                          ? l10n.serverSettingsAddSecondAddress
                                          : l10n.serverSettingsEditSecondAddress,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (isInsecureRemoteHttpUrl(config.url)) ...<Widget>[
                          const SizedBox(height: 8),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Icon(
                                Icons.lock_open_outlined,
                                size: 16,
                                color: cs.tertiary,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  config.useLegacyAuth
                                      ? l10n.serverSettingsHttpLegacyReminder
                                      : l10n.serverSettingsHttpReminder,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                        sectionGap,

                        if (desktopMode) ...<Widget>[
                          Wrap(
                            spacing: 12,
                            runSpacing: 8,
                            children: <Widget>[
                              testConnectionAction,
                              signOutAction,
                            ],
                          ),
                        ] else ...<Widget>[
                          testConnectionAction,
                          sectionGap,
                          signOutAction,
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                l10n.serverSettingsLoadError,
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _testConnection(ServerConfigModel config) async {
    final l10n = AppLocalizations.of(context)!;
    setState(() => _isTestingConnection = true);
    try {
      if (config.alternateUrl case final second?) {
        final checked = await _checkAddresses(
          ref.read(serverConnectionServiceProvider),
          config,
          second,
          opposite(primaryRole(config)),
          // A server upgrade must not leave the stored fingerprint stale.
          onIdentified: ref
              .read(serverConfigProvider.notifier)
              .saveServerFingerprint,
        );
        if (!mounted) return;
        setState(
          () => _addressStatus = {
            primaryRole(config): checked.first.status,
            opposite(primaryRole(config)): checked.second!.status,
          },
        );
        return;
      }
      final result = await ref
          .read(serverConnectionServiceProvider)
          .probe(
            url: config.url,
            username: config.username,
            password: config.password,
          );
      if (!mounted) return;
      showAppNotice(
        context,
        message: l10n.loginTestConnectionSuccess(result.apiVersion),
        level: AppNoticeLevel.success,
      );
    } on Object catch (error) {
      if (!mounted) return;
      showAppNotice(
        context,
        message: _toUserMessage(error, l10n),
        level: AppNoticeLevel.error,
      );
    } finally {
      if (mounted) setState(() => _isTestingConnection = false);
    }
  }

  Future<void> _editSecondAddress(ServerConfigModel config) async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => _SecondAddressDialog(config: config),
    );
    if ((changed ?? false) && mounted) {
      setState(() => _addressStatus = const {});
    }
  }

  Future<void> _showSignOutConfirmation(BuildContext context) async {
    final l10n = AppLocalizations.of(context)!;
    final action = await showDialog<_SignOutAction>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.serverSettingsSignOutConfirmTitle),
        content: Text(l10n.serverSettingsSignOutConfirmMessage),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.cancelAction),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(_SignOutAction.keepData),
            child: Text(l10n.serverSettingsSignOutKeepData),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () =>
                Navigator.of(dialogContext).pop(_SignOutAction.wipeData),
            child: Text(l10n.serverSettingsSignOutWipeData),
          ),
        ],
      ),
    );

    if (action == null) return;
    await _signOut(wipeLocalData: action == _SignOutAction.wipeData);
  }

  Future<void> _signOut({required bool wipeLocalData}) async {
    final l10n = AppLocalizations.of(context)!;
    setState(() => _isSigningOut = true);
    try {
      await ref
          .read(signOutServiceProvider)
          .signOut(wipeLocalData: wipeLocalData);
      await ref.read(serverConfigProvider.notifier).refresh();
      if (!mounted) return;
      showAppNotice(
        context,
        message: wipeLocalData
            ? l10n.serverSettingsSignOutWipeSuccess
            : l10n.serverSettingsSignOutSuccess,
        level: AppNoticeLevel.info,
      );
      context.go(AppRoutes.login);
    } on Object {
      if (!mounted) return;
      showAppNotice(
        context,
        message: l10n.serverSettingsSignOutError,
        level: AppNoticeLevel.error,
      );
    } finally {
      if (mounted) setState(() => _isSigningOut = false);
    }
  }

  String _toUserMessage(Object error, AppLocalizations l10n) {
    return switch (error) {
      SubsonicAuthException() => l10n.loginErrorAuthentication,
      SubsonicConnectionException() => l10n.loginErrorConnection,
      SubsonicApiException(:final message) => message,
      _ => l10n.loginErrorUnknown,
    };
  }
}

enum _SignOutAction { keepData, wipeData }

ServerAddressRole opposite(ServerAddressRole role) =>
    role == ServerAddressRole.internal
    ? ServerAddressRole.external
    : ServerAddressRole.internal;

/// The first address identifies the server; the second is only contacted with
/// credentials when its fingerprint matches (the fresh one from the first
/// address, else the stored one). `second` is null in the result only when no
/// second address was given, and "not contacted" reads as unreachable.
Future<({AddressProbeOutcome first, AddressProbeOutcome? second})>
_checkAddresses(
  ServerConnectionService service,
  ServerConfigModel config,
  String? secondUrl,
  ServerAddressRole secondRole, {
  Future<void> Function(ServerFingerprint)? onIdentified,
}) async {
  Future<AddressProbeOutcome> ask(
    String url,
    ServerAddressRole role,
    ServerFingerprint? expected,
  ) => service.checkAddress(
    url: url,
    username: config.username,
    password: config.password,
    apiVersion: config.apiVersion,
    useLegacyAuth: config.useLegacyAuth,
    role: role,
    expected: expected,
  );
  // The identity address is probed with the outside window: with no second
  // address yet, `primaryRole` cannot tell a public address from a home one.
  final first = await ask(config.url, ServerAddressRole.external, null);
  final shown = first.status == AddressProbeStatus.ok
      ? first.fingerprint
      : null;
  if (shown != null && canIdentifyServer(shown)) {
    await onIdentified?.call(shown);
  }
  final fingerprint = [
    shown,
    storedServerFingerprint(config.capabilitiesJson),
  ].nonNulls.where(canIdentifyServer).firstOrNull;
  AddressProbeOutcome? second;
  if (secondUrl != null) {
    if (fingerprint == null) {
      second = (status: AddressProbeStatus.unreachable, fingerprint: null);
    } else {
      second = await ask(secondUrl, secondRole, fingerprint);
    }
  }
  return (first: first, second: second);
}

class _SecondAddressDialog extends ConsumerStatefulWidget {
  const new({required this.config});

  final ServerConfigModel config;

  @override
  ConsumerState<_SecondAddressDialog> createState() =>
      _SecondAddressDialogState();
}

class _SecondAddressDialogState extends ConsumerState<_SecondAddressDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _controller = TextEditingController(
    text: widget.config.alternateUrl ?? '',
  );

  /// True = the second address is the home network.
  late bool _isHome = widget.config.alternateUrl != null
      ? widget.config.alternateIsInternal
      : !looksInternal(parseServerUrl(widget.config.url)?.host ?? '');
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save(AppLocalizations l10n) async {
    if (_busy || !(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final url = normalizeServerUrl(_controller.text);
      final checked = await _checkAddresses(
        ref.read(serverConnectionServiceProvider),
        widget.config,
        url,
        _isHome ? ServerAddressRole.internal : ServerAddressRole.external,
      );
      final refusal = secondAddressRefusal(checked.second!.status, l10n);
      if (refusal != null) {
        if (mounted) setState(() => _error = refusal);
        return;
      }
      final shown = checked.first.status == AddressProbeStatus.ok
          ? checked.first.fingerprint
          : null;
      final fingerprint = shown != null && canIdentifyServer(shown)
          ? shown
          : null;
      await ref
          .read(serverConfigProvider.notifier)
          .updateAlternateAddress(
            url,
            isInternal: _isHome,
            fingerprint: fingerprint,
          );
      if (mounted) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    setState(() => _busy = true);
    try {
      await ref
          .read(serverConfigProvider.notifier)
          .updateAlternateAddress(null, isInternal: false);
      if (mounted) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final config = widget.config;
    return AlertDialog(
      title: Text(l10n.loginSecondAddressTitle),
      scrollable: true,
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _ServerInfoRow(
              label: _isHome ? l10n.loginRoleOutside : l10n.loginRoleHome,
              value: config.url,
              notes: <String>[l10n.serverSettingsFirstAddressNote],
            ),
            Text(
              l10n.loginSecondAddressRoleLabel,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            SegmentedButton<bool>(
              style: SegmentedButton.styleFrom(minimumSize: const Size(0, 48)),
              segments: <ButtonSegment<bool>>[
                ButtonSegment<bool>(
                  value: true,
                  label: Text(l10n.loginRoleHome),
                ),
                ButtonSegment<bool>(
                  value: false,
                  label: Text(l10n.loginRoleOutside),
                ),
              ],
              selected: <bool>{_isHome},
              onSelectionChanged: _busy
                  ? null
                  : (picked) => setState(() => _isHome = picked.first),
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey<String>('secondAddressField'),
              controller: _controller,
              autofocus: true,
              decoration: InputDecoration(
                labelText: l10n.loginSecondAddressLabel,
                prefixIcon: const Icon(Icons.dns_outlined),
                errorText: _error,
                errorMaxLines: 3,
              ),
              keyboardType: TextInputType.url,
              enabled: !_busy,
              onChanged: (_) => setState(() => _error = null),
              validator: (value) => value == null || value.trim().isEmpty
                  ? l10n.loginValidationServerUrlRequired
                  : validateAlternateServerUrl(value, config.url, l10n),
            ),
            InsecureHttpWarning(_controller.text),
            const SizedBox(height: 8),
            Text(l10n.loginSecondAddressHelp, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(l10n.cancelAction),
        ),
        if (config.alternateUrl != null)
          TextButton(
            onPressed: _busy ? null : _remove,
            child: Semantics(
              label: l10n.loginRemoveSecondAddress,
              excludeSemantics: true,
              child: Text(l10n.commonRemove),
            ),
          ),
        FilledButton(
          onPressed: _busy ? null : () => _save(l10n),
          child: Text(l10n.commonSave),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Shared internal widgets
// ─────────────────────────────────────────────────────────────────────────────

class _ServerInfoRow extends StatelessWidget {
  const new({required this.label, required this.value, this.notes = const []});

  final String label;
  final String value;

  /// Short status lines under the value ("In use", "Reachable", ...).
  final List<String> notes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // Natural width, capped so a long label at large text scales wraps
          // instead of overflowing (no LayoutBuilder: dialogs ask for
          // intrinsic widths).
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.4,
            ),
            child: Text(
              '$label: ',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(value, style: theme.textTheme.bodyMedium),
                for (final note in notes)
                  Text(
                    note,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
