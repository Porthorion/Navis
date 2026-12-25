// ignore_for_file: type_annotate_public_apis, the simulated renderer is test-local.

/// Random volume presses against a simulated renderer, with the real
/// controller, transport lane and `RendererClient` (range mapping) on top.
///
/// The bounds come from what the renderer really was at, never from the rule
/// under test, so the file also runs against an older `lib`. More seeds:
/// `--dart-define=CAST_VOLUME_SEEDS=5000`, from another one on:
/// `--dart-define=CAST_VOLUME_FIRST=300`.
library;

import 'dart:async';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/upnp/renderer_client.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_transport.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:logger/logger.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:upnp_client/upnp_client.dart';
import 'package:xml/xml.dart';

import 'upnp_cast_controller_test.dart' show FakeRenderer, FakeTransport, Rig;

const _seeds = int.fromEnvironment('CAST_VOLUME_SEEDS', defaultValue: 300);
const _first = int.fromEnvironment('CAST_VOLUME_FIRST');

enum _Fault {
  none,

  /// Refused at once, nothing changed.
  refused,

  /// Landed, but the answer is an immediate error.
  errorAfterLanding,

  /// Landed, but no answer ever comes.
  lostAnswer,
}

/// What a renderer is and does: its real steps, rounding, answer lag and ramp.
class _Device {
  new(this.random, this.now) {
    units = [100, 100, 50, 30, 15, 10][random.nextInt(6)];
    declared = units <= 50 && random.nextBool();
    round = [
      (double v) => v.floorToDouble(),
      (double v) => v.ceilToDouble(),
      (double v) => v.roundToDouble(),
    ][random.nextInt(3)];
    lag = [0, 0, 300, 1000, 1500][random.nextInt(5)];
    // Share of the range per second; 0: at once.
    ramp = [0.0, 0.0, 0.2, 0.5][random.nextInt(4)];
    start = target = random.nextInt(units + 1) / units;
    trail.add((at: -100000, level: start));
  }

  final Random random;

  /// Milliseconds of the fake clock.
  final int Function() now;
  late final int units;
  late final bool declared;
  late final double Function(double) round;
  late final int lag;
  late final double ramp;
  late double start;
  late double target;
  var movedAt = 0;

  /// Where the level was, every time it was set.
  final trail = <({int at, double level})>[];

  int get max => declared ? units : 100;
  double get unit => 1 / units;

  double at(int ms) {
    if (ms < movedAt) {
      return trail.lastWhere((e) => e.at <= ms).level;
    }
    final way = target - start;
    final done = ramp == 0 ? 2.0 : ramp * (ms - movedAt) / 1000;
    return done >= way.abs() ? target : start + way.sign * done;
  }

  double get level => at(now());

  void move(double to) {
    // Sample the ramp that ends here, for `at` in the past.
    for (var t = movedAt; t < now(); t += 20) {
      trail.add((at: t, level: at(t)));
    }
    start = at(now());
    target = to;
    movedAt = now();
  }

  /// Takes a raw level: snapped to a real step.
  void set(int raw) {
    // Without the float noise: 40 of 100 is exactly 4 of 10.
    final exact = (raw / max * units * 1e6).roundToDouble() / 1e6;
    move(round(exact) / units);
  }

  int report() => (at(now() - lag) * max).round();

  /// The loudest it was since [ms].
  double loudest(int ms) {
    var top = level;
    for (var t = ms; t < now(); t += 20) {
      top = [top, at(t)].reduce((a, b) => a > b ? a : b);
    }
    return top;
  }

  @override
  String toString() =>
      'units $units${declared ? ' declared' : ''}, '
      '${round(1.4) == 2
          ? 'up'
          : round(1.6) == 1
          ? 'down'
          : 'nearest'}, '
      'lag $lag ms, ramp $ramp';
}

/// The renderer's RenderingControl: every call takes a while and may fail.
class _SimRc extends RenderingControlService {
  new(super.device, super.xml, this.sim) : super.fromXml();
  final _Sim sim;

  Future<void> _wire() =>
      Future<void>.delayed(Duration(milliseconds: 5 + sim.random.nextInt(60)));

