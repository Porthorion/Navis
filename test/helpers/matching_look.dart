import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/appearance_presets.dart';

/// [settings] with a saved, selected Look holding exactly their appearance, so
/// the Appearance pages show no Look status bar (an edited appearance on no
/// Look is Custom, which pins one under every page).
AppSettingsModel withMatchingAppearanceLook(AppSettingsModel settings) {
  final look = AppearanceLook(
    id: 'matching-look',
    name: 'Matching',
    snapshot: AppearanceSnapshot.capture(settings),
  );
  return settings.copyWith(
    appearanceLooks: [...settings.appearanceLooks, look],
    selectedAppearanceLookId: look.id,
  );
}
