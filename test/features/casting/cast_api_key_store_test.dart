import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/casting/data/cast_api_key_store.dart';

class _Storage extends Mock implements FlutterSecureStorage {}

const _entry = CastApiKeyEntry(
  key: 'nds_k',
  playerId: 'p1',
  installId: 'abcd1234',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    resetSecureStorageQueue();
    resetUnclearableSecureKeys();
  });

  test('an entry round-trips and corrupt text decodes to nothing', () {
    final back = CastApiKeyEntry.tryDecode(_entry.encode())!;
    expect(
      [back.key, back.playerId, back.installId],
      ['nds_k', 'p1', 'abcd1234'],
    );
    expect(CastApiKeyEntry.tryDecode('nope'), isNull);
    expect(CastApiKeyEntry.tryDecode('{"key":""}'), isNull);
  });

  test('a read failure is CredentialReadException, never absent', () async {
    final storage = _Storage();
    when(() => storage.read(key: any(named: 'key')))
        .thenThrow(StateError('boom'));
    await expectLater(
      FlutterCastApiKeyStore(storage: storage).read('1'),
      throwsA(isA<CredentialReadException>()),
    );
  });

  test(
    'entries are stored under a per-server key; deleteAll takes only ours',
    () async {
      final storage = _Storage();
      final saved = <String, String>{};
      when(
        () => storage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenAnswer(
        (i) async => saved[i.namedArguments[#key] as String] =
            i.namedArguments[#value] as String,
      );
      when(() => storage.readAll()).thenAnswer(
        (_) async => {
          'navis.cast.api_key.1': 'x',
          'navis.cast.api_key.2': 'y',
          'navis.auth.active_server.password': 'pw',
        },
      );
      final deleted = <String>[];
      when(
        () => storage.delete(key: any(named: 'key')),
      ).thenAnswer((i) async => deleted.add(i.namedArguments[#key] as String));
      final store = FlutterCastApiKeyStore(storage: storage);
      await store.write('7', _entry);
      expect(saved.keys.single, 'navis.cast.api_key.7');
      await store.deleteAll();
      expect(deleted, ['navis.cast.api_key.1', 'navis.cast.api_key.2']);
    },
  );

  test('the session record is its own entry: read and delete never meet it, '
      'deleteAll takes it', () async {
    final storage = _Storage();
    final saved = <String, String>{};
    when(
      () => storage.write(
        key: any(named: 'key'),
        value: any(named: 'value'),
      ),
    ).thenAnswer(
      (i) async => saved[i.namedArguments[#key] as String] =
          i.namedArguments[#value] as String,
    );
    when(() => storage.read(key: any(named: 'key')))
        .thenAnswer((i) async => saved[i.namedArguments[#key] as String]);
    when(() => storage.readAll()).thenAnswer((_) async => Map.of(saved));
    final deleted = <String>[];
    when(() => storage.delete(key: any(named: 'key'))).thenAnswer((i) async {
      final key = i.namedArguments[#key] as String;
      deleted.add(key);
      saved.remove(key);
    });
    final store = FlutterCastApiKeyStore(storage: storage);
    await store.writeSessionPlayers('7', ['navis-cast-aaaaaaaa']);
    expect(saved.keys.single, 'navis.cast.api_key.7.session');
    expect(await store.readSessionPlayers('7'), ['navis-cast-aaaaaaaa']);
    expect(await store.read('7'), isNull);
    expect(await store.readSessionPlayers('8'), isEmpty);
    await store.delete('7'); // the stored key's revoke
    expect(await store.readSessionPlayers('7'), hasLength(1));
    await store.writeSessionPlayers('7', const []);
    expect(await store.readSessionPlayers('7'), isEmpty);
    await store.writeSessionPlayers('7', ['navis-cast-bbbbbbbb']);
    await store.deleteAll();
    expect(await store.readSessionPlayers('7'), isEmpty);
  });

  test('an unreadable session record is CredentialReadException', () async {
    final storage = _Storage();
    when(() => storage.read(key: any(named: 'key')))
        .thenThrow(StateError('boom'));
    await expectLater(
      FlutterCastApiKeyStore(storage: storage).readSessionPlayers('1'),
      throwsA(isA<CredentialReadException>()),
    );
  });

  test('deleteAll deletes the active entry even when readAll fails', () async {
    final storage = _Storage();
    when(() => storage.readAll()).thenThrow(StateError('boom'));
    final deleted = <String>[];
    when(() => storage.delete(key: any(named: 'key')))
        .thenAnswer((i) async => deleted.add(i.namedArguments[#key] as String));
    await expectLater(
      FlutterCastApiKeyStore(storage: storage).deleteAll(activeServerId: '7'),
      throwsA(isA<StateError>()),
    );
    expect(deleted, ['navis.cast.api_key.7']);
  });

  test('the clone store never touches secure storage', () async {
    var calls = 0;
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async {
      calls++;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final store = CloneDiagnosticsCastApiKeyStore();
    await store.write('1', _entry);
    expect((await store.read('1'))!.key, 'nds_k');
    await store.delete('1');
    await store.write('2', _entry);
    await store.writeSessionPlayers('2', ['navis-cast-aaaaaaaa']);
    expect(await store.readSessionPlayers('2'), hasLength(1));
    await store.deleteAll();
    expect(await store.read('2'), isNull);
    expect(await store.readSessionPlayers('2'), isEmpty);
    expect(calls, 0);
  });
}