  @override
  Future<ServiceDescription>
  getDescription() async => ServiceDescription.fromXml(
    this,
    XmlDocument.parse(
      '<scpd><serviceStateTable><stateVariable><name>Volume</name>'
      '<dataType>ui2</dataType>'
      '${sim.device.declared ? '<allowedValueRange><minimum>0</minimum>'
                '<maximum>${sim.device.max}</maximum></allowedValueRange>' : ''}'
      '</stateVariable></serviceStateTable></scpd>',
    ).rootElement,
  );

  @override
  Future<int> getVolume({int instanceId = 0, String channel = 'Master'}) async {
    await _wire();
    if (sim.failReads && sim.random.nextInt(12) == 0) {
      if (sim.random.nextBool()) throw Exception('reset');
      return Completer<int>().future;
    }
    final answer = sim.reported = sim.device.report();
    await _wire();
    return answer;
  }

  @override
  Future<void> setVolume({
    int instanceId = 0,
    String channel = 'Master',
    int volume = 0,
  }) async {
    sim.sent();
    await _wire();
    final fault = sim.nextFault(volume);
    sim.received(volume, fault);
    if (fault != _Fault.refused) sim.device.set(volume);
    if (fault == _Fault.lostAnswer) return Completer<void>().future;
    if (fault != _Fault.none) throw Exception('reset');
    await _wire();
    sim.accepted(volume);
  }
}

class _SimRenderer extends FakeRenderer {
  new(this.client);
  final RendererClient client;
  @override
  Future<double> volume() => client.volume();
  @override
  Future<void> setVolume(double fraction) => client.setVolume(fraction);
}

/// The real transport's volume lane.
class _SimTransport extends FakeTransport {
  new(RendererClient client)
    : lane = UpnpTransport(
        client: client,
        present: (_) async => throw UnimplementedError(),
        unregister: (_) {},
      );
  final UpnpTransport lane;
  @override
  Future<void> setVolume(double volume) => lane.setVolume(volume);
}

class _Sim {
  new(this.seed, this.async) : random = Random(seed) {
    device = _Device(random, () => async.elapsed.inMilliseconds);
    final root = XmlDocument.parse(
      '<device><deviceType>urn:schemas-upnp-org:device:MediaRenderer:1'
      '</deviceType><friendlyName>Sim</friendlyName><UDN>uuid:tv</UDN></device>',
    ).rootElement;
    final media = MediaRenderer.fromXml(
      root,
      'http://192.168.1.50/d.xml',
      'http://192.168.1.50/d.xml',
    );
    final rc = _SimRc(
      media,
      XmlDocument.parse(
        '<service><serviceType>'
        'urn:schemas-upnp-org:service:RenderingControl:1</serviceType>'
        '<SCPDURL>/s.xml</SCPDURL><controlURL>/c</controlURL></service>',
      ).rootElement,
      this,
    );
    media.services = [rc];
    final client = RendererClient(media);
    rig = Rig(
      withRenderer: _SimRenderer(client),
      withTransport: _SimTransport(client),
      now: async.getClock(DateTime(2026)).now,
    );
    unawaited(rig.connect());
    async.elapse(const Duration(seconds: 2));
    expect(rig.controller.session.status, CastStatus.casting);
    expect(rig.controller.session.capabilities.volume, isTrue);
  }

  final int seed;
  final FakeAsync async;
  final Random random;
  late final _Device device;
  late final Rig rig;
  final log = <String>[];
  final broken = <String>[];

  /// What led to the first of them.
  var before = '';

  var faults = false;
  var failReads = false;

  /// What becomes of a write of 0.8, once.
  _Fault? at80;

  int get ms => async.elapsed.inMilliseconds;
  double get step => rig.controller.session.volumeStep / 100;

  _Fault nextFault(int raw) {
    if (at80 case final fault? when (raw / device.max - 0.8).abs() < 0.04) {
      at80 = null;
      return fault;
    }
    if (!faults || random.nextInt(8) != 0) return _Fault.none;
    return _Fault.values[1 + random.nextInt(3)];
  }

  // What was asked for since the last write went out, and what that one had to
  // cover.
  final ups = <int>[];
  double? asked;
  var sentUps = 0;
  double? sentAsked;

  // The last write it answered, and what moved the level since: its remote
  // (when), or a write without an answer.
  double? written;
  var reported = 0;
  var reportBefore = 0;
  var wasAt = 0;
  var landed = 0.0;
  var levelBefore = 0.0;
  var cameFrom = 0.0;
  var writtenAt = 0;
  int? remoteAt;
  var unanswered = false;
  final writes = <double>[];

  void note(String line) => log.add('${ms.toString().padLeft(6)} $line');

  void up() {
    note('up');
    ups.add(ms);
    unawaited(rig.controller.stepVolume(1));
  }

  void down() {
    note('down');
    unawaited(rig.controller.stepVolume(-1));
  }

