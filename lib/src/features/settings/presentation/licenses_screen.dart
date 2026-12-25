import 'package:flutter/foundation.dart' show LicenseRegistry;
import 'package:material_ui/material_ui.dart';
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

/// Open-source licenses: the Navis licence on top, then every bundled package
/// grouped by identical licence text. Replaces Flutter's stock licence page.
class LicensesScreen extends StatefulWidget {
  const new({super.key});

  @override
  State<LicensesScreen> createState() => _LicensesScreenState();
}

class _LicensesScreenState extends State<LicensesScreen> {
  // Read once: the registry streams every package's text, which is slow.
  late final Future<List<_LicenseGroupData>> _groups = _loadGroups();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;
    const rowPadding = EdgeInsetsDirectional.symmetric(horizontal: 16);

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
        title: Text(l10n.aboutLicenses),
      ),
      body: SettingsPageWidth(
        child: DockInsetBuilder(
          builder: (context, dockInset) => ListView(
            padding: EdgeInsetsDirectional.fromSTEB(
              desktopMode ? 8 : 0,
              8,
              desktopMode ? 8 : 0,
              16 + dockInset,
            ),
            children: <Widget>[
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
                child: Text(
                  l10n.licensesLead,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              ListTile(
                key: const ValueKey<String>('licenses-navis'),
                contentPadding: rowPadding,
                leading: const Icon(Icons.code),
                title: const Text('Navis'),
                subtitle: Text(l10n.aboutLicenseSub),
                trailing: const Icon(Icons.open_in_new),
                onTap: () => openExternalLink(
                  context,
                  Uri.parse(AppConstants.licenseUrl),
                  label: l10n.aboutLicense,
                ),
              ),
              FutureBuilder<List<_LicenseGroupData>>(
                future: _groups,
                builder: (context, snapshot) {
                  final groups = snapshot.data;
                  // A failing registry leaves the Navis row above.
                  if (snapshot.hasError) return const SizedBox.shrink();
                  if (groups == null) {
                    return const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  return Column(
                    children: <Widget>[
                      for (final group in groups) _LicenseGroup(data: group),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LicenseGroupData {
  const new({required this.title, required this.packages, required this.text});

  final String title;
  final List<String> packages;
  final String text;
}

/// Packages sharing one licence text become one group, largest first. The
/// title is the text's first non-empty line, cut at 60 characters.
///
/// ponytail: exact-text grouping; add name detection only if the groups read
/// badly.
Future<List<_LicenseGroupData>> _loadGroups() async {
  final byText = <String, Set<String>>{};
  await for (final entry in LicenseRegistry.licenses) {
    final text = entry.paragraphs.map((p) => p.text).join('\n').trim();
    (byText[text] ??= <String>{}).addAll(entry.packages);
  }
  final groups = <_LicenseGroupData>[
    for (final MapEntry(key: text, value: names) in byText.entries)
      () {
        final packages = names.toList()..sort(_byName);
        final firstLine = text
            .split('\n')
            .map((line) => line.trim())
            .firstWhere(
              (line) => line.isNotEmpty,
              orElse: () => packages.first,
            );
        return _LicenseGroupData(
          title: firstLine.length > 60 ? firstLine.substring(0, 60) : firstLine,
          packages: packages,
          text: text,
        );
      }(),
  ];
  groups.sort((a, b) {
    final bySize = b.packages.length.compareTo(a.packages.length);
    return bySize != 0 ? bySize : a.title.compareTo(b.title);
  });
  return groups;
}

int _byName(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());

class _LicenseGroup extends StatefulWidget {
  const new({required this.data});

  final _LicenseGroupData data;

  @override
  State<_LicenseGroup> createState() => _LicenseGroupState();
}

class _LicenseGroupState extends State<_LicenseGroup> {
  String? _open;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final data = widget.data;
    return SettingsCollapsibleGroup(
      leading: const Icon(Icons.description_outlined),
      title:
          '${data.title} · ${l10n.licensesPackageCount(data.packages.length)}',
      // Lazy: the real registry holds hundreds of packages.
      buildCollapsed: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          for (final name in data.packages) ...<Widget>[
            ListTile(
              title: Text(name),
              trailing: Icon(
                _open == name ? Icons.expand_less : Icons.expand_more,
              ),
              onTap: () => setState(() => _open = _open == name ? null : name),
            ),
            if (_open == name)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
                child: SelectableText(
                  data.text,
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
        ],
      ),
    );
  }
}
