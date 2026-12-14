import 'dart:math' as math;

import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/domain/eq_response.dart';

/// The three listening zones the Equalizer page names.
enum EqZone { bass, mids, treble }

/// Each zone's frequency span, Hz: 250 Hz ends Bass, 4 kHz starts Treble.
const eqZoneSpans = <EqZone, (double, double)>{
  EqZone.bass: (20, 250),
  EqZone.mids: (250, 4000),
  EqZone.treble: (4000, 20000),
};

/// The zone a frequency belongs to: 250 Hz is Bass, 4 kHz is Treble.
EqZone eqZoneOf(double hz) => hz <= 250
    ? EqZone.bass
    : hz < 4000
    ? EqZone.mids
    : EqZone.treble;

String eqZoneLabel(AppLocalizations l10n, EqZone zone) => switch (zone) {
  EqZone.bass => l10n.eqZoneBass,
  EqZone.mids => l10n.eqZoneMids,
  EqZone.treble => l10n.eqZoneTreble,
};

/// Mean curve gain per zone: `curveDbAt` over 64 log-spaced points, curve only
/// (no preamp), so it matches the drawn curve. Null when the configuration or
/// sample rate is unsupported.
Map<EqZone, double>? eqZoneMeans(
  EqConfiguration configuration, {
  double sampleRate = 48000,
}) {
  final EqResponse response;
  try {
    response = EqResponse(configuration, sampleRate: sampleRate);
  } on FormatException {
    return null;
  }
  const points = 64;
  return {
    for (final MapEntry(key: zone, value: (low, high)) in eqZoneSpans.entries)
      zone:
          List.generate(points, (i) {
            final hz = low * math.pow(high / low, (i + .5) / points).toDouble();
            return response.curveDbAt(math.min(hz, sampleRate / 2 * .9999));
          }).reduce((a, b) => a + b) /
          points,
  };
}