  void set(double v) {
    note('set $v');
    asked = v;
    ups.clear();
    unawaited(rig.controller.setVolume(v));
  }

  void remote(double v) {
    device.move((v * device.units).round() / device.units);
    remoteAt = ms;
    note('REMOTE ${device.target}');
  }

  void sent() {
    // A press waits at most for a read and a write that get no answer.
    ups.removeWhere((at) => at < ms - 6500);
    reportBefore = reported;
    levelBefore = device.target;
    sentUps = ups.length;
    sentAsked = asked;
    ups.clear();
    asked = null;
  }

  void _waiting(int presses) => ups.addAll(List.filled(presses, ms));

  void received(int raw, _Fault fault) {
    final v = raw / device.max;
    writes.add(v);
    // Both the read a press counts from and this write travel for a while, and
    // the read answers what the device was at a lag ago.
    final real = device.loudest(ms - device.lag - 250);
    // The written level counts until the device could have said otherwise. A
    // remote used within 2 s of the write looks like a ramp still on its way.
    final standing =
        written != null &&
        !unanswered &&
        (remoteAt == null ||
            remoteAt! > ms - device.lag - 250 ||
            ms - writtenAt < 2200);
    var bound = real;
    if (sentUps > 0 && standing) bound = max(bound, written!);
    if (sentAsked case final a?) bound = max(bound, a);
    bound += sentUps * step;
    // Half a declared unit for the report and for the write; down also the
    // device's own rounding. A remote that left it where it was reported before
    // the write or where the write put it, or that was used within 2 s of it,
    // looks like a coarse device rounding the write: up to 0.1.
    final hidden =
        remoteAt != null &&
        (reported == wasAt ||
            device.target == cameFrom ||
            device.target == landed ||
            remoteAt! - writtenAt < 2200);
    final slack =
        1 / device.max +
        1e-6 +
        (sentUps == 0 ? device.unit : 0) +
        (hidden ? 0.1 : 0);
    note(
      'WRITE $v ${fault.name} (real ${device.level.toStringAsFixed(3)}, '
      'bound ${bound.toStringAsFixed(3)})',
    );
    if (v > bound + slack) {
      breaks('I1: wrote $v, allowed ${bound.toStringAsFixed(3)}');
    }
    if (fault == _Fault.none) {
      // A press may also wait for the write after this one.
      _waiting(((bound - v) / step + 1e-6).floor().clamp(0, sentUps));
      return;
    }
    unanswered = true;
    // Presses made since may still go for what this one was asked.
    _waiting(sentUps);
    asked ??= sentAsked;
  }

  void accepted(int raw) {
    wasAt = reportBefore;
    cameFrom = levelBefore;
    landed = device.target;
    written = raw / device.max;
    writtenAt = ms;
    unanswered = false;
    remoteAt = null;
  }

  void wait(int milliseconds) =>
      async.elapse(Duration(milliseconds: milliseconds));

  void breaks(String what) {
    if (broken.isEmpty) before = log.skip(max(0, log.length - 14)).join('\n');
    broken.add(what);
  }

  void check() {
    if (broken.isNotEmpty) {
      fail('seed $seed ($device)\n${broken.join('\n')}\n$before');
    }
  }
}

