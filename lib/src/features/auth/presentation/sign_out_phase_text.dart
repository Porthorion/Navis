import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';

extension SignOutPhaseText on SessionTransition {
  /// What teardown is doing now, or null when no sign-out is in progress.
  String? phaseText(AppLocalizations l10n) => switch (this) {
    SessionTransition.idle => null,
    SessionTransition.stoppingSync => l10n.signOutStoppingSync,
    SessionTransition.clearingData => l10n.signOutClearingData,
    SessionTransition.finishing => l10n.signOutFinishing,
  };
}

/// [warning] that local data gets deleted, followed by what happens to the
/// music files, which differs on iOS.
String withKeptFilesNote(BuildContext context, String warning) {
  final l10n = AppLocalizations.of(context)!;
  final note = Theme.of(context).platform == TargetPlatform.iOS
      ? l10n.signOutKeptFilesNoteIOS
      : l10n.signOutKeptFilesNote;
  return '$warning\n\n$note';
}
