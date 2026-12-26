import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/common_widgets/confirm_dialog.dart';
import 'package:navis/src/common_widgets/status_card.dart';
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
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/features/settings/presentation/settings_collapsible_group.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/routing/offline_glyph.dart';

class ServerSettingsScreen extends ConsumerStatefulWidget {
  const new({this.focus, this.focusOpt, super.key});

  /// The row to scroll to and highlight, from a search result.
  final SettingsSearchItem? focus;
  final String? focusOpt;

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

    return Scaffold(
      appBar: AppBar(
        actions: const <Widget>[OfflineGlyph()],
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
      body: configAsync.when(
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
          final signOutAction = SettingsSearchTarget(
            item: SettingsSearchItem.signOut,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: cs.error,
                side: BorderSide(color: cs.error),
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
                            color: cs.error,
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
            ),
          );
          final hasSecond = config.alternateUrl != null;
          final secondRole = opposite(primaryRole(config));
          final fingerprint = storedServerFingerprint(config.capabilitiesJson);
          // "Navidrome 0.55.0" only when the server named both; else the host
          // alone.
          final type = fingerprint?.type;
          final version = fingerprint?.serverVersion;
          final serverKind = type == null || version == null
              ? null
              : '${type[0].toUpperCase()}${type.substring(1)} $version';

          return SettingsFocusScope(
            focus: widget.focus,
            opt: widget.focusOpt,
            child: SafeArea(
              bottom: false,
              child: SettingsPageWidth(
                fill: settingsTwoColumns(context),
                child: DockInsetBuilder(
                  builder: (context, dockInset) => SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      desktopMode ? 8 : 0,
                      8,
                      desktopMode ? 8 : 0,
                      16 + dockInset,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: SettingsColumns.split(context, <Widget>[
                        SettingsSearchTarget(
                          item: SettingsSearchItem.serverConnection,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              // ── Status hero: server, connection, test
                              Card(
                                key: const ValueKey<String>('server-hero'),
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Text(
                                        config.name ??
                                            parseServerUrl(config.url)?.host ??
                                            config.url,
                                        style: theme.textTheme.headlineSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w600,
                                              color: cs.onSurface,
                                            ),
                                      ),
                                      if (serverKind != null &&
                                          serverKind.isNotEmpty)
                                        Text(
                                          serverKind,
                                          style: _valueStyle(theme),
                                        ),
                                      if (hasSecond) ...<Widget>[
                                        const SizedBox(height: 12),
                                        Row(
                                          children: <Widget>[
                                            Icon(
                                              Icons.circle,
                                              size: 10,
                                              color: cs.primary,
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Text(
                                                l10n.serverSettingsConnectedVia(
                                                  _roleLabel(l10n, activeRole),
                                                ),
                                                style:
                                                    theme.textTheme.bodyLarge,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                      const SizedBox(height: 12),
                                      Center(child: testConnectionAction),
                                    ],
                                  ),
                                ),
                              ),
                              if (isInsecureRemoteHttpUrl(
                                config.url,
                              )) ...<Widget>[
                                const SizedBox(height: 8),
                                StatusCard(
                                  glyph: Icon(
                                    Icons.lock_open_outlined,
                                    size: 20,
                                    color: cs.tertiary,
                                  ),
                                  title: config.useLegacyAuth
                                      ? l10n.serverSettingsHttpLegacyReminder
                                      : l10n.serverSettingsHttpReminder,
                                ),
                              ],
                              // ── Addresses
                              AppearanceHeading(
                                title: l10n.serverSettingsAddressesSection,
                                level: AppearanceHeadingLevel.section,
                              ),
                              if (!hasSecond)
                                _AddressRow(
                                  role: primaryRole(config),
                                  label: l10n.serverSettingsUrlLabel,
                                  url: config.url,
                                  status: _addressStatus[primaryRole(config)],
                                  testing: _isTestingConnection,
                                  l10n: l10n,
                                )
                              else
                                for (final role in const [
                                  ServerAddressRole.internal,
                                  ServerAddressRole.external,
                                ])
                                  _AddressRow(
                                    role: role,
                                    label: _roleLabel(l10n, role),
                                    url: urlFor(config, role),
                                    status: _addressStatus[role],
                                    testing: _isTestingConnection,
                                    inUse: role == activeRole,
                                    onEdit: role == secondRole && !_isBusy
                                        ? () => _editSecondAddress(config)
                                        : null,
                                    l10n: l10n,
                                  ),
                              if (!hasSecond)
                                ListTile(
                                  key: const ValueKey<String>(
                                    'server-second-address',
                                  ),
                                  contentPadding:
                                      const EdgeInsetsDirectional.symmetric(
                                        horizontal: 16,
                                      ),
                                  enabled: !_isBusy,
                                  onTap: () => _editSecondAddress(config),
                                  leading: Icon(Icons.add, color: cs.primary),
                                  title: Text(
                                    l10n.serverSettingsAddSecondAddress,
                                    style: TextStyle(color: cs.primary),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SettingsColumnBreak(),
                        // ── Account
                        AppearanceHeading(
                          title: l10n.serverSettingsAccountSection,
                          level: AppearanceHeadingLevel.section,
                        ),
                        _ServerInfoRow(
                          label: l10n.serverSettingsUsernameLabel,
                          value: config.username,
                        ),
                        const SizedBox(height: 8),
                        // API version and auth mode: facts for troubleshooting.
                        SettingsSearchTarget(
                          item: SettingsSearchItem.technicalDetails,
                          child: SettingsCollapsibleGroup(
                            leading: const Icon(Icons.info_outline),
                            title: l10n.serverSettingsTechnicalDetails,
                            buildCollapsed: false,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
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
                              ],
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
                          child: signOutAction,
                        ),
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
    );
  }

  String _roleLabel(AppLocalizations l10n, ServerAddressRole role) =>
      role == ServerAddressRole.internal
      ? l10n.loginRoleHome
      : l10n.loginRoleOutside;

  Future<void> _testConnection(ServerConfigModel config) async {
    final l10n = AppLocalizations.of(context)!;
    setState(() {
      _isTestingConnection = true;
      _addressStatus = const {};
    });
    try {
      if (config.alternateUrl case final second?) {
        final notifier = ref.read(serverConfigProvider.notifier);
        final checked = await _checkAddresses(
          ref.read(serverConnectionServiceProvider),
          config,
          second,
          opposite(primaryRole(config)),
          // A server upgrade must not leave the stored fingerprint stale.
          onIdentified: (shown) =>
              notifier.saveServerFingerprint(config.id!, shown),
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
      await ref
          .read(serverConnectionServiceProvider)
          .probe(
            url: config.url,
            username: config.username,
            password: config.password,
          );
      if (!mounted) return;
      setState(
        () => _addressStatus = {primaryRole(config): AddressProbeStatus.ok},
      );
    } on Object catch (error) {
      if (!mounted) return;
      setState(
        () => _addressStatus = {
          primaryRole(config): error is SubsonicAuthException
              ? AddressProbeStatus.authFailed
              : AddressProbeStatus.unreachable,
        },
      );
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
      // The service logs a failed step and goes on. A server row that a wipe
      // left behind means the data is still here. Read it before the refresh:
      // the redirect that follows can take this screen away.
      final wipeFailed =
          wipeLocalData &&
          await ref
              .read(serverConfigRepositoryProvider)
              .getRetainedServer()
              .then((row) => row != null, onError: (Object _) => true);
      await ref.read(serverConfigProvider.notifier).refresh();
      if (!mounted) return;
      showAppNotice(
        context,
        message: wipeFailed
            ? l10n.serverSettingsSignOutWipeError
            : wipeLocalData
            ? l10n.serverSettingsSignOutWipeSuccess
            : l10n.serverSettingsSignOutSuccess,
        level: wipeFailed ? AppNoticeLevel.error : AppNoticeLevel.info,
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
            serverId: widget.config.id!,
            fingerprint: fingerprint,
          );
      if (mounted) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    final l10n = AppLocalizations.of(context)!;
    if (_busy) return;
    // Busy while asking too, so a second tap cannot stack another dialog.
    setState(() => _busy = true);
    final confirmed = await showConfirmDialog(
      context,
      title: l10n.serverSettingsRemoveSecondAddressTitle,
      message: l10n.serverSettingsRemoveSecondAddressMessage,
      confirmLabel: l10n.commonRemove,
      destructive: true,
    );
    if (!mounted) return;
    if (!confirmed) {
      setState(() => _busy = false);
      return;
    }
    try {
      await ref
          .read(serverConfigProvider.notifier)
          .updateAlternateAddress(
            null,
            serverId: widget.config.id!,
            isInternal: false,
          );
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

TextStyle? _valueStyle(ThemeData theme) => theme.textTheme.bodyMedium?.copyWith(
  color: theme.colorScheme.onSurfaceVariant,
);

class _ServerInfoRow extends StatelessWidget {
  const new({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Label above value: a URL gets the full width instead of a 60% column.
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsetsDirectional.symmetric(
          horizontal: 16,
          vertical: 8,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(label, style: theme.textTheme.bodyLarge),
            Text(value, style: _valueStyle(theme)),
          ],
        ),
      ),
    );
  }
}

/// One address: heading with its status glyph and the "In use" tag, the URL
/// below, a text line for a failure, and the edit pencil on the second one.
class _AddressRow extends StatelessWidget {
  const new({
    required this.role,
    required this.label,
    required this.url,
    required this.status,
    required this.testing,
    required this.l10n,
    this.inUse = false,
    this.onEdit,
  });

  final ServerAddressRole role;
  final String label;
  final String url;
  final AddressProbeStatus? status;

  /// A test is running: every address shows a spinner.
  final bool testing;
  final bool inUse;
  final VoidCallback? onEdit;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final ok = status == AddressProbeStatus.ok;
    final failure = switch (status) {
      null || AddressProbeStatus.ok => null,
      AddressProbeStatus.authFailed => l10n.serverSettingsAddressSignInFailed,
      AddressProbeStatus.differentServer =>
        l10n.serverSettingsAddressDifferentServer,
      AddressProbeStatus.unverified => l10n.serverSettingsAddressUnverified,
      _ => l10n.serverSettingsAddressNotReachable,
    };
    final glyph = testing
        ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : status == null
        ? null
        : Icon(
            ok ? Icons.check_circle_outline : Icons.error_outline,
            size: 20,
            color: ok ? cs.primary : cs.error,
            // A failure is read from the text line under the URL.
            semanticLabel: ok ? l10n.serverSettingsAddressReachable : null,
          );
    return Padding(
      key: ValueKey<String>('server-address-${role.name}'),
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: 16,
        vertical: 8,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      Text(label, style: theme.textTheme.bodyLarge),
                      if (glyph != null)
                        KeyedSubtree(
                          key: ValueKey<String>(
                            'server-address-status-${role.name}',
                          ),
                          child: glyph,
                        ),
                      if (inUse)
                        _AddressStatusChip(
                          label: l10n.serverSettingsAddressInUse,
                          icon: Icons.link,
                        ),
                    ],
                  ),
                  Text(url, style: _valueStyle(theme)),
                  if (failure != null && !testing)
                    Text(
                      failure,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.error,
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (onEdit != null)
            IconButton(
              tooltip: l10n.serverSettingsEditSecondAddress,
              icon: const Icon(Icons.edit_outlined),
              onPressed: onEdit,
            ),
        ],
      ),
    );
  }
}

/// The "In use" tag.
class _AddressStatusChip extends StatelessWidget {
  const new({required this.label, required this.icon});

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Chip(
      avatar: Icon(icon, size: 16, color: cs.onSecondaryContainer),
      label: Text(label),
      labelStyle: Theme.of(context).textTheme.labelMedium
          ?.copyWith(color: cs.onSecondaryContainer),
      backgroundColor: cs.secondaryContainer,
      side: BorderSide.none,
      visualDensity: VisualDensity.compact,
    );
  }
}