/// Runs [body] for every seed; reports how many failed, and the first few.
void _seeded(String name, void Function(_Sim sim) body) {
  test('$name ($_seeds seeds)', () {
    final failed = <String>[];
    for (final seed in [
      for (var i = 0; i < _seeds; i++) _first + i,
      // A poll that answers in the middle of a press.
      ...[8181, 8804],
    ]) {
      try {
        fakeAsync((async) {
          final sim = _Sim(seed, async);
          try {
            body(sim);
            sim.check();
          } finally {
            sim.rig.controller.dispose();
            async.elapse(const Duration(seconds: 40));
          }
        });
      } on TestFailure catch (e) {
        failed.add(e.message ?? '');
      }
    }
    if (failed.isEmpty) return;
    fail(
      '${failed.length} of $_seeds seeds failed\n'
      '${failed.take(6).join('\n\n')}',
    );
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppLogger.debugLogger = Logger(level: Level.off));

  _seeded('no press is louder than the renderer and one step allow', (sim) {
    final random = sim.random;
    sim
      ..faults = sim.seed.isOdd
      ..failReads = sim.seed % 4 == 3;
    for (var i = 0; i < 40; i++) {
      switch (random.nextInt(12)) {
        case < 4:
          sim.up();
        case < 8:
          sim.down();
        case 8 || 9:
          sim.set(random.nextInt(21) / 20);
        case _:
          sim.remote(random.nextInt(21) / 20);
      }
      sim.wait([20, 80, 300, 900, 1800, 3000, 7000][random.nextInt(7)]);
    }
    sim.check();

    // The newest press always lands, whatever became of the one before.
    sim
      ..faults = false
      ..failReads = false
      ..wait(15000);
    final last = [0.2, 0.5][random.nextInt(2)];
    sim
      ..set(0.2)
      ..wait(random.nextInt(500))
      ..at80 = _Fault.values[random.nextInt(4)]
      ..set(0.8)
      ..wait(random.nextInt(500))
      ..set(last)
      ..wait(25000);
    final near = sim.device.unit + 0.011;
    if ((sim.device.level - last).abs() > near) {
      sim.breaks('I3: ended at ${sim.device.level}, asked for $last');
    }
    // And the app shows the level it ended at; mute mutes.
    final shown = sim.rig.controller.session.volume;
    if ((sim.device.level - shown).abs() > near) {
      sim.breaks('shows $shown at ${sim.device.level}');
    }
    sim
      ..remote(0.6)
      ..wait(random.nextInt(8000))
      ..set(0)
      ..wait(15000);
    if (sim.device.level != 0) {
      sim.breaks('I4: muted, but at ${sim.device.level}');
    }
  });

  _seeded('turning back within the lag counts from the level written', (sim) {
    final random = sim.random;
    // What it reports meanwhile are the levels Navis wrote on the way.
    double shown() => sim.rig.controller.session.volume;
    sim
      ..set(0.6)
      ..wait(8000);
    for (var i = 0; i < 10; i++) {
      sim
        ..down()
        ..wait(60);
    }
    // Long enough for the last of them to land.
    sim.wait([550, 700, 1000][random.nextInt(3)]);
    final turned = shown();
    final from = sim.writes.length;
    for (var i = 0; i < 12; i++) {
      sim
        ..up()
        ..wait([50, 200, 700][random.nextInt(3)]);
    }
    sim.wait(300);
    final held = sim.writes.skip(from).toList();
    if ((shown() - turned - 12 * sim.step).abs() > sim.device.unit + 0.011) {
      sim.breaks('I2: 12 presses up from $turned ended at ${shown()}: $held');
    }

    // The same with a mute, and a poll that may answer in between.
    sim
      ..wait(random.nextInt(5000))
      ..set(0)
      ..wait(600)
      ..set(0.6);
    for (var i = 0; i < 15; i++) {
      sim.wait(100);
      if (i > 3 && (shown() - 0.6).abs() > sim.device.unit) {
        sim.breaks('I4: unmuted to 0.6, shows ${shown()}');
      }
    }
    sim
      ..up()
      ..wait(300);
    if ((sim.writes.last - 0.6 - sim.step).abs() > sim.device.unit + 0.011) {
      sim.breaks('I4: unmuted to 0.6, a press up wrote ${sim.writes.last}');
    }
  });

  _seeded('repeated presses reach the end of the range', (sim) {
    final random = sim.random;
    final cadence = [100, 300, 1500, 2000, 2500, 7000][random.nextInt(6)];
    sim.wait(random.nextInt(6000));
    for (final direction in random.nextBool() ? const [1, -1] : const [-1, 1]) {
      sim.note('hold $direction every $cadence ms');
      final from = sim.writes.length;
      for (var i = 0; i < 60; i++) {
        direction > 0 ? sim.up() : sim.down();
        sim.wait(cadence);
      }
      final held = sim.writes.skip(from).toList();
      sim.wait(8000);
      if (sim.device.level != (direction > 0 ? 1 : 0)) {
        sim.breaks('I2: 60 presses ended at ${sim.device.level}: $held');
      }
      // At the end the other way counts at once, whatever is still pending.
      for (var i = 0; i < 12; i++) {
        i < 8 == direction > 0 ? sim.up() : sim.down();
      }
      sim.wait(8000);
      final moved = 1 - 4 * sim.step;
      final wanted = direction > 0 ? moved : 1 - moved;
      if ((sim.device.level - wanted).abs() > sim.device.unit + 0.011) {
        sim.breaks('I2: turned back, at ${sim.device.level}');
      }
      // A ramp slower than the presses may be counted from where it is.
      if (sim.device.ramp > 0) continue;
      for (var i = 1; i < held.length; i++) {
        if ((held[i] - held[i - 1]) * direction < -1e-9) {
          sim.breaks('I2: went back from ${held[i - 1]} to ${held[i]}');
          break;
        }
      }
    }
  });
}
