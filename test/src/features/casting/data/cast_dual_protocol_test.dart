// BE-26: one picker row for a TV that answers both Google Cast and UPnP.
import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_discovery.dart';
import 'package:navis/src/features/casting/data/render/render_cache.dart';
import 'package:navis/src/features/casting/data/upnp_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/utils/app_logger.dart';

import '../../../../features/casting/googlecast/cast_test_support.dart' as cs;
import 'upnp_cast_controller_test.dart' as up;

const _s = Duration(seconds: 1);

/// A render cache whose close is scripted: the window the between-legs
/// teardown awaits in.
class _SlowCache extends Fake implements RenderCache {
  _SlowCache(this.onClose);
  final Future<void> Function() onClose;
  @override
  Future<void> sweepStale() async {}
  @override
  Future<void> close() => onClose();
}

// The fake UPnP TV lives at 192.168.1.50 with id `uuid:tv`.
const _upnpId = 'uuid:tv';
const _castId = 'cast-shield';

CastDevice _dev(
  String id,
  CastDeviceKind kind, {
  String name = 'x',
  CastDeviceIssue? issue,
}) => CastDevice(
  id: id,
  name: name,
  kind: kind,
  lastSeen: DateTime(2026),
  issue: issue,
);

/// A UPnP controller with a scripted Cast receiver at the same IP, in fakeAsync.
class D {
  new(
    this.async, {
    this.host = '192.168.1.50',
    this.model = 'Chromecast',
    Object? openError,
    Future<RenderCache> Function(D d)? makeRender,
  }) {
    mdns = up.FakeCastMdns();
    cast = cs.Rig(async);
    castDisc = CastDiscovery(
      io: mdns,
      lookup: (h) async => [InternetAddress(h)],
      dial: (_, _) =>
          refuse ? Future.error(const SocketException('refused')) : cast.dial(),
    );
    r = up.Rig(
      now: () => DateTime(2026).add(async.elapsed),
      openError: openError,
      castDiscovery: castDisc,
      makeRender: makeRender == null ? null : () => makeRender(this),
    );
  }

  final FakeAsync async;

  /// The Cast dial is refused (a SocketException).
  bool refuse = false;
  final String host;
  final String model;
  late final up.FakeCastMdns mdns;
  late final cs.Rig cast;
  late final CastDiscovery castDisc;
  late final up.Rig r;

  UpnpCastController get c => r.controller;
  CastSessionState get s => c.session;

  void pump([Duration d = Duration.zero]) {
    async.flushMicrotasks();
    if (d > Duration.zero) async.elapse(d);
  }

  void discover() {
    unawaited(c.startDiscovery());
    pump(_s);
    mdns.events.add(
      CastMdnsFound(
        name: 'Shield-1',
        host: host,
        port: 8009,
        txt: {'id': _castId, 'fn': 'Living Room Shield', 'md': model},
      ),
    );
    pump(const Duration(seconds: 5));
  }

  List<CastDevice> get rows => c.discovery.devices;

  int get castDials => cast.channels.length;

  Future<void> connect(String id, [Duration d = const Duration(seconds: 15)]) {
    final f = c.connect(id);
    pump(d);
    return f;
  }
}

