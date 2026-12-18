import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/navis_icon.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/features/database_repair/database_repair_provider.dart';
import 'package:navis/src/features/settings/data/update_service.dart';
import 'package:navis/src/routing/desktop_layout.dart' show isDesktopRuntime;
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/utils/file_utils.dart';

/// Full-screen blocking page shown while a proven-damaged database blocks the
/// app. It reads no setting and no database (every query would throw), only
/// the damage record and the repair controller.
class DatabaseRepairScreen extends ConsumerStatefulWidget {
  const new({
    super.key,
    this.desktop,
    this.openFolder = openDirectoryInFileManager,
  });

  /// Defaults to the running platform; tests pin it.
  final bool? desktop;
  final Future<bool> Function(String directoryPath) openFolder;

  @override
  ConsumerState<DatabaseRepairScreen> createState() =>
      _DatabaseRepairScreenState();
}

class _DatabaseRepairScreenState extends ConsumerState<DatabaseRepairScreen> {
  final AppNoticeController _notices = AppNoticeController();
  DatabaseDamage? _damage;

  @override
  void initState() {
    super.initState();
    // A macOS updater waits for a first frame to know the new app started; a
    // damaged database keeps the normal bootstrap from ever confirming it.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(UpdateService.confirmMacosLaunch()),
    );
  }

  @override
  void dispose() {
    _notices.dispose();
    super.dispose();
  }

  bool get _desktop => widget.desktop ?? isDesktopRuntime;

  Future<void> _getHelp(String copiedMessage) async {
    final damage = _damage;
    if (damage == null) return;
    Directory? folder;
    try {
      folder = await ref.read(databaseDataFolderProvider)();
    } on Object catch (error) {
      AppLogger.warning('Data folder not resolved: ${error.runtimeType}.');
    }
    await Clipboard.setData(
      ClipboardData(text: await databaseRepairDetails(damage, folder)),
    );
    _notices.show(message: copiedMessage);
    if (_desktop && folder != null) await widget.openFolder(folder.path);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    _damage = ref.watch(databaseDamageProvider) ?? _damage;
    final status = ref.watch(databaseRepairControllerProvider);
    final repairing = status == DatabaseRepairStatus.repairing;
    final wide = MediaQuery.sizeOf(context).width >= 600;
    final body = theme.textTheme.bodyMedium;

    final steps = <String>[
      l10n.databaseRepairStepLibrary,
      l10n.databaseRepairStepSettings,
      l10n.databaseRepairStepHistory,
      l10n.databaseRepairStepSignIn,
      l10n.databaseRepairStepLocal,
    ];
    final paragraphs = <String>[
      l10n.databaseRepairServerSafe,
      l10n.databaseRepairDownloads,
      l10n.databaseRepairCustomFolder,
      if (_desktop)
        l10n.databaseRepairBackupDesktop
      else
        l10n.databaseRepairBackupMobile,
    ];

    final repair = FilledButton(
      key: const ValueKey<String>('databaseRepairButton'),
      onPressed: repairing
          ? null
          : () => unawaited(
              ref.read(databaseRepairControllerProvider.notifier).repair(),
            ),
      child: repairing
          ? Builder(
              builder: (context) => Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: DefaultTextStyle.of(context).style.color,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(l10n.databaseRepairRepairing),
                ],
              ),
            )
          : Text(l10n.databaseRepairAction),
    );
    final help = TextButton(
      key: const ValueKey<String>('databaseRepairHelp'),
      onPressed: repairing
          ? null
          : () => unawaited(_getHelp(l10n.databaseRepairDetailsCopied)),
      child: Text(l10n.databaseRepairGetHelp),
    );
    // The same minimum width idle and busy, so the label swap never jumps.
    final repairBox = ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 160, maxWidth: 320),
      child: repair,
    );
    final helpBox = ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 120, maxWidth: 320),
      child: help,
    );

    return PopScope<void>(
      canPop: false,
      child: AppNoticeScope(
        notifier: _notices,
        child: Scaffold(
          body: Stack(
            children: <Widget>[
              SafeArea(
                child: Column(
                  children: <Widget>[
                    Expanded(
                      child: Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(32, 32, 32, 16),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 560),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                const SizedBox.square(
                                  dimension: 144,
                                  child: Center(child: NavisIcon(size: 132)),
                                ),
                                const SizedBox(height: 24),
                                Semantics(
                                  header: true,
                                  child: Text(
                                    l10n.databaseRepairTitle,
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.headlineSmall,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  l10n.databaseRepairIntro,
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 16),
                                _StepsCard(
                                  heading: l10n.databaseRepairListHeading,
                                  steps: steps,
                                ),
                                for (final paragraph in paragraphs) ...<Widget>[
                                  const SizedBox(height: 12),
                                  Text(
                                    paragraph,
                                    textAlign: TextAlign.center,
                                    style: body,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(32, 0, 32, 16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          // Outside the scroll body: the last line of a body
                          // that overflows a short window is never seen.
                          if (status == DatabaseRepairStatus.failed) ...[
                            Semantics(
                              liveRegion: true,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 560,
                                ),
                                child: Text(
                                  l10n.databaseRepairFailed,
                                  key: const ValueKey<String>(
                                    'databaseRepairFailure',
                                  ),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: theme.colorScheme.error,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                          ],
                          if (wide)
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: <Widget>[
                                repairBox,
                                const SizedBox(width: 16),
                                helpBox,
                              ],
                            )
                          else ...<Widget>[
                            repairBox,
                            const SizedBox(height: 4),
                            helpBox,
                          ],
                          const SizedBox(height: 8),
                          Text(
                            _desktop
                                ? l10n.databaseRepairGetHelpCaptionDesktop
                                : l10n.databaseRepairGetHelpCaptionMobile,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              AppNoticeHost(controller: _notices),
            ],
          ),
        ),
      ),
    );
  }
}

class _StepsCard extends StatelessWidget {
  const new({required this.heading, required this.steps});

  final String heading;
  final List<String> steps;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: NavisRadius.lgAll,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(heading, style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            for (final (index, step) in steps.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    SizedBox(width: 24, child: Text('${index + 1}.')),
                    Expanded(child: Text(step)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
