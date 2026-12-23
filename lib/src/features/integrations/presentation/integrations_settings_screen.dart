import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/async_body.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/integrations/presentation/integration_copy.dart';
import 'package:navis/src/features/integrations/presentation/integration_service_screen.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/update_delivery_resolver.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/features/settings/presentation/settings_choice_sheet.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/routing/offline_glyph.dart';

/// Settings › Integrations: which online services Navis may contact besides
/// the user's server. One row per service, with its switch; a tap opens the
/// service's own page for its features and credential.
///
/// Every switch writes at once through the targeted integration writers, so a
/// choice made here can never be overwritten by another screen's full-row
/// save. The server Scrobbling switch lives here too, but it is not an online
/// service: the master switch never dims or locks it.
class IntegrationsSettingsScreen extends ConsumerWidget {
  const new({this.focus, this.focusOpt, super.key});

  /// The row to scroll to and highlight, from a search result.
  final SettingsSearchItem? focus;
  final String? focusOpt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final settingsAsync = ref.watch(appSettingsProvider);
    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;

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
        title: Text(l10n.integrationsTitle),
      ),
      body: AsyncBody(
        value: settingsAsync,
        data: (settings) => _buildContent(context, ref, settings, desktopMode),
        errorTitle: l10n.integrationsLoadError,
        onRetry: () => ref.invalidate(appSettingsProvider),
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    WidgetRef ref,
    AppSettingsModel settings,
    bool desktopMode,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final policy = ref.watch(integrationPolicyProvider);
    final horizontal = desktopMode ? NavisSpace.sm : 0.0;
    // Matches About, which hides update controls where Navis cannot update
    // itself.
    final updatesAvailable = updateUiAvailable;
    Widget heading(String title) =>
        AppearanceHeading(title: title, level: AppearanceHeadingLevel.section);
    Widget service(IntegrationService service) =>
        _ServiceRow(service: service, policy: policy);

    return SettingsFocusScope(
      focus: focus,
      opt: focusOpt,
      child: SettingsPageWidth(
        fill: settingsTwoColumns(context),
        child: DockInsetBuilder(
          builder: (context, dockInset) => ListView(
            scrollCacheExtent: focus != null
                ? const ScrollCacheExtent.pixels(20000)
                : null,
            padding: EdgeInsets.fromLTRB(
              horizontal,
              NavisSpace.xs,
              horizontal,
              NavisSpace.xxl + dockInset,
            ),
            // ponytail: one hand-picked break by content weight, used at two and
            // three columns: master + Discovery + Listening History | Lyrics
            // & Radio + Navis. Three even groups do not exist here.
            children: SettingsColumns.split(context, <Widget>[
              SettingsSearchTarget(
                item: SettingsSearchItem.onlineServices,
                child: NavisSwitchListTile(
                  key: const ValueKey<String>('integrations-master'),
                  contentPadding: const EdgeInsetsDirectional.symmetric(
                    horizontal: 16,
                  ),
                  value: settings.externalIntegrationsEnabled,
                  onChanged: (value) => writeIntegrationSetting(
                    context,
                    ref,
                    (repository) => repository.setExternalIntegrationsEnabled(
                      enabled: value,
                    ),
                  ),
                  title: Text(l10n.integrationsMasterTitle),
                  subtitle: Text(l10n.integrationsMasterSubtitle),
                ),
              ),
              heading(l10n.integrationsGroupDiscovery),
              service(IntegrationService.deezer),
              heading(l10n.integrationsGroupListeningHistory),
              service(IntegrationService.lastFm),
              service(IntegrationService.listenBrainz),
              // Not an online service: never dimmed or locked by the master.
              SettingsSearchTarget(
                item: SettingsSearchItem.scrobbling,
                child: NavisSwitchListTile(
                  key: const ValueKey('playbackSettingsScrobbleToggle'),
                  contentPadding: const EdgeInsetsDirectional.symmetric(
                    horizontal: 16,
                  ),
                  value: settings.scrobbleEnabled,
                  onChanged: (value) => writeIntegrationSetting(
                    context,
                    ref,
                    (repository) =>
                        repository.setScrobbleEnabled(enabled: value),
                  ),
                  title: Text(l10n.playbackSettingsScrobbleTitle),
                  subtitle: Text(l10n.playbackSettingsScrobbleSubtitle),
                ),
              ),
              const SettingsColumnBreak(columns: <int>{2, 3}),
              heading(l10n.integrationsGroupLyricsRadio),
              service(IntegrationService.lrclib),
              service(IntegrationService.radioMetadata),
              service(IntegrationService.serverLinkedArtwork),
              heading(l10n.integrationsGroupNavis),
              _MixModeRow(policy: policy),
              // Not dimmed by the master switch: Server Mix still works.
              SettingsSearchTarget(
                item: SettingsSearchItem.sameVibesFromSearch,
                child: NavisSwitchListTile(
                  key: const ValueKey<String>(
                    'integrations-same-vibes-from-search',
                  ),
                  contentPadding: const EdgeInsetsDirectional.symmetric(
                    horizontal: 16,
                  ),
                  value: sameVibesFromSearchEnabled(
                    settings.disabledIntegrations,
                  ),
                  onChanged: (value) => writeIntegrationSetting(
                    context,
                    ref,
                    (repository) =>
                        repository.setSameVibesFromSearch(enabled: value),
                  ),
                  title: Text(l10n.integrationsSameVibesFromSearchTitle),
                  subtitle: Text(l10n.integrationsSameVibesFromSearchSubtitle),
                ),
              ),
              if (updatesAvailable) service(IntegrationService.updates),
              service(IntegrationService.autoEq),
            ]),
          ),
        ),
      ),
    );
  }
}