void _t(
  String name,
  void Function(D d) body, {
  String host = '192.168.1.50',
  String model = 'Chromecast',
  Object? openError,
  Future<RenderCache> Function(D d)? makeRender,
}) => test(
  name,
  () => fakeAsync((async) {
    final d = D(
      async,
      host: host,
      model: model,
      openError: openError,
      makeRender: makeRender,
    );
    addTearDown(d.c.dispose);
    body(d);
    d.c.dispose();
    async.flushMicrotasks();
  }),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('merge (pure)', () {
    Uri? loc(String id) => switch (id) {
      'u1' || 'u2' => Uri.parse('http://10.0.0.5:8080/d.xml'),
      'u6' => Uri.parse('http://[fd00::5]:8080/d.xml'),
      'c1' => Uri.parse('cast://10.0.0.5:8009'),
      'c2' => Uri.parse('cast://10.0.0.5:8010'),
      'cg' => Uri.parse('cast://10.0.0.5:8011'),
      'other' => Uri.parse('cast://10.0.0.9:8009'),
      's1' => Uri.parse('http://10.0.0.5:1400/x.xml'),
      _ => null,
    };
    List<CastDevice> merge(
      List<CastDevice> upnp,
      List<CastDevice> cast, {
      Set<String> groups = const {},
    }) => mergeDualDevices(upnp, cast, loc, groups.contains);

    final u1 = _dev('u1', CastDeviceKind.upnp);
    final c1 = _dev('c1', CastDeviceKind.cast);

    test('one UPnP and one Cast on a host merge, whichever side is first', () {
      for (final rows in [
        merge([u1], [c1]),
        merge([u1], [c1].reversed.toList()),
      ]) {
        expect(rows, hasLength(1));
        expect(rows.single.id, 'c1');
        expect(rows.single.kind, CastDeviceKind.cast);
        expect(rows.single.alt?.id, 'u1');
        expect(rows.single.alt?.kind, CastDeviceKind.upnp);
        expect(rows.single.alt?.alt, isNull);
        expect(rows.single.matches('u1'), isTrue);
        expect(rows.single.matches('c1'), isTrue);
        expect(rows.single.matches('zz'), isFalse);
      }
    });

    test('a manual Cast entry merges and the row shows manual', () {
      final manual = CastDevice(
        id: 'c1',
        name: 'm',
        kind: CastDeviceKind.cast,
        lastSeen: DateTime(2026),
        manual: true,
      );
      final row = merge([u1], [manual]).single;
      expect(row.manual, isTrue);
      expect(row.alt?.manual, isFalse);
    });

    test('never merged: a Cast group, two UPnP, two Cast, Sonos, IPv6, other '
        'IP', () {
      // Cast group on the UPnP host.
      expect(
        merge([u1], [_dev('cg', CastDeviceKind.cast)], groups: {'cg'}),
        hasLength(2),
      );
      // Two plain UPnP renderers on one host.
      expect(merge([u1, _dev('u2', CastDeviceKind.upnp)], [c1]), hasLength(3));
      // Two Cast receivers on one host.
      expect(merge([u1], [c1, _dev('c2', CastDeviceKind.cast)]), hasLength(3));
      // A Sonos room on the Cast host.
      expect(merge([_dev('s1', CastDeviceKind.sonos)], [c1]), hasLength(2));
      // A UPnP renderer that needs the user (issue) is not plain.
      expect(
        merge(
          [
            _dev(
              'u1',
              CastDeviceKind.upnp,
              issue: CastDeviceIssue.upnpDisabled,
            ),
          ],
          [c1],
        ),
        hasLength(2),
      );
      // An IPv6 UPnP location never keys.
      expect(merge([_dev('u6', CastDeviceKind.upnp)], [c1]), hasLength(2));
      // Different IPs.
      expect(merge([u1], [_dev('other', CastDeviceKind.cast)]), hasLength(2));
      for (final r in merge([u1, _dev('u2', CastDeviceKind.upnp)], [c1])) {
        expect(r.alt, isNull);
      }
    });

    test('rowKey: the host while mergeable, stable when one side expires and '
        'returns; the id otherwise', () {
      final both = merge([u1], [c1]).single;
      final castOnly = merge(const [], [c1]).single;
      final upnpOnly = merge([u1], const []).single;
      expect(castOnly.id, 'c1');
      expect(upnpOnly.id, 'u1');
      expect({both.rowKey, castOnly.rowKey, upnpOnly.rowKey}, hasLength(1));
      expect(both.rowKey, '10.0.0.5');
      // Ambiguous or non-mergeable entries keep their id, so keys never clash.
      final crowd = merge([u1, _dev('u2', CastDeviceKind.upnp)], [c1]);
      expect(crowd.map((r) => r.rowKey).toSet(), hasLength(3));
      expect(_dev('x', CastDeviceKind.sonos).rowKey, 'x');
    });
  });

  group('discovery', () {
    _t('one row for the Cast and UPnP entries on one host', (d) {
      d.discover();
      expect(d.rows.map((r) => r.id), [_castId]);
      expect(d.rows.single.alt?.id, _upnpId);
      expect(d.rows.single.name, 'Living Room Shield');
    });

    _t('a Cast group on the UPnP host stays its own row', (d) {
      d.discover();
      expect(d.rows, hasLength(2));
      expect(d.rows.every((r) => r.alt == null), isTrue);
    }, model: 'Google Cast Group');

    _t('different IPs stay two rows', (d) {
      d.discover();
      expect(d.rows, hasLength(2));
    }, host: '192.168.1.77');

    _t('the Cast side expiring leaves the UPnP row, same rowKey', (d) {
      d.discover();
      final merged = d.rows.single;
      d.castDisc.forget(_castId);
      expect(d.rows.single.id, _upnpId);
      expect(d.rows.single.alt, isNull);
      expect(d.rows.single.rowKey, merged.rowKey);
    });
  });

  group('connect', () {
    _t('connect by the UPnP id reaches UPnP and never dials Cast', (d) {
      d.discover();
      unawaited(d.connect(_upnpId));
      expect(d.s.status, CastStatus.casting);
      expect(d.s.device?.kind, CastDeviceKind.upnp);
      expect(d.s.device?.id, _upnpId);
      expect(d.s.device?.alt?.id, _castId);
      expect(d.castDials, 0);
    });

    _t('connect by the Cast id reaches Cast', (d) {
      d.discover();
      unawaited(d.connect(_castId));
      expect(d.s.status, CastStatus.casting);
      expect(d.s.device?.kind, CastDeviceKind.cast);
      expect(d.s.device?.alt?.id, _upnpId);
      expect(d.r.notices, isEmpty);
    });

    _t('a Cast launch timeout falls back to UPnP: never idle, no notice, '
        'one WARNING', (d) {
      final lines = <String>[];
      AppLogger.debugWarningSink = lines.add;
      addTearDown(() => AppLogger.debugWarningSink = null);
      d.cast.launch = 'silent';
      d.discover();
      unawaited(d.connect(_castId));
      expect(d.r.statuses, [
        CastStatus.connecting,
        CastStatus.connecting,
        CastStatus.casting,
      ]);
      expect(d.s.device?.kind, CastDeviceKind.upnp);
      expect(d.s.device?.id, _upnpId);
      expect(d.s.device?.alt?.kind, CastDeviceKind.cast);
      expect(d.r.notices, isEmpty);
      expect(
        lines.where((l) => l.contains('Cast connect to cast')),
        hasLength(1),
      );
    });

    _t('a refused Cast dial falls back to UPnP too', (d) {
      d.refuse = true;
      d.discover();
      unawaited(d.connect(_castId));
      expect(d.s.status, CastStatus.casting);
      expect(d.s.device?.kind, CastDeviceKind.upnp);
    });

    _t('a late Cast event after the UPnP leg is live is ignored', (d) {
      d.cast.launch = 'silent';
      d.discover();
      unawaited(d.connect(_castId));
      expect(d.s.status, CastStatus.casting);
      final stale = d.cast.channels.first;
      stale.push(cs.castRecvNs, d.cast.status(1));
      stale.push(cs.castRecvNs, {'type': 'CLOSE', 'requestId': 0});
      d.pump(const Duration(seconds: 30));
      expect(d.s.status, CastStatus.casting);
      expect(d.s.device?.kind, CastDeviceKind.upnp);
      expect(d.r.notices, isEmpty);
    });

    _t('both legs failing gives exactly one notice and logs both durations', (
      d,
    ) {
      final lines = <String>[];
      AppLogger.debugWarningSink = lines.add;
      addTearDown(() => AppLogger.debugWarningSink = null);
      d.cast.launch = 'silent';
      d.r.rendererError = StateError('renderer gone');
      d.discover();
      unawaited(d.connect(_castId));
      expect(d.s.status, CastStatus.idle);
      expect(d.r.notices.whereType<HandedBackAfterFailure>(), hasLength(1));
      expect(
        lines.where((l) => l.contains('cast leg') && l.contains('ms')),
        isNotEmpty,
      );
    });

    _t('a disconnect between the legs leaves idle: no UPnP attempt, no '
        'notice', (d) {
      d.cast.launch = 'silent';
      d.discover();
      // The host close of the between-legs teardown is the gap.
      d.r.session.onClosing = () => unawaited(d.c.disconnect());
      unawaited(d.connect(_castId));
      expect(d.s.status, CastStatus.idle);
      expect(d.r.opened, isEmpty, reason: 'no UPnP renderer was opened');
      expect(d.r.notices, isEmpty);
    });

    _t('a newer connect between the legs wins', (d) {
      d.cast.launch = 'silent';
      d.discover();
      d.r.session.onClosing = () {
        d.r.session.onClosing = null;
        unawaited(d.c.connect(_upnpId));
      };
      unawaited(d.connect(_castId, const Duration(seconds: 30)));
      expect(d.s.status, CastStatus.casting);
      expect(d.s.device?.id, _upnpId);
      expect(d.r.opened, hasLength(1), reason: 'one UPnP open, not two');
      expect(d.r.notices, isEmpty);
    });

    _t('overtaken during the Cast attempt: no UPnP attempt', (d) {
      d.cast.launch = 'silent';
      d.discover();
      unawaited(d.connect(_castId, const Duration(seconds: 2)));
      unawaited(d.c.disconnect());
      d.pump(const Duration(seconds: 30));
      expect(d.s.status, CastStatus.idle);
      expect(d.r.opened, isEmpty);
      expect(d.r.notices, isEmpty);
    });

    _t('a non-allow-listed Cast failure (LAUNCH_ERROR) does not fall back', (
      d,
    ) {
      d.cast.launch = 'error';
      d.discover();
      unawaited(d.connect(_castId));
      expect(d.s.status, CastStatus.idle);
      expect(d.r.opened, isEmpty);
      expect(d.r.notices.whereType<HandedBackAfterFailure>(), hasLength(1));
    });

    _t('a proxy bind failure (a SocketException outside the Cast open) does '
        'not fall back', (d) {
      d.discover();
      unawaited(d.connect(_castId));
      expect(d.s.status, CastStatus.idle);
      expect(d.r.notices.whereType<HandedBackAfterFailure>(), hasLength(1));
      expect(d.r.opens, 1, reason: 'one host open: no UPnP leg');
      expect(d.castDials, 0);
      expect(d.r.opened, isEmpty);
    }, openError: const SocketException('bind'));

    _t('an explicit UPnP id never falls back to Cast', (d) {
      d.r.rendererError = StateError('renderer gone');
      d.discover();
      unawaited(d.connect(_upnpId));
      expect(d.s.status, CastStatus.idle);
      expect(d.castDials, 0);
      expect(d.r.notices.whereType<HandedBackAfterFailure>(), hasLength(1));
    });

    _t('a split while connecting does not strand the attempt', (d) {
      d.cast.launch = 'silent';
      d.discover();
      unawaited(d.c.connect(_castId));
      d.pump(const Duration(seconds: 2));
      // The Cast side expires mid-attempt: the row splits.
      d.castDisc.forget(_castId);
      expect(d.rows.single.id, _upnpId);
      d.pump(const Duration(seconds: 15));
      expect(d.s.status, CastStatus.casting);
      expect(d.s.device?.kind, CastDeviceKind.upnp);
      expect(d.r.notices, isEmpty);
    });

    var firstClose = true;
    _t(
      'a newer connect fired DURING the render-cache close keeps its relay '
      'host: the stale leg does not close it',
      (d) {
        d.cast.launch = 'silent';
        d.discover();
        unawaited(d.connect(_castId, const Duration(seconds: 40)));
        d.pump(const Duration(seconds: 30));
        expect(d.s.status, CastStatus.casting);
        expect(d.s.device?.id, _upnpId);
        expect(d.r.notices, isEmpty);
      },
      makeRender: (d) async {
        return _SlowCache(() async {
          if (!firstClose) return;
          firstClose = false;
          unawaited(d.c.connect(_upnpId));
          await Future<void>.delayed(const Duration(milliseconds: 1500));
        });
      },
    );

    _t('both legs failing: the next tap tries Cast first again', (d) {
      d.cast.launch = 'silent';
      d.r.rendererError = StateError('renderer gone');
      d.discover();
      unawaited(d.connect(_castId));
      expect(d.s.status, CastStatus.idle);
      final dials = d.castDials;
      // The TV wakes up: Cast works now.
      d.cast.launch = 'ok';
      unawaited(d.connect(_castId));
      expect(d.castDials, greaterThan(dials));
      expect(d.s.status, CastStatus.casting);
      expect(d.s.device?.kind, CastDeviceKind.cast);
    });

    _t('after a fallback the session carries the row name, the UPnP id/kind', (
      d,
    ) {
      d.cast.launch = 'silent';
      d.discover();
      unawaited(d.connect(_castId));
      expect(d.s.status, CastStatus.casting);
      expect(d.s.device?.name, 'Living Room Shield');
      expect(d.s.device?.kind, CastDeviceKind.upnp);
      expect(d.s.device?.id, _upnpId);
    });

    _t('both legs failing: the notice names the row, not the UPnP entry', (d) {
      d.cast.launch = 'silent';
      d.r.rendererError = StateError('renderer gone');
      d.discover();
      unawaited(d.connect(_castId));
      expect(
        d.r.notices.whereType<HandedBackAfterFailure>().single.deviceName,
        'Living Room Shield',
      );
    });

    _t('the prefer-alt note: the next connect starts on UPnP for 10 minutes, '
        'then Cast is tried first again', (d) {
      d.cast.launch = 'silent';
      d.discover();
      unawaited(d.connect(_castId));
      expect(d.s.device?.kind, CastDeviceKind.upnp);
      final dials = d.castDials;
      unawaited(d.c.disconnect());
      d.pump(const Duration(seconds: 5));
      // Within the window: straight to UPnP, no Cast dial.
      unawaited(d.connect(_castId, const Duration(seconds: 5)));
      expect(d.s.device?.kind, CastDeviceKind.upnp);
      expect(d.castDials, dials);
      unawaited(d.c.disconnect());
      d.pump(const Duration(minutes: 10));
      unawaited(d.connect(_castId));
      expect(d.castDials, greaterThan(dials));
    });
  });
}
