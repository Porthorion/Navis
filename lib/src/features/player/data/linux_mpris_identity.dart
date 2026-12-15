/// The app id of the stock Navis build; any other recognised id is a
/// `NAVIS_APP_ID_SUFFIX` build such as `com.navis.app.navis.dev`.
const _defaultAppId = 'com.navis.app.navis';
const _busPrefix = 'org.mpris.MediaPlayer2.';

/// Same grammar as the suffix check in `linux/CMakeLists.txt`.
final _suffixPattern = RegExp(r'^\.[a-z][a-z0-9_]*$');

/// What this install announces on the MPRIS bus.
class MprisIdentity {
  const new(this._busSuffix, this.identity, this.desktopEntry);

  /// The stock identity for a null, default or unrecognised [appId]; a
  /// suffixed id (`...navis.dev`) gets its own bus name and `Navis Dev`.
  factory forAppId(String? appId) {
    final suffix = appId?.startsWith('$_defaultAppId.') ?? false
        ? appId!.substring(_defaultAppId.length)
        : '';
    if (!_suffixPattern.hasMatch(suffix)) {
      return const MprisIdentity('navis', 'Navis', null);
    }
    final words = suffix.substring(1).split('_');
    return MprisIdentity(
      'navis_${words.join('_')}',
      'Navis ${words.map((w) => w[0].toUpperCase() + w.substring(1)).join(' ')}',
      appId,
    );
  }

  final String _busSuffix;

  /// `Identity` root property.
  final String identity;

  /// `DesktopEntry` root property; null (property omitted) for the stock id.
  final String? desktopEntry;

  /// The well-known name to claim first.
  String get busName => '$_busPrefix$_busSuffix';

  /// The name used when [busName] is already owned by another process.
  String fallbackBusName(int pid) => '$busName.instance$pid';
}
