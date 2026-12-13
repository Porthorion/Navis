import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';
import 'package:navis/src/features/cache/data/library_cache_reset_service.dart';
import 'package:navis/src/features/casting/data/drift_cast_device_settings_store.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';

import '../../helpers/test_database.dart';

CastDevice _device(
  String id, {
  String name = 'TV',
  int seen = 1,
  bool manual = false,
}) => CastDevice(
  id: id,
  name: name,
  kind: CastDeviceKind.upnp,
  manual: manual,
  lastSeen: DateTime.fromMillisecondsSinceEpoch(seen),
);

const kReservedOff = 'audio_processing_off';
var today = DateTime.utc(2026, 12, 13);
int day(DateTime d) => d.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;

void main() {
  if (!sqliteAvailable) return;
  setUp(() => today = DateTime.utc(2026, 12, 13));
  late NavisDatabase db;
  late DriftCastDeviceSettingsStore store;
  setUp(() {
    db = createTestDatabase();
    store = DriftCastDeviceSettingsStore(db, now: () => today);
  });
  tearDown(() => db.close());

  group('settings', () {
    test('an unknown id reads defaults with the frozen UPnP flags', () async {
      final s = await store.read('uuid:none');
      expect(s.deviceId, 'uuid:none');
      expect(s.gapless, isTrue);
      expect(s.enabledFlagIds, isEmpty);
      expect(s.volumeStep, 5);
      expect(s.streamMode, CastStreamMode.proxy);
      expect(s.supportsSetNext, isNull);
      expect(s.availableFlags.map((f) => f.id), [
        'poll_only',
        'stop_before_load',
        'plain_protocol_info',
        'always_transcode_mp3',
        'no_volume',
      ]);
      expect(s.availableFlags.every((f) => f.labelKey == f.id), isTrue);
      expect(await db.select(db.castDevicesTable).get(), isEmpty);
    });

    test(
      'round trip keeps flag order and every supportsSetNext state',
      () async {
        for (final probed in <bool?>[null, true, false]) {
          await store.write(
            CastDeviceSettings(
              deviceId: 'uuid:a',
              gapless: false,
              enabledFlagIds: const {
                'no_volume',
                'poll_only',
                'stop_before_load',
              },
              volumeStep: 10,
              streamMode: CastStreamMode.directApiKey,
              supportsSetNext: probed,
            ),
          );
          final s = await store.read('uuid:a');
          expect(s.gapless, isFalse);
          expect(s.enabledFlagIds.toList(), [
            'no_volume',
            'poll_only',
            'stop_before_load',
          ]);
          expect(s.volumeStep, 10);
          expect(s.streamMode, CastStreamMode.directApiKey);
          expect(s.supportsSetNext, probed);
        }
      },
    );

    test('an unknown stream mode reads as proxy', () async {
      await db.customStatement(
        "INSERT INTO cast_devices (id, stream_mode) VALUES ('uuid:a', 'bogus')",
      );
      expect((await store.read('uuid:a')).streamMode, CastStreamMode.proxy);
    });

    test('the volume step is clamped to 1..25 on write and read', () async {
      for (final (input, expected) in [(0, 1), (-4, 1), (99, 25), (7, 7)]) {
        await store.write(CastDeviceSettings(deviceId: 'a', volumeStep: input));
        expect((await store.read('a')).volumeStep, expected);
      }
      await db.customStatement(
        "INSERT INTO cast_devices (id, volume_step) VALUES ('b', 400)",
      );
      expect((await store.read('b')).volumeStep, 25);
    });

    test('a removed flag id is ignored on read but kept on write', () async {
      await db.customStatement(
        'INSERT INTO cast_devices (id, enabled_flags) '
        "VALUES ('a', '[\"gone_flag\",\"poll_only\"]')",
      );
      expect((await store.read('a')).enabledFlagIds, {'poll_only'});
      await store.write(
        const CastDeviceSettings(deviceId: 'a', enabledFlagIds: {'no_volume'}),
      );
      expect((await store.read('a')).enabledFlagIds, {'no_volume'});
      final raw =
          (await db.select(db.castDevicesTable).getSingle()).enabledFlags;
      expect(raw, containsAll(['gone_flag', 'no_volume']));
      expect(raw, isNot(contains('poll_only')));
    });
  });

  group('audio processing', () {
    Future<List<String>> raw() async =>
        (await db.select(db.castDevicesTable).getSingle()).enabledFlags;

    test('defaults to auto', () async {
      expect((await store.read('a')).audioProcessing, CastAudioProcessing.auto);
    });

    test('off persists, stays out of the flag lists, auto clears it', () async {
      await store.write(
        const CastDeviceSettings(
          deviceId: 'a',
          enabledFlagIds: {'no_volume'},
          audioProcessing: CastAudioProcessing.off,
        ),
      );
      final s = await store.read('a');
      expect(s.audioProcessing, CastAudioProcessing.off);
      expect(s.enabledFlagIds, {'no_volume'});
      expect(s.availableFlags.map((f) => f.id), isNot(contains(kReservedOff)));
      expect(await raw(), contains(kReservedOff));

      await store.write(const CastDeviceSettings(deviceId: 'a'));
      expect((await store.read('a')).audioProcessing, CastAudioProcessing.auto);
      expect(await raw(), isNot(contains(kReservedOff)));
    });

    test('other unknown ids survive an off round trip', () async {
      await db.customStatement(
        'INSERT INTO cast_devices (id, enabled_flags) '
        "VALUES ('a', '[\"gone_flag\"]')",
      );
      await store.write(
        const CastDeviceSettings(
          deviceId: 'a',
          audioProcessing: CastAudioProcessing.off,
        ),
      );
      expect(await raw(), containsAll(['gone_flag', kReservedOff]));
      await store.write(const CastDeviceSettings(deviceId: 'a'));
      expect(await raw(), ['gone_flag']);
    });
  });

  group('no_crossfade and xf_stall (BE-31 C, A2)', () {
    Future<List<String>> raw() async =>
        (await db.select(db.castDevicesTable).getSingle()).enabledFlags;

    test('marks are dated, read live and kept by unrelated writes', () async {
      await store.markNoCrossfade('a');
      await store.markCrossfadeStall('a');
      await store.markNoCrossfade('a'); // replaces, never duplicates
      var s = await store.read('a');
      expect((s.noCrossfade, s.crossfadeStall), (true, true));
      expect(s.enabledFlagIds, isEmpty);
      await store.write(const CastDeviceSettings(deviceId: 'a', volumeStep: 9));
      final ids = await raw();
      expect(ids, hasLength(2));
      expect(ids, contains('no_crossfade:${day(today)}'));
      expect(ids, contains('xf_stall:${day(today)}'));
      s = await store.read('a');
      expect((s.noCrossfade, s.crossfadeStall), (true, true));
    });

    test(
      'no_crossfade expires after 30 days, xf_stall after 14; write drops them',
      () async {
        await store.markNoCrossfade('a');
        await store.markCrossfadeStall('a');
        today = today.add(const Duration(days: 14));
        var s = await store.read('a');
        expect((s.noCrossfade, s.crossfadeStall), (true, true));
        today = today.add(const Duration(days: 1));
        s = await store.read('a');
        expect((s.noCrossfade, s.crossfadeStall), (true, false));
        today = today.add(const Duration(days: 16));
        s = await store.read('a');
        expect((s.noCrossfade, s.crossfadeStall), (false, false));
        await store.write(const CastDeviceSettings(deviceId: 'a'));
        expect(await raw(), isEmpty);
      },
    );

    test(
      'a future-dated mark (the clock moved back) counts as expired',
      () async {
        await store.markNoCrossfade('a');
        await store.markCrossfadeStall('a');
        today = today.subtract(const Duration(days: 1));
        final s = await store.read('a');
        expect((s.noCrossfade, s.crossfadeStall), (false, false));
        await store.write(const CastDeviceSettings(deviceId: 'a'));
        expect(await raw(), isEmpty);
      },
    );

    test('processing off clears both, auto afterwards stays clear', () async {
      await store.markNoCrossfade('a');
      await store.markCrossfadeStall('a');
      await store.write(
        const CastDeviceSettings(
          deviceId: 'a',
          audioProcessing: CastAudioProcessing.off,
        ),
      );
      final s = await store.read('a');
      expect((s.noCrossfade, s.crossfadeStall), (false, false));
      expect(await raw(), [kReservedOff]);
    });
  });

  group('no_rendered', () {
    test(
      'markNoRendered is read-only state kept by unrelated writes',
      () async {
        expect((await store.read('a')).noRendered, isFalse);
        await store.markNoRendered('a');
        await store.markNoRendered('a');
        var s = await store.read('a');
        expect(s.noRendered, isTrue);
        expect(s.enabledFlagIds, isEmpty);
        expect(
          s.availableFlags.map((f) => f.id),
          isNot(contains('no_rendered')),
        );
        await store.write(
          const CastDeviceSettings(deviceId: 'a', volumeStep: 9),
        );
        s = await store.read('a');
        expect(s.noRendered, isTrue);
        expect(s.volumeStep, 9);
        expect(
          (await db.select(db.castDevicesTable).getSingle()).enabledFlags,
          ['no_rendered'],
        );
      },
    );

    test('off clears it, auto after off renders again', () async {
      await store.markNoRendered('a');
      await store.write(
        const CastDeviceSettings(
          deviceId: 'a',
          audioProcessing: CastAudioProcessing.off,
        ),
      );
      var s = await store.read('a');
      expect(s.noRendered, isFalse);
      expect(s.audioProcessing, CastAudioProcessing.off);
      await store.write(const CastDeviceSettings(deviceId: 'a'));
      s = await store.read('a');
      expect(s.noRendered, isFalse);
      expect(s.audioProcessing, CastAudioProcessing.auto);
    });
  });

  group('known devices', () {
    test(
      'write before remember stays hidden and never names the row',
      () async {
        await store.write(
          const CastDeviceSettings(deviceId: 'a', volumeStep: 9),
        );
        expect(await store.watchKnownDevices().first, isEmpty);
      },
    );

    test('remember then write keeps name, location and manual', () async {
      await store.remember(
        _device('a', name: 'Living room', manual: true),
        location: 'http://192.168.1.5:1400/desc.xml',
      );
      await store.write(const CastDeviceSettings(deviceId: 'a', volumeStep: 9));
      final row = await db.select(db.castDevicesTable).getSingle();
      expect(row.name, 'Living room');
      expect(row.location, 'http://192.168.1.5:1400/desc.xml');
      expect(row.manual, isTrue);
      expect(row.volumeStep, 9);
      expect(
        (await store.watchKnownDevices().first).single.name,
        'Living room',
      );
    });

    test('remember keeps settings and an earlier location', () async {
      await store.write(const CastDeviceSettings(deviceId: 'a', volumeStep: 9));
      await store.remember(_device('a'), location: 'http://h/d.xml');
      await store.remember(_device('a', name: 'Renamed', seen: 5));
      final row = await db.select(db.castDevicesTable).getSingle();
      expect(row.volumeStep, 9);
      expect(row.location, 'http://h/d.xml');
      expect(row.name, 'Renamed');
      expect(row.lastSeen, 5);
    });

    test('an empty name falls back to the location host', () async {
      await store.remember(
        _device('a', name: ''),
        location: 'http://192.168.1.7:8080/desc.xml',
      );
      expect(
        (await store.watchKnownDevices().first).single.name,
        '192.168.1.7',
      );
    });

    test('a rediscovered manual device stays manual', () async {
      await store.remember(_device('a', manual: true));
      await store.remember(_device('a', seen: 5));
      final known = await store.watchKnownDevices().first;
      expect(known.single.manual, isTrue);
      await store.remember(_device('b'));
      await store.remember(_device('b', manual: true, seen: 2));
      expect((await store.watchKnownDevices().first).last.manual, isTrue);
    });

    test('an empty or blank incoming name keeps the stored one', () async {
      await store.remember(_device('a', name: 'Living room'));
      await store.remember(_device('a', name: ''), location: 'http://h/d.xml');
      await store.remember(_device('a', name: '  '));
      expect(
        (await store.watchKnownDevices().first).single.name,
        'Living room',
      );
      await store.remember(_device('b', name: '   '));
      expect((await store.watchKnownDevices().first).last.name, 'b');
      await store.write(const CastDeviceSettings(deviceId: 'c'));
      await store.remember(_device('c', name: ' '), location: 'http://h2:1/x');
      final names = {
        for (final d in await store.watchKnownDevices().first) d.id: d.name,
      };
      expect(names['c'], 'h2');
    });

    test('remember never moves lastSeen backwards', () async {
      await store.remember(_device('a', seen: 9));
      await store.remember(_device('a', seen: 3));
      expect(
        (await store.watchKnownDevices().first).single.lastSeen,
        DateTime.fromMillisecondsSinceEpoch(9),
      );
      await store.remember(_device('a', seen: 12));
      expect(
        (await store.watchKnownDevices().first).single.lastSeen,
        DateTime.fromMillisecondsSinceEpoch(12),
      );
    });

    test('equal lastSeen sorts by id', () async {
      await store.remember(_device('b', seen: 4));
      await store.remember(_device('a', seen: 4));
      expect((await store.watchKnownDevices().first).map((d) => d.id), [
        'a',
        'b',
      ]);
    });

    test('a settings write does not re-emit the known devices', () async {
      var emissions = 0;
      final sub = store.watchKnownDevices().listen((_) => emissions++);
      await Future<void>.delayed(Duration.zero);
      await store.remember(_device('a'));
      await Future<void>.delayed(Duration.zero);
      final before = emissions;
      await store.write(const CastDeviceSettings(deviceId: 'a', volumeStep: 9));
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(emissions, before);
    });

    test('lists named rows, newest lastSeen first', () async {
      await store.remember(_device('old', name: 'Old', seen: 1));
      await store.remember(_device('new', name: 'New', seen: 9, manual: true));
      await store.write(const CastDeviceSettings(deviceId: 'hidden'));
      final known = await store.watchKnownDevices().first;
      expect(known.map((d) => d.id), ['new', 'old']);
      expect(known.first.manual, isTrue);
      expect(known.first.kind, CastDeviceKind.upnp);
      expect(known.first.lastSeen, DateTime.fromMillisecondsSinceEpoch(9));
    });

    test('CastDeviceKind.cast round-trips remember, watch and read', () async {
      await store.remember(
        CastDevice(
          id: 'cast:abc',
          name: 'Living Room TV',
          kind: CastDeviceKind.cast,
          lastSeen: DateTime.fromMillisecondsSinceEpoch(1),
        ),
      );
      final known = await store.watchKnownDevices().first;
      expect(known.single.kind, CastDeviceKind.cast);
      expect(known.single.name, 'Living Room TV');
      final s = await store.read('cast:abc', kind: CastDeviceKind.cast);
      expect(s.deviceId, 'cast:abc');
      expect(s.enabledFlagIds, isEmpty);
    });

    test(
      'CastDeviceKind.sonos round-trips and gets the Sonos flag list',
      () async {
        await store.remember(
          CastDevice(
            id: 'uuid:RINCON_A01400',
            name: 'Living Room',
            kind: CastDeviceKind.sonos,
            lastSeen: DateTime.fromMillisecondsSinceEpoch(1),
          ),
        );
        expect(
          (await store.watchKnownDevices().first).single.kind,
          CastDeviceKind.sonos,
        );
        final s = await store.read('uuid:RINCON_A01400');
        expect(s.availableFlags.map((f) => f.id), [
          'always_transcode_mp3',
          'no_volume',
        ]);
        expect(s.enabledFlagIds, isEmpty);
      },
    );

    group('read(kind:) fallback', () {
      const sonosIds = ['always_transcode_mp3', 'no_volume'];
      List<String> ids(CastDeviceSettings s) => [
        for (final f in s.availableFlags) f.id,
      ];

      test('no row: the kind picks the flag list', () async {
        expect(
          ids(await store.read('uuid:new', kind: CastDeviceKind.sonos)),
          sonosIds,
        );
        expect(
          ids(await store.read('uuid:new', kind: CastDeviceKind.upnp)),
          ids(await store.read('uuid:new')),
        );
      });

      test('a row without a kind: the kind picks the flag list', () async {
        await store.write(const CastDeviceSettings(deviceId: 'uuid:bare'));
        expect(
          ids(await store.read('uuid:bare', kind: CastDeviceKind.sonos)),
          sonosIds,
        );
        expect(ids(await store.read('uuid:bare')), isNot(sonosIds));
      });

      test('a stored row kind wins over the argument', () async {
        await store.remember(_device('uuid:up'));
        await store.remember(
          CastDevice(
            id: 'uuid:so',
            name: 'Room',
            kind: CastDeviceKind.sonos,
            lastSeen: DateTime.fromMillisecondsSinceEpoch(1),
          ),
        );
        expect(
          ids(await store.read('uuid:up', kind: CastDeviceKind.sonos)),
          isNot(sonosIds),
        );
        expect(
          ids(await store.read('uuid:so', kind: CastDeviceKind.upnp)),
          sonosIds,
        );
      });
    });

    test('the stream follows remember and forget', () async {
      final emissions = <List<String>>[];
      final sub = store.watchKnownDevices().listen(
        (l) => emissions.add([for (final d in l) d.id]),
      );
      await Future<void>.delayed(Duration.zero);
      await store.remember(_device('a'));
      await Future<void>.delayed(Duration.zero);
      await store.forget('a');
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(emissions, [
        <String>[],
        ['a'],
        <String>[],
      ]);
    });

    test('forget removes the device and its settings only', () async {
      await store.remember(_device('a'));
      await store.write(const CastDeviceSettings(deviceId: 'a', volumeStep: 9));
      await store.remember(_device('b'));
      await store.forget('a');
      expect((await store.watchKnownDevices().first).map((d) => d.id), ['b']);
      expect((await store.read('a')).volumeStep, 5);
      await store.forget('missing');
    });
  });

  group('rows survive account and library resets', () {
    Future<void> seed() async {
      await store.remember(_device('a'));
      await store.write(const CastDeviceSettings(deviceId: 'a', volumeStep: 9));
    }

    Future<void> expectKept() async {
      expect((await store.read('a')).volumeStep, 9);
      expect(await store.watchKnownDevices().first, hasLength(1));
    }

    test('clearLibraryData keeps cast_devices', () async {
      await seed();
      await db.libraryDao.clearLibraryData();
      await expectKept();
    });

    test('the library cache reset keeps cast_devices', () async {
      await seed();
      await LibraryCacheResetService(database: db).reset();
      await expectKept();
    });

    test('the sign-out wipe keeps cast_devices', () async {
      await seed();
      await ServerDataResetService(database: db).reset(fenceSync: true);
      await expectKept();
    });
  });
}