/// How far the master switch dims the external services when it is off.
const double _dimmed = 0.5;

/// One service: icon, name, a status line, a chevron, then the service switch.
/// A tap on the row opens the service's page.
class _ServiceRow extends ConsumerWidget {
  const new({required this.service, required this.policy});

  final IntegrationService service;
  final IntegrationPolicy policy;

  static IconData _icon(IntegrationService service) => switch (service) {
    IntegrationService.deezer => Icons.explore_outlined,
    IntegrationService.lastFm => Icons.graphic_eq,
    IntegrationService.listenBrainz => Icons.history,
    IntegrationService.lrclib => Icons.lyrics_outlined,
    IntegrationService.radioMetadata => Icons.radio_outlined,
    IntegrationService.serverLinkedArtwork => Icons.image_outlined,
    IntegrationService.updates => Icons.system_update_outlined,
    IntegrationService.autoEq => Icons.equalizer,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final name = integrationServiceName(service, l10n);
    final verified = policy.isVerified(service);
    final lock = policy.serviceLockReason(service);
    final lockText = lock == null
        ? null
        : integrationLockReasonText(
            lock,
            service: service,
            serviceName: name,
            l10n: l10n,
          );
    final on = IntegrationFeature.forService(service)
        .where(policy.allows)
        .length;
    final row = ListTile(
      key: ValueKey<String>('integrations-row-${service.key}'),
      contentPadding: const EdgeInsetsDirectional.symmetric(horizontal: 16),
      leading: Icon(_icon(service)),
      title: Text(name),
      subtitle: Text(lockText ?? l10n.integrationsFeaturesOn(on)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          // Same cue as the Instant Mix row: the left of the row opens the
          // page, the switch after the divider only toggles.
          const Icon(Icons.chevron_right),
          const SizedBox(width: NavisSpace.xs),
          const SizedBox(height: 32, child: VerticalDivider(width: 1)),
          const SizedBox(width: NavisSpace.xs),
          Semantics(
            label: [
              l10n.integrationsServiceSwitchLabel(name),
              ?lockText,
            ].join(' • '),
            child: NavisSwitch(
              key: ValueKey<String>('integrations-service-${service.key}'),
              // An unverified service cannot run, so it reads as off until
              // its credential is verified.
              value: verified && policy.isServiceSwitchOn(service),
              onChanged: lock != null
                  ? null
                  : (value) => writeIntegrationSetting(
                      context,
                      ref,
                      (repository) => repository.setIntegrationEnabled(
                        service.key,
                        enabled: value,
                      ),
                    ),
            ),
          ),
        ],
      ),
      onTap: () => NavService.openIntegrationService(
        context,
        ref,
        integrationsPageOf(service),
      ),
    );
    final dimmed = !policy.masterEnabled;
    return dimmed ? Opacity(opacity: _dimmed, child: row) : row;
  }
}

/// The Instant Mix source choice. The selected option is always the resolved
/// mode, so a source that stopped being allowed shows the one that is
/// actually used. Last.fm appears only once its key is verified.
class _MixModeRow extends ConsumerWidget {
  const new({required this.policy});

  final IntegrationPolicy policy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final selected = ref.watch(preferredMixModeProvider);
    final masterOn = policy.masterEnabled;

    SettingsChoice<PreferredMixMode> option(
      PreferredMixMode mode,
      String label, {
      required bool enabled,
      IntegrationFeature? feature,
    }) {
      String? note;
      if (feature != null && masterOn && !enabled) {
        final lock = policy.lockReason(feature);
        final service = feature.service.displayName;
        note = lock == null
            ? l10n.integrationsMixModeSwitchedOff(service)
            : integrationLockReasonText(
                lock,
                service: feature.service,
                serviceName: service,
                l10n: l10n,
              );
      }
      return SettingsChoice<PreferredMixMode>(
        mode,
        label,
        subtitle: note,
        enabled: masterOn && enabled,
      );
    }

    final choices = <SettingsChoice<PreferredMixMode>>[
      option(
        PreferredMixMode.sameVibesDeezer,
        l10n.integrationsMixModeDeezer,
        enabled: policy.allows(IntegrationFeature.deezerSameVibes),
        feature: IntegrationFeature.deezerSameVibes,
      ),
      if (policy.isVerified(IntegrationService.lastFm))
        option(
          PreferredMixMode.sameVibesLastFm,
          l10n.integrationsMixModeLastFm,
          enabled: policy.allows(IntegrationFeature.lastFmSameVibes),
          feature: IntegrationFeature.lastFmSameVibes,
        ),
      option(
        PreferredMixMode.legacyInstantMix,
        l10n.integrationsMixModeServer,
        enabled: true,
      ),
    ];
    // Not a SettingsChoiceRow: a tap on the shown (resolved) option must
    // still record it as the choice, e.g. Last.fm while Deezer is off.
    return Builder(
      builder: (rowContext) => ListTile(
        key: const ValueKey<String>('integrations-mix-mode'),
        contentPadding: const EdgeInsetsDirectional.symmetric(horizontal: 16),
        title: Text(l10n.integrationsMixModeTitle),
        subtitle: Text(
          choices.firstWhere((choice) => choice.value == selected).label,
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          final picked = await showSettingsChoiceSheet<PreferredMixMode>(
            anchor: rowContext,
            title: l10n.integrationsMixModeTitle,
            description: l10n.integrationsMixModeHelper,
            current: selected,
            choices: choices,
            keyPrefix: 'integrations-mix-mode',
          );
          if (picked == null || !rowContext.mounted) return;
          await writeIntegrationSetting(
            rowContext,
            ref,
            (repository) => repository.setPreferredMixMode(picked),
          );
        },
      ),
    );
  }
}
