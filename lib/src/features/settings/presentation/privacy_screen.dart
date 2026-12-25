import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/features/settings/presentation/settings_collapsible_group.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/utils/constants.dart';
import 'package:navis/src/utils/external_links.dart';
import 'package:navis/src/routing/offline_glyph.dart';

class PrivacyScreen extends ConsumerWidget {
  const new({this.focus, this.focusOpt, super.key});

  final SettingsSearchItem? focus;
  final String? focusOpt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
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
        title: Text(l10n.privacyTitle),
      ),
      body: SettingsFocusScope(
        focus: focus,
        opt: focusOpt,
        child: SettingsPageWidth(
          fill: settingsTwoColumns(context),
          child: DockInsetBuilder(
            builder: (context, dockInset) => ListView(
              scrollCacheExtent: focus != null
                  ? const ScrollCacheExtent.pixels(20000)
                  : null,
              padding: EdgeInsetsDirectional.fromSTEB(
                desktopMode ? 8 : 0,
                8,
                desktopMode ? 8 : 0,
                16 + dockInset,
              ),
              children: SettingsColumns.split(context, <Widget>[
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
                  child: Text(
                    l10n.privacySummary,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                _PrivacyGroup(
                  icon: Icons.person_outline,
                  title: l10n.privacyAccountsTitle,
                  body: l10n.privacyAccountsBody,
                ),
                _PrivacyGroup(
                  icon: Icons.cloud_outlined,
                  title: l10n.privacyOnlineServicesTitle,
                  body: l10n.privacyOnlineServicesBody,
                  initiallyExpanded: true,
                  action: FilledButton.tonalIcon(
                    onPressed: () => NavService.openSettingsPage(
                      context,
                      ref,
                      SettingsPage.integrations,
                    ),
                    icon: const Icon(Icons.hub_outlined),
                    label: Text(l10n.privacyOpenIntegrations),
                  ),
                ),
                const SettingsColumnBreak(),
                _PrivacyGroup(
                  icon: Icons.music_note_outlined,
                  title: l10n.privacyScrobblingTitle,
                  body: l10n.privacyScrobblingBody,
                ),
                _PrivacyGroup(
                  icon: Icons.download_outlined,
                  title: l10n.privacyDownloadsTitle,
                  body: l10n.privacyDownloadsBody,
                ),
                _PrivacyGroup(
                  icon: Icons.monitor_heart_outlined,
                  title: l10n.privacyDiagnosticsTitle,
                  body: l10n.privacyDiagnosticsBody,
                ),
                ListTile(
                  key: const ValueKey<String>('privacy-full-policy'),
                  contentPadding: const EdgeInsetsDirectional.symmetric(
                    horizontal: 16,
                  ),
                  leading: const Icon(Icons.policy_outlined),
                  title: Text(l10n.privacyReadFullPolicy),
                  subtitle: Text(l10n.aboutPrivacyPolicySub),
                  trailing: const Icon(Icons.open_in_new),
                  onTap: () => openExternalLink(
                    context,
                    Uri.parse(AppConstants.privacyPolicyUrl),
                    label: l10n.aboutPrivacyPolicy,
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// One privacy topic: a collapsed card that opens onto its text.
class _PrivacyGroup extends StatelessWidget {
  const new({
    required this.icon,
    required this.title,
    required this.body,
    this.initiallyExpanded = false,
    this.action,
  });

  final IconData icon;
  final String title;
  final String body;
  final bool initiallyExpanded;

  /// An optional button shown under the body.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final action = this.action;
    return SettingsCollapsibleGroup(
      leading: Icon(icon),
      title: title,
      initiallyExpanded: initiallyExpanded,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(body, style: Theme.of(context).textTheme.bodyMedium),
            if (action != null) ...<Widget>[const SizedBox(height: 12), action],
          ],
        ),
      ),
    );
  }
}
