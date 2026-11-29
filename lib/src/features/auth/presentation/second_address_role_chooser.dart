import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';

/// Example URL shown in the second-address field for the chosen role.
String secondAddressHint({required bool isHome}) =>
    isHome ? 'https://192.168.1.20:4533' : 'https://music.example.com';

/// The home / outside choice for a second address, shared by sign-in and
/// Server Information. Two radio tiles rather than a segmented button: each
/// explains itself and holds up at large text scales. `true` = home network.
class SecondAddressRoleChooser extends StatelessWidget {
  const new({super.key, required this.isHome, required this.onChanged});

  final bool isHome;

  /// Null disables both options (a probe is running).
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return RadioGroup<bool>(
      groupValue: isHome,
      onChanged: (value) {
        if (value != null) onChanged?.call(value);
      },
      child: Column(
        children: <Widget>[
          RadioListTile<bool>(
            key: const ValueKey<String>('secondAddressRoleHome'),
            contentPadding: EdgeInsets.zero,
            enabled: onChanged != null,
            value: true,
            title: Text(l10n.loginRoleHome),
            subtitle: Text(l10n.loginRoleHomeHint),
          ),
          RadioListTile<bool>(
            key: const ValueKey<String>('secondAddressRoleOutside'),
            contentPadding: EdgeInsets.zero,
            enabled: onChanged != null,
            value: false,
            title: Text(l10n.loginRoleOutside),
            subtitle: Text(l10n.loginRoleOutsideHint),
          ),
        ],
      ),
    );
  }
}
