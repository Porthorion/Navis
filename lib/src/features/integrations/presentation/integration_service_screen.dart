import 'dart:async';

import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/async_body.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/common_widgets/navis_section_header.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/integrations/domain/update_source.dart';
import 'package:navis/src/features/integrations/presentation/integration_copy.dart';
import 'package:navis/src/features/settings/data/settings_repository.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/presentation/external_service_messages.dart';
import 'package:navis/src/features/settings/presentation/listenbrainz_connection_status.dart';
import 'package:navis/src/features/settings/presentation/settings_choice_sheet.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/external_url.dart';
import 'package:navis/src/routing/offline_glyph.dart';

/// The service a detail route shows.
IntegrationService integrationServiceOf(IntegrationsPage page) =>
    switch (page) {
      IntegrationsPage.deezer => IntegrationService.deezer,
      IntegrationsPage.lastFm => IntegrationService.lastFm,
      IntegrationsPage.listenBrainz => IntegrationService.listenBrainz,
      IntegrationsPage.lrclib => IntegrationService.lrclib,
      IntegrationsPage.radio => IntegrationService.radioMetadata,
      IntegrationsPage.linkedArtwork => IntegrationService.serverLinkedArtwork,
      IntegrationsPage.updates => IntegrationService.updates,
      IntegrationsPage.autoEq => IntegrationService.autoEq,
    };

/// The detail route that opens [service].
IntegrationsPage integrationsPageOf(IntegrationService service) =>
    IntegrationsPage.values.firstWhere(
      (page) => integrationServiceOf(page) == service,
    );

/// Writes one integration setting and tells the user when it cannot be saved.
Future<void> writeIntegrationSetting(
  BuildContext context,
  WidgetRef ref,
  Future<void> Function(SettingsRepository repository) write,
) async {
  try {
    await write(ref.read(settingsRepositoryProvider));
  } on Object catch (error, stackTrace) {
    AppLogger.error('Integration switch could not be saved', error, stackTrace);
    if (!context.mounted) return;
    showAppNotice(
      context,
      message: AppLocalizations.of(context)!.integrationsSaveError,
      level: AppNoticeLevel.error,
    );
  }
}

/// Settings › Integrations › one service: what it sends and where, its
/// credential (Last.fm key, ListenBrainz token, update host) and one switch
/// per feature.
///
/// Every switch writes at once through the targeted integration writers.
/// The credential fields save only on their own button: nothing autosaves.
class IntegrationServiceScreen extends ConsumerStatefulWidget {
  const new({required this.page, this.focus, this.focusOpt, super.key});

  final IntegrationsPage page;

  /// The row to scroll to and highlight, from a search result.
  final SettingsSearchItem? focus;
  final String? focusOpt;

  @override
  ConsumerState<IntegrationServiceScreen> createState() =>
      _IntegrationServiceScreenState();
}

