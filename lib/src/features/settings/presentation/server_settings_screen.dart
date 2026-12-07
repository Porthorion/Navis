import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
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
import 'package:navis/src/features/auth/presentation/second_address_role_chooser.dart';
import 'package:navis/src/features/auth/presentation/server_url_validation.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';

class ServerSettingsScreen extends ConsumerStatefulWidget {
  const new({this.focus, super.key});

  /// The row to scroll to and highlight, from a search result.
  final SettingsSearchItem? focus;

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
        automaticallyImplyLeading: !desktopMode && !settingsInPane(context),
        leading: desktopMode && !settingsInPane(context)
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

            return SettingsFocusScope(
              focus: widget.focus,
              child: SafeArea(
                bottom: false,
                child: SettingsPageWidth(
                  child: DockInsetBuilder(
                    builder: (context, dockInset) => SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(
                        desktopMode ? 24 : 16,
                        desktopMode ? 24 : 16,
                        desktopMode ? 24 : 16,
                        16 + dockInset,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: SettingsColumns.split(context, <Widget>[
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
                          SettingsSearchTarget(
                            item: SettingsSearchItem.serverConnection,
                            child: Card(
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
                                          label:
                                              role == ServerAddressRole.internal
                                              ? l10n.loginRoleHome
                                              : l10n.loginRoleOutside,
                                          value: urlFor(config, role),
                                          badges: <Widget>[
                                            if (role == activeRole)
                                              _AddressStatusChip(
                                                label: l10n
                                                    .serverSettingsAddressInUse,
                                                icon: Icons.link,
                                                tonal: true,
                                              ),
                                            if (_addressStatus[role]
                                                case final status?)
                                              _AddressStatusChip(
                                                label: switch (status) {
                                                  AddressProbeStatus.ok =>
                                                    l10n.serverSettingsAddressReachable,
                                                  AddressProbeStatus
                                                      .authFailed =>
                                                    l10n.serverSettingsAddressSignInFailed,
                                                  AddressProbeStatus
                                                      .differentServer =>
                                                    l10n.serverSettingsAddressDifferentServer,
                                                  AddressProbeStatus
                                                      .unverified =>
                                                    l10n.serverSettingsAddressUnverified,
                                                  _ =>
                                                    l10n.serverSettingsAddressNotReachable,
                                                },
                                                icon:
                                                    status ==
                                                        AddressProbeStatus.ok
                                                    ? Icons.check_circle_outline
                                                    : Icons.error_outline,
                                                isError:
                                                    status ==
                                                    AddressProbeStatus
                                                        .authFailed,
                                              ),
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
                                      alignment:
                                          AlignmentDirectional.centerStart,
                                      child: TextButton(
                                        style: TextButton.styleFrom(
                                          minimumSize: const Size(0, 48),
                                          padding: EdgeInsets.zero,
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
                        ]),
                      ),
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
    // Desktop keeps a dialog; phones use the app's sheet.
    final changed = isDesktopRuntime
        ? await showDialog<bool>(
            context: context,
            builder: (_) => _SecondAddressForm(config: config, sheet: false),
          )
        : await showNavisModalSheet<bool>(
            context: context,
            isScrollControlled: true,
            showDragHandle: true,
            useSafeArea: true,
            builder: (_) => _SecondAddressForm(config: config, sheet: true),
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
      second = (status: AddressProbeStatus.unverified, fingerprint: null);
    } else {
      second = await ask(secondUrl, secondRole, fingerprint);
    }
  }
  return (first: first, second: second);
}

class _SecondAddressForm extends ConsumerStatefulWidget {
  const new({required this.config, required this.sheet});

  final ServerConfigModel config;

  /// A bottom sheet on phones, a dialog on desktop.
  final bool sheet;

  @override
  ConsumerState<_SecondAddressForm> createState() => _SecondAddressFormState();
}

class _SecondAddressFormState extends ConsumerState<_SecondAddressForm> {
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
    final cancel = TextButton(
      onPressed: _busy ? null : () => Navigator.of(context).pop(false),
      child: Text(l10n.cancelAction),
    );
    final save = FilledButton(
      onPressed: _busy ? null : () => _save(l10n),
      child: Text(l10n.commonSave),
    );
    final form = Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            l10n.loginSecondAddressHelp,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          SecondAddressRoleChooser(
            isHome: _isHome,
            onChanged: _busy ? null : (home) => setState(() => _isHome = home),
          ),
          const SizedBox(height: 8),
          TextFormField(
            key: const ValueKey<String>('secondAddressField'),
            controller: _controller,
            autofocus: !widget.sheet,
            decoration: InputDecoration(
              labelText: l10n.loginSecondAddressLabel,
              hintText: secondAddressHint(isHome: _isHome),
              floatingLabelBehavior: FloatingLabelBehavior.always,
              errorText: _error,
              errorMaxLines: 3,
            ),
            keyboardType: TextInputType.url,
            autocorrect: false,
            enableSuggestions: false,
            enabled: !_busy,
            onChanged: (_) => setState(() => _error = null),
            validator: (value) => value == null || value.trim().isEmpty
                ? l10n.loginValidationServerUrlRequired
                : validateAlternateServerUrl(value, config.url, l10n),
          ),
          InsecureHttpWarning(_controller.text),
          const SizedBox(height: 16),
          Text(
            _isHome
                ? l10n.serverSettingsYourOutsideAddressLabel
                : l10n.serverSettingsYourHomeAddressLabel,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Text(config.url, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 4),
          Text(
            l10n.serverSettingsFirstAddressNote,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
    final actions = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (config.alternateUrl != null)
          TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 48),
              padding: const EdgeInsetsDirectional.only(end: 12),
              foregroundColor: theme.colorScheme.error,
            ),
            onPressed: _busy ? null : _remove,
            child: Semantics(
              label: l10n.loginRemoveSecondAddress,
              excludeSemantics: true,
              child: Text(l10n.commonRemove),
            ),
          ),
        Expanded(
          child: Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: <Widget>[cancel, save],
          ),
        ),
      ],
    );
    // Back and barrier taps wait for a running save or remove to finish.
    // ponytail: a drag on the sheet still closes it mid-save (Flutter pops
    // drags directly); the card's chips then stay stale until re-tested.
    if (!widget.sheet) {
      return PopScope(
        canPop: !_busy,
        child: AlertDialog(
          title: Text(l10n.loginSecondAddressTitle),
          scrollable: true,
          content: form,
          actions: <Widget>[actions],
        ),
      );
    }
    return PopScope(
      canPop: !_busy,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              l10n.loginSecondAddressTitle,
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            form,
            const SizedBox(height: 16),
            actions,
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Shared internal widgets
// ─────────────────────────────────────────────────────────────────────────────

class _ServerInfoRow extends StatelessWidget {
  const new({required this.label, required this.value, this.badges = const []});

  final String label;
  final String value;

  /// Status chips under the value ("In use", "Reachable", ...).
  final List<Widget> badges;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Label above value: a URL gets the full width instead of a 60% column.
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Text(value, style: theme.textTheme.bodyMedium),
          if (badges.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(spacing: 8, runSpacing: 4, children: badges),
            ),
        ],
      ),
    );
  }
}

/// Compact status badge: tonal colour plus icon plus text, never colour alone.
class _AddressStatusChip extends StatelessWidget {
  const new({
    required this.label,
    required this.icon,
    this.isError = false,
    this.tonal = false,
  });

  final String label;
  final IconData icon;

  /// Sign-in failed: the only error-coloured chip.
  final bool isError;

  /// "In use": the one chip that stands out. Others are neutral outlines.
  final bool tonal;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ink = isError
        ? cs.onErrorContainer
        : tonal
        ? cs.onSecondaryContainer
        : cs.onSurfaceVariant;
    return Chip(
      avatar: Icon(icon, size: 16, color: ink),
      label: Text(label),
      labelStyle: Theme.of(context).textTheme.labelMedium?.copyWith(color: ink),
      backgroundColor: isError
          ? cs.errorContainer
          : tonal
          ? cs.secondaryContainer
          : Colors.transparent,
      side: isError || tonal ? BorderSide.none : BorderSide(color: cs.outline),
      visualDensity: VisualDensity.compact,
    );
  }
}