class _IntegrationServiceScreenState
    extends ConsumerState<IntegrationServiceScreen> {
  final _lastFmKeyController = TextEditingController();
  final _listenBrainzTokenController = TextEditingController();
  bool _hydrated = false;
  bool _obscureLastFmKey = true;
  bool _obscureListenBrainzToken = true;
  bool _savingLastFmKey = false;
  bool _listenBrainzBusy = false;
  bool _lastFmKeySaved = false;
  String? _lastFmKeyError;
  String? _listenBrainzError;

  IntegrationService get _service => integrationServiceOf(widget.page);

  @override
  void initState() {
    super.initState();
    // Fill the credential fields once, outside build, from the first settings
    // that arrive.
    ref.listenManual<AsyncValue<AppSettingsModel>>(appSettingsProvider, (
      _,
      next,
    ) {
      final settings = next.asData?.value;
      if (settings != null) unawaited(_hydrate(settings));
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    _lastFmKeyController.dispose();
    _listenBrainzTokenController.dispose();
    super.dispose();
  }

  Future<void> _hydrate(AppSettingsModel settings) async {
    if (_hydrated) return;
    _hydrated = true;
    _lastFmKeyController.text = settings.lastFmApiKey ?? '';
    _lastFmKeySaved = (settings.lastFmApiKey ?? '').trim().isNotEmpty;
    if (_service != IntegrationService.listenBrainz) return;
    String? token;
    try {
      token = await ref
          .read(externalScrobbleCredentialStoreProvider)
          .readListenBrainzToken();
    } on CredentialReadException {
      // Brief unavailability must not present the stored token as removed.
      token = null;
    }
    if (!mounted) return;
    setState(() => _listenBrainzTokenController.text = token ?? '');
  }

  Future<void> _write(
    Future<void> Function(SettingsRepository repository) write,
  ) => writeIntegrationSetting(context, ref, write);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final settingsAsync = ref.watch(appSettingsProvider);
    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;

    // A second-level page: it keeps its back arrow in the Settings pane too.
    return Scaffold(
      appBar: AppBar(
        actions: const <Widget>[OfflineGlyph()],
        automaticallyImplyLeading: !desktopMode,
        leading: desktopMode
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                icon: const Icon(Icons.arrow_back),
                onPressed: () => NavService.back(
                  context,
                  fallback: SettingsPage.integrations.location,
                ),
              )
            : null,
        title: Text(integrationServiceName(_service, l10n)),
      ),
      body: AsyncBody(
        value: settingsAsync,
        data: (settings) => _buildContent(context, settings, desktopMode),
        errorTitle: l10n.integrationsLoadError,
        onRetry: () => ref.invalidate(appSettingsProvider),
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    AppSettingsModel settings,
    bool desktopMode,
  ) {
    final policy = ref.watch(integrationPolicyProvider);
    final horizontal = desktopMode ? NavisSpace.xl : NavisSpace.md;
    final service = _service;
    return SettingsFocusScope(
      focus: widget.focus,
      opt: widget.focusOpt,
      child: SettingsPageWidth(
        child: DockInsetBuilder(
          builder: (context, dockInset) => ListView(
            scrollCacheExtent: widget.focus != null
                ? const ScrollCacheExtent.pixels(20000)
                : null,
            padding: EdgeInsets.fromLTRB(
              horizontal,
              NavisSpace.xs,
              horizontal,
              NavisSpace.xxl + dockInset,
            ),
            children: <Widget>[
              _ServiceSection(
                service: service,
                policy: policy,
                onServiceChanged: (value) => _write(
                  (repository) => repository.setIntegrationEnabled(
                    service.key,
                    enabled: value,
                  ),
                ),
                onFeatureChanged: (feature, {required enabled}) => _write(
                  (repository) => repository.setIntegrationEnabled(
                    feature.key,
                    enabled: enabled,
                  ),
                ),
                updateHost: ref.watch(updateHostProvider),
                credential: switch (service) {
                  IntegrationService.updates => _buildUpdateSource(
                    context,
                    policy,
                  ),
                  IntegrationService.lastFm => _buildLastFmCredential(
                    context,
                    masterOn: policy.masterEnabled,
                  ),
                  IntegrationService.listenBrainz =>
                    _buildListenBrainzCredential(
                      context,
                      settings,
                      masterOn: policy.masterEnabled,
                    ),
                  _ => null,
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The update host choice, or null where it cannot apply: store-managed and
  /// unsupported installs, and while the install is still being identified.
  Widget? _buildUpdateSource(BuildContext context, IntegrationPolicy policy) {
    final availability = ref
        .watch(updateSourceAvailabilityProvider)
        .asData
        ?.value;
    if (availability == null ||
        availability == UpdateSourceAvailability.storeManaged ||
        availability == UpdateSourceAvailability.unsupportedPlatform) {
      return null;
    }
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final dev = availability == UpdateSourceAvailability.devChannel;
    final enabled =
        !dev && policy.lockReason(IntegrationFeature.updatesAutomatic) == null;
    final selected = ref.watch(effectiveUpdateSourceProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SettingsChoiceRow<UpdateSource>(
          searchItem: null,
          key: const ValueKey<String>('integrations-update-source'),
          keyPrefix: 'integrations-update-source',
          title: l10n.integrationsUpdateSourceTitle,
          current: selected,
          choices: <SettingsChoice<UpdateSource>>[
            SettingsChoice(
              UpdateSource.porthorion,
              l10n.integrationsUpdateSourcePorthorion,
              enabled: enabled,
            ),
            SettingsChoice(
              UpdateSource.github,
              l10n.integrationsUpdateSourceGithub,
              enabled: enabled,
            ),
          ],
          onChanged: (source) => _write(
            (_) => ref.read(updateSourceProvider.notifier).setSource(source),
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 16),
          child: Text(
            dev
                ? l10n.integrationsUpdateSourceDevNote
                : l10n.integrationsUpdateSourceHelper,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  /// A full-width action pair: the primary action and an outside link.
  Widget _actions(Widget primary, Widget link) => Row(
    children: <Widget>[
      Expanded(child: primary),
      const SizedBox(width: NavisSpace.xs),
      Expanded(child: link),
    ],
  );

  Widget _buildLastFmCredential(
    BuildContext context, {
    required bool masterOn,
  }) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    if (ref.watch(lastFmBundledKeyProvider)) {
      return Text(
        l10n.integrationsLastFmKeyIncluded,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    }
    final success = NavisTokens.of(context).success;
    final savedText = _lastFmKeySaved
        ? l10n.configurationLastFmApiKeySaved
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextField(
          controller: _lastFmKeyController,
          obscureText: _obscureLastFmKey,
          decoration: InputDecoration(
            labelText: l10n.configurationLastFmApiKeyLabel,
            hintText: l10n.configurationLastFmApiKeyHint,
            errorText: _lastFmKeyError,
            helperText: _lastFmKeyError == null ? savedText : null,
            helperStyle: TextStyle(color: success),
            prefixIcon: const Icon(Icons.key_outlined),
            suffixIcon: _SecretFieldActions(
              controller: _lastFmKeyController,
              obscured: _obscureLastFmKey,
              onToggleObscured: () =>
                  setState(() => _obscureLastFmKey = !_obscureLastFmKey),
              onClear: _clearLastFmKey,
            ),
          ),
        ),
        const SizedBox(height: NavisSpace.sm),
        _actions(
          FilledButton.tonal(
            style: NavisColorStyleData.tonalStyleOf(context),
            onPressed: _savingLastFmKey || !masterOn ? null : _saveLastFmKey,
            child: _savingLastFmKey
                ? const _ButtonProgress()
                : Text(l10n.serverSettingsSave),
          ),
          TextButton.icon(
            onPressed: () => _openExternal('https://www.last.fm/api/accounts'),
            icon: const Icon(Icons.open_in_new),
            label: Text(l10n.configurationLastFmGetApiKey),
          ),
        ),
      ],
    );
  }

  Widget _buildListenBrainzCredential(
    BuildContext context,
    AppSettingsModel settings, {
    required bool masterOn,
  }) {
    final l10n = AppLocalizations.of(context)!;
    final valid = settings.listenBrainzTokenValid;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextField(
          controller: _listenBrainzTokenController,
          obscureText: _obscureListenBrainzToken,
          decoration: InputDecoration(
            labelText: l10n.configurationListenBrainzTokenLabel,
            // A working token is shown by the connection row below.
            errorText: _listenBrainzError,
            prefixIcon: const Icon(Icons.token_outlined),
            suffixIcon: _SecretFieldActions(
              controller: _listenBrainzTokenController,
              obscured: _obscureListenBrainzToken,
              onToggleObscured: () => setState(
                () => _obscureListenBrainzToken = !_obscureListenBrainzToken,
              ),
              onClear: _clearListenBrainz,
            ),
          ),
        ),
        if (valid)
          ListenBrainzConnectionStatus(
            settings: settings,
            enabled: !_listenBrainzBusy && masterOn,
            onUpdate: _validateListenBrainz,
          )
        else
          const SizedBox(height: NavisSpace.sm),
        if (valid)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _getTokenLink(l10n),
          )
        else
          _actions(
            FilledButton.tonal(
              style: NavisColorStyleData.tonalStyleOf(context),
              onPressed: _listenBrainzBusy || !masterOn
                  ? null
                  : _validateListenBrainz,
              child: _listenBrainzBusy
                  ? const _ButtonProgress()
                  : Text(l10n.configurationListenBrainzValidateAndSave),
            ),
            _getTokenLink(l10n),
          ),
      ],
    );
  }

  Widget _getTokenLink(AppLocalizations l10n) => TextButton.icon(
    onPressed: () => _openExternal('https://listenbrainz.org/settings/'),
    icon: const Icon(Icons.open_in_new),
    label: Text(l10n.configurationListenBrainzGetToken),
  );

  Future<void> _saveLastFmKey() async {
    final l10n = AppLocalizations.of(context)!;
    final key = _lastFmKeyController.text.trim();
    // Read before the first await: leaving the page mid-save must not drop a
    // verified key.
    final repository = ref.read(settingsRepositoryProvider);
    final client = key.isEmpty
        ? null
        : ref.read(lastFmApiClientFactoryProvider)(key);
    setState(() => _savingLastFmKey = true);
    try {
      if (client != null) {
        final result = await client.validateApiKey();
        if (!result.valid) {
          if (!mounted) return;
          setState(
            () => _lastFmKeyError = lastFmApiKeyFailureMessage(result, l10n),
          );
          return;
        }
      }
      await repository.updateLastFmApiKey(key.isEmpty ? null : key);
      if (!mounted) return;
      setState(() {
        _lastFmKeyError = null;
        _lastFmKeySaved = key.isNotEmpty;
      });
    } on Object {
      if (!mounted) return;
      showAppNotice(
        context,
        message: l10n.serverSettingsSaveError,
        level: AppNoticeLevel.error,
      );
    } finally {
      if (mounted) setState(() => _savingLastFmKey = false);
    }
  }

  Future<void> _clearLastFmKey() async {
    _lastFmKeyController.clear();
    await _saveLastFmKey();
  }

  Future<void> _validateListenBrainz() async {
    final l10n = AppLocalizations.of(context)!;
    final token = _listenBrainzTokenController.text.trim();
    if (token.isEmpty) {
      setState(
        () => _listenBrainzError = l10n.configurationListenBrainzTokenRequired,
      );
      return;
    }
    setState(() {
      _listenBrainzBusy = true;
      _listenBrainzError = null;
    });
    // Read before the first await, as in the Last.fm save.
    final client = ref.read(listenBrainzApiClientProvider);
    final store = ref.read(externalScrobbleCredentialStoreProvider);
    final repository = ref.read(settingsRepositoryProvider);
    try {
      final details = await client.validateTokenDetails(
        token,
        userInitiated: true,
      );
      if (!details.valid) {
        await store.clearListenBrainzToken();
        await repository.updateListenBrainzConnection(
          tokenValid: false,
          scrobblingEnabled: false,
          keepUserName: true,
        );
        if (!mounted) return;
        setState(
          () => _listenBrainzError = l10n.configurationListenBrainzTokenInvalid,
        );
        return;
      }
      final wasConnected =
          (await repository.getSettings()).listenBrainzTokenValid;
      await repository.dropListenBrainzQueuesUnlessFor(details.userName);
      await store.saveListenBrainzToken(token);
      await repository.updateListenBrainzConnection(
        tokenValid: true,
        // A new connection starts with scrobbling on, like every other
        // feature; checking an existing token again keeps the user's choice.
        scrobblingEnabled: wasConnected ? null : true,
        userName: details.userName,
      );
      if (!mounted) return;
      ref.read(refreshWeeklyPlaylistsAfterTokenValidationProvider)();
    } on Object catch (error) {
      if (!mounted) return;
      setState(
        () => _listenBrainzError = listenBrainzConnectionError(l10n, error),
      );
    } finally {
      if (mounted) setState(() => _listenBrainzBusy = false);
    }
  }

  Future<void> _clearListenBrainz() async {
    _listenBrainzTokenController.clear();
    setState(() => _listenBrainzError = null);
    final store = ref.read(externalScrobbleCredentialStoreProvider);
    final repository = ref.read(settingsRepositoryProvider);
    try {
      await store.clearListenBrainzToken();
      await repository.dropListenBrainzQueuesUnlessFor(null);
      await repository.updateListenBrainzConnection(
        tokenValid: false,
        scrobblingEnabled: false,
      );
    } on Object catch (error, stackTrace) {
      AppLogger.error(
        'ListenBrainz token could not be cleared',
        error,
        stackTrace,
      );
      if (!mounted) return;
      showAppNotice(
        context,
        message: AppLocalizations.of(context)!
            .integrationsListenBrainzDisconnectFailed,
        level: AppNoticeLevel.error,
      );
    }
  }

  Future<void> _openExternal(String url) async {
    await launchExternalHttpUrl(url);
  }
}

/// One service: its heading with the service switch, what it sends and
/// where, an optional credential, then one switch per feature.
class _ServiceSection extends StatelessWidget {
  const new({
    required this.service,
    required this.policy,
    required this.onServiceChanged,
    required this.onFeatureChanged,
    required this.updateHost,
    this.credential,
  });

  final IntegrationService service;

  /// The host the Update checks description names.
  final String updateHost;
  final IntegrationPolicy policy;
  final ValueChanged<bool> onServiceChanged;
  final void Function(IntegrationFeature feature, {required bool enabled})
  onFeatureChanged;

  /// The key or token setup shown between the description and the features.
  final Widget? credential;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final name = integrationServiceName(service, l10n);
    final verified = policy.isVerified(service);
    final lock = policy.serviceLockReason(service);
    final serviceLocked = lock != null;
    final credential = this.credential;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        NavisSectionHeader(
          title: name,
          compact: true,
          trailing: <Widget>[
            Semantics(
              label: [
                l10n.integrationsServiceSwitchLabel(name),
                if (lock != null)
                  integrationLockReasonText(
                    lock,
                    service: service,
                    serviceName: name,
                    l10n: l10n,
                  ),
              ].join(' • '),
              child: NavisSwitch(
                key: ValueKey<String>('integrations-service-${service.key}'),
                // An unverified service cannot run, so it reads as off
                // until its credential is verified.
                value: verified && policy.isServiceSwitchOn(service),
                onChanged: serviceLocked ? null : onServiceChanged,
              ),
            ),
          ],
        ),
        Text(
          service == IntegrationService.updates
              ? l10n.integrationsUpdatesSends(updateHost)
              : integrationServiceDescription(service, l10n),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (credential != null) ...<Widget>[
          const SizedBox(height: NavisSpace.md),
          credential,
        ],
        const SizedBox(height: NavisSpace.xxs),
        for (final feature in IntegrationFeature.forService(service))
          _FeatureTile(
            feature: feature,
            policy: policy,
            serviceName: name,
            onChanged: (value) => onFeatureChanged(feature, enabled: value),
          ),
      ],
    );
  }
}

class _FeatureTile extends StatelessWidget {
  const new({
    required this.feature,
    required this.policy,
    required this.serviceName,
    required this.onChanged,
  });

  final IntegrationFeature feature;
  final IntegrationPolicy policy;
  final String serviceName;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final lock = policy.lockReason(feature);
    final copy = integrationFeatureCopy(feature, l10n);
    // Smart You Might Like ranks the weekly playlists, so it needs an
    // account and that feature; a master or service switch still explains
    // itself first.
    final needsWeekly =
        feature == IntegrationFeature.listenBrainzSmartYouMightLike &&
        (lock == IntegrationLockReason.notVerified ||
            (lock == null &&
                !policy.isFeatureSwitchOn(
                  IntegrationFeature.listenBrainzWeeklyPlaylists,
                )));
    return NavisSwitchListTile(
      key: ValueKey<String>('integrations-feature-${feature.key}'),
      contentPadding: EdgeInsets.zero,
      // Locked by the master or service switch, a feature shows the choice
      // that returns when they are switched back on. Without a verified
      // credential it cannot run at all, so it reads as off whatever lock
      // is shown, like its service switch.
      value:
          policy.isVerified(feature.service) &&
          policy.isFeatureSwitchOn(feature) &&
          !needsWeekly,
      onChanged: lock == null && !needsWeekly ? onChanged : null,
      title: Text(copy.title),
      subtitle: Text(
        needsWeekly
            ? l10n.integrationsFeatureListenBrainzSmartYouMightLikeNeeds
            : lock == null
            ? copy.subtitle
            : integrationLockReasonText(
                lock,
                service: feature.service,
                serviceName: serviceName,
                l10n: l10n,
              ),
      ),
    );
  }
}

/// Show/hide and clear actions inside a credential field.
class _SecretFieldActions extends StatelessWidget {
  const new({
    required this.controller,
    required this.obscured,
    required this.onToggleObscured,
    required this.onClear,
  });

  final TextEditingController controller;
  final bool obscured;
  final VoidCallback onToggleObscured;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          IconButton(
            icon: Icon(
              obscured
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
            ),
            tooltip: obscured
                ? l10n.configurationShowSecret
                : l10n.configurationHideSecret,
            onPressed: onToggleObscured,
          ),
          if (value.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.clear),
              tooltip: l10n.configurationClearSecret,
              onPressed: onClear,
            ),
        ],
      ),
    );
  }
}

class _ButtonProgress extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    return const SizedBox.square(
      dimension: NavisSpace.md,
      child: CircularProgressIndicator(strokeWidth: 2),
    );
  }
}
