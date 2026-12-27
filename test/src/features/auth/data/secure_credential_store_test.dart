import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';

class _Storage extends Mock implements FlutterSecureStorage;
class _CredentialStore extends Mock implements SecureCredentialStore;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FlutterSecureCredentialStore', () {
    late _Storage storage;
    late FlutterSecureCredentialStore store;

    setUp(() async {
      resetSecureStorageQueue();
      resetUnclearableSecureKeys();
      storage = _Storage();
      when(() => storage.delete(key: any(named: 'key')))
          .thenAnswer((_) async {});
      store = FlutterSecureCredentialStore(storage: storage);
      await store.clearPassword();
      await store.clearUserInfo();
      clearInteractions(storage);
    });

    tearDown(() async {
      resetSecureStorageQueue();
      await store.clearPassword();
      await store.clearUserInfo();
    });

    test('failed reads throw without deleting saved credentials', () async {
      when(() => storage.read(key: any(named: 'key')))
          .thenThrow(PlatformException(code: 'keystore_busy'));

      await expectLater(
        store.readPassword(),
        throwsA(isA<CredentialReadException>()),
      );
      await expectLater(
        store.readUserInfo(),
        throwsA(isA<CredentialReadException>()),
      );
      verifyNever(() => storage.delete(key: any(named: 'key')));
      verifyNever(
        () => storage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      );

      when(() => storage.read(key: 'navis.auth.active_server.password'))
          .thenAnswer((_) async => 'fixture');
      expect(await store.readPassword(), 'fixture');
    });

    test('successful absent reads return null', () async {
      when(() => storage.read(key: any(named: 'key')))
          .thenAnswer((_) async => null);
      expect(await store.readPassword(), isNull);
      expect(await store.readUserInfo(), isNull);
    });

    test('failed saves keep the existing desktop session fallback', () async {
      when(
        () => storage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenThrow(PlatformException(code: 'keychain_unavailable'));
      when(() => storage.read(key: any(named: 'key')))
          .thenThrow(PlatformException(code: 'keychain_unavailable'));

      await store.savePassword('fixture');
      await store.saveUserInfo('proxy:fixture');
      expect(await store.readPassword(), 'fixture');
      expect(await store.readUserInfo(), 'proxy:fixture');

      await store.clearPassword();
      await store.clearUserInfo();
      await expectLater(
        store.readPassword(),
        throwsA(isA<CredentialReadException>()),
      );
      await expectLater(
        store.readUserInfo(),
        throwsA(isA<CredentialReadException>()),
      );
    });

    test(
      'password-only session fallback permits absent URL credentials',
      () async {
        when(
          () => storage.write(
            key: any(named: 'key'),
            value: any(named: 'value'),
          ),
        ).thenThrow(PlatformException(code: 'keyring_unavailable'));
        when(() => storage.read(key: any(named: 'key')))
            .thenThrow(PlatformException(code: 'keyring_unavailable'));

        await store.savePassword('fixture');
        expect(await store.readPassword(), 'fixture');
        expect(await store.readUserInfo(), isNull);
        verifyNever(() => storage.delete(key: any(named: 'key')));

        await store.clearPassword();
        await expectLater(
          store.readUserInfo(),
          throwsA(isA<CredentialReadException>()),
        );
      },
    );

    test(
      'indefinitely pending reads surface as unavailable, not missing',
      () async {
        final pendingStore = FlutterSecureCredentialStore(
          storage: storage,
          storageDeadline: const Duration(milliseconds: 50),
        );
        when(() => storage.read(key: any(named: 'key')))
            .thenAnswer((_) => Completer<String?>().future);

        await expectLater(
          pendingStore.readPassword(),
          throwsA(isA<CredentialReadException>()),
        );
        await expectLater(
          pendingStore.readUserInfo(),
          throwsA(isA<CredentialReadException>()),
        );
        verifyNever(() => storage.delete(key: any(named: 'key')));
        verifyNever(
          () => storage.write(
            key: any(named: 'key'),
            value: any(named: 'value'),
          ),
        );
      },
    );

    test(
      'a deadline does not release the queue while the native call is stuck',
      () async {
        final stuck = Completer<String?>();
        when(() => storage.read(key: 'navis.auth.active_server.password'))
            .thenAnswer((_) => stuck.future);
        when(() => storage.read(key: 'navis.auth.active_server.user_info'))
            .thenAnswer((_) async => 'info');
        final slowStore = FlutterSecureCredentialStore(
          storage: storage,
          storageDeadline: const Duration(milliseconds: 50),
        );

        await expectLater(
          slowStore.readPassword(),
          throwsA(isA<CredentialReadException>()),
        );
        // The caller still gets its deadline, but the next native call must
        // not overlap the stuck one.
        await expectLater(
          slowStore.readUserInfo(),
          throwsA(isA<CredentialReadException>()),
        );
        verifyNever(
          () => storage.read(key: 'navis.auth.active_server.user_info'),
        );

        stuck.complete(null);
        await pumpEventQueue();
        expect(await slowStore.readUserInfo(), 'info');
      },
    );

    group('a delete the keychain refuses', () {
      const passwordKey = 'navis.auth.active_server.password';
      const userInfoKey = 'navis.auth.active_server.user_info';
      late Map<String, String> persisted;

      setUp(() {
        persisted = {passwordKey: 'old-secret', userInfoKey: 'old:proxy'};
        when(() => storage.delete(key: any(named: 'key')))
            .thenThrow(PlatformException(code: '-25244'));
        when(
          () => storage.write(
            key: any(named: 'key'),
            value: any(named: 'value'),
          ),
        ).thenAnswer((invocation) async {
          persisted[invocation.namedArguments[#key]! as String] =
              invocation.namedArguments[#value]! as String;
        });
        when(() => storage.read(key: any(named: 'key'))).thenAnswer(
          (invocation) async =>
              persisted[invocation.namedArguments[#key]! as String],
        );
      });

      test('is overwritten with an empty value that reads as absent', () async {
        await store.clearPassword();
        await store.clearUserInfo();

        expect(persisted, {passwordKey: '', userInfoKey: ''});
        expect(await store.readPassword(), isNull);
        expect(await store.readUserInfo(), isNull);

        await store.saveUserInfo('new:proxy');
        expect(await store.readUserInfo(), 'new:proxy');
      });

      test('is hidden by a cleared marker when the overwrite fails', () async {
        var failWrites = true;
        when(
          () => storage.write(
            key: any(named: 'key'),
            value: any(named: 'value'),
          ),
        ).thenAnswer((invocation) async {
          if (failWrites) throw PlatformException(code: '-25244');
          persisted[invocation.namedArguments[#key]! as String] =
              invocation.namedArguments[#value]! as String;
        });

        await store.clearPassword();
        await store.clearUserInfo();

        expect(persisted[userInfoKey], 'old:proxy');
        expect(await store.readPassword(), isNull);
        expect(await store.readUserInfo(), isNull);

        // The marker lasts until a later write succeeds.
        failWrites = false;
        await store.saveUserInfo('new:proxy');
        expect(await store.readUserInfo(), 'new:proxy');
        expect(await store.readPassword(), isNull);
      });
    });

    test(
      'a read queued during a failed clear never returns the old value',
      () async {
        const userInfoKey = 'navis.auth.active_server.user_info';
        final gate = Completer<void>();
        when(() => storage.delete(key: userInfoKey))
            .thenAnswer((_) => gate.future);
        when(
          () => storage.write(
            key: userInfoKey,
            value: any(named: 'value'),
          ),
        ).thenThrow(PlatformException(code: '-25244'));
        when(() => storage.read(key: userInfoKey))
            .thenAnswer((_) async => 'old:proxy');

        final clear = store.clearUserInfo();
        // The marker is not set yet, so this read passes the first check and
        // queues behind the clear.
        final read = store.readUserInfo();
        gate.completeError(PlatformException(code: '-25244'));
        await clear;

        expect(await read, isNull);
      },
    );

    for (final overwriteWorks in [true, false]) {
      test('a save queued during a failed delete survives '
          '(overwrite works: $overwriteWorks)', () async {
        const key = 'navis.auth.active_server.user_info';
        const deadline = Duration(seconds: 5);
        final persisted = <String, String>{key: 'old:proxy'};
        final gate = Completer<void>();
        when(() => storage.delete(key: key)).thenAnswer((_) => gate.future);
        when(
          () => storage.write(
            key: key,
            value: any(named: 'value'),
          ),
        ).thenAnswer((invocation) async {
          final value = invocation.namedArguments[#value]! as String;
          if (value.isEmpty && !overwriteWorks) {
            throw PlatformException(code: '-25244');
          }
          persisted[key] = value;
        });
        when(() => storage.read(key: key))
            .thenAnswer((_) async => persisted[key]);

        final delete = deleteSecureEntry(storage, key, deadline);
        // Queued while the delete is in flight.
        final save = writeSecureEntry(storage, key, 'new:proxy', deadline);
        gate.completeError(PlatformException(code: '-25244'));
        await Future.wait([
          delete.then<void>((_) {}, onError: (Object _) {}),
          save,
        ]);

        expect(await readSecureEntry(storage, key, deadline), 'new:proxy');
      });
    }

    test('a successful delete stays a plain delete', () async {
      await store.clearPassword();

      verify(() => storage.delete(key: 'navis.auth.active_server.password'))
          .called(1);
      verifyNever(
        () => storage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      );
    });

    test('an empty stored value reads as absent', () async {
      when(() => storage.read(key: any(named: 'key')))
          .thenAnswer((_) async => '');
      expect(await store.readPassword(), isNull);
      expect(await store.readUserInfo(), isNull);
    });

    test('durable stores reject a save that stays memory-only', () async {
      when(
        () => storage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenThrow(PlatformException(code: 'keystore_busy'));
      when(() => storage.read(key: any(named: 'key')))
          .thenThrow(PlatformException(code: 'keystore_busy'));
      final store = FlutterSecureCredentialStore(
        storage: storage,
        requiresDurableCredentials: true,
      );

      await expectLater(
        store.savePassword('fixture'),
        throwsA(isA<CredentialWriteException>()),
      );
      await expectLater(
        store.readPassword(),
        throwsA(isA<CredentialReadException>()),
      );
      verifyNever(() => storage.delete(key: any(named: 'key')));
    });

    test(
      'a refused save wins over the old value storage still reads',
      () async {
        var writes = false;
        String? persisted = 'old-password';
        when(
          () => storage.write(
            key: any(named: 'key'),
            value: any(named: 'value'),
          ),
        ).thenAnswer((invocation) async {
          if (!writes) throw PlatformException(code: 'keychain_unavailable');
          persisted = invocation.namedArguments[#value]! as String;
        });
        when(() => storage.read(key: any(named: 'key')))
            .thenAnswer((_) async => persisted);

        await store.savePassword('new-password');
        expect(await store.readPassword(), 'new-password');

        // A later save that reaches storage ends the fallback.
        writes = true;
        await store.savePassword('newer-password');
        persisted = 'changed-elsewhere';
        expect(await store.readPassword(), 'changed-elsewhere');
      },
    );

    test('concurrent native operations never overlap', () async {
      var inFlight = 0;
      var maxInFlight = 0;
      Future<void> track() async {
        inFlight++;
        if (inFlight > maxInFlight) maxInFlight = inFlight;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        inFlight--;
      }

      when(
        () => storage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenAnswer((_) => track());
      when(() => storage.read(key: any(named: 'key'))).thenAnswer((_) async {
        await track();
        return null;
      });

      await Future.wait([
        store.savePassword('fixture-a'),
        store.saveUserInfo('fixture-b'),
        store.readPassword(),
      ]);

      expect(maxInFlight, 1);
    });

    test('failed saves retry and persist once storage recovers', () async {
      final persisted = <String, String>{};
      var writeFailures = 0;
      when(
        () => storage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenAnswer((invocation) async {
        if (writeFailures < 2) {
          writeFailures++;
          throw PlatformException(code: 'keystore_busy');
        }
        persisted[invocation.namedArguments[#key]! as String] =
            invocation.namedArguments[#value]! as String;
      });
      when(() => storage.read(key: any(named: 'key'))).thenAnswer(
        (invocation) async =>
            persisted[invocation.namedArguments[#key]! as String],
      );

      await store.savePassword('fixture');

      expect(await store.readPassword(), 'fixture');
      verify(
        () => storage.write(
          key: 'navis.auth.active_server.password',
          value: 'fixture',
        ),
      ).called(3);
    });
  });

  group('FlutterSecureCredentialStore per profile', () {
    const passwordKey = 'navis.auth.active_server.password';
    const userInfoKey = 'navis.auth.active_server.user_info';
    const other = 'bbbbbbbb';
    const otherPasswordKey = 'navis.auth.profile.bbbbbbbb.password';
    const otherUserInfoKey = 'navis.auth.profile.bbbbbbbb.user_info';
    late _Storage storage;
    late FlutterSecureCredentialStore store;
    late Map<String, String> persisted;
    late bool failReads;
    late bool failWrites;

    Future<void> clearAll() async {
      for (final idKey in ['', other]) {
        await store.clearPassword(idKey: idKey);
        await store.clearUserInfo(idKey: idKey);
      }
    }

    setUp(() async {
      resetSecureStorageQueue();
      resetUnclearableSecureKeys();
      persisted = {};
      failReads = false;
      failWrites = false;
      storage = _Storage();
      when(() => storage.delete(key: any(named: 'key')))
          .thenAnswer((invocation) async {
            persisted.remove(invocation.namedArguments[#key]);
          });
      when(
        () => storage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenAnswer((invocation) async {
        if (failWrites) throw PlatformException(code: 'keychain_unavailable');
        persisted[invocation.namedArguments[#key]! as String] =
            invocation.namedArguments[#value]! as String;
      });
      when(() => storage.read(key: any(named: 'key'))).thenAnswer((
        invocation,
      ) async {
        if (failReads) throw PlatformException(code: 'keychain_unavailable');
        return persisted[invocation.namedArguments[#key]! as String];
      });
      store = FlutterSecureCredentialStore(
        storage: storage,
        requiresDurableCredentials: false,
      );
      await clearAll();
      clearInteractions(storage);
    });

    tearDown(clearAll);

    test('each profile reads and clears only its own entries', () async {
      await store.savePassword('bare-password');
      await store.saveUserInfo('bare:proxy');
      await store.savePassword('other-password', idKey: other);
      await store.saveUserInfo('other:proxy', idKey: other);

      expect(persisted, {
        passwordKey: 'bare-password',
        userInfoKey: 'bare:proxy',
        otherPasswordKey: 'other-password',
        otherUserInfoKey: 'other:proxy',
      });
      expect(await store.readPassword(), 'bare-password');
      expect(await store.readUserInfo(), 'bare:proxy');
      expect(await store.readPassword(idKey: other), 'other-password');
      expect(await store.readUserInfo(idKey: other), 'other:proxy');

      await store.clearPassword(idKey: other);
      await store.clearUserInfo(idKey: other);
      expect(persisted, {
        passwordKey: 'bare-password',
        userInfoKey: 'bare:proxy',
      });

      await store.savePassword('other-password', idKey: other);
      await store.saveUserInfo('other:proxy', idKey: other);
      await store.clearPassword();
      await store.clearUserInfo();
      expect(persisted, {
        otherPasswordKey: 'other-password',
        otherUserInfoKey: 'other:proxy',
      });
    });

    test('a profile without an entry never reads the bare one', () async {
      persisted
        ..[passwordKey] = 'bare-password'
        ..[userInfoKey] = 'bare:proxy';

      expect(await store.readPassword(idKey: other), isNull);
      expect(await store.readUserInfo(idKey: other), isNull);
      verifyNever(() => storage.read(key: passwordKey));
      verifyNever(() => storage.read(key: userInfoKey));
    });

    // The downgrade contract: 1.5.5 reads and writes exactly these.
    test('the bare entries keep their names and raw values', () async {
      await store.savePassword('p"{}');
      await store.saveUserInfo('u%40:p"{}');

      expect(persisted, {
        'navis.auth.active_server.password': 'p"{}',
        'navis.auth.active_server.user_info': 'u%40:p"{}',
      });
    });

    test('a session fallback stays with its profile', () async {
      persisted
        ..[passwordKey] = 'old-bare'
        ..[otherPasswordKey] = 'old-other';
      failWrites = true;
      await store.savePassword('new-other', idKey: other);
      await store.saveUserInfo('new:other', idKey: other);

      expect(await store.readPassword(idKey: other), 'new-other');
      expect(await store.readUserInfo(idKey: other), 'new:other');
      expect(await store.readPassword(), 'old-bare');
      expect(await store.readUserInfo(), isNull);

      failReads = true;
      await expectLater(
        store.readPassword(),
        throwsA(isA<CredentialReadException>()),
      );
      await expectLater(
        store.readUserInfo(),
        throwsA(isA<CredentialReadException>()),
      );
    });

    test(
      'only its own password fallback excuses unreadable user info',
      () async {
        failWrites = true;
        failReads = true;
        await store.savePassword('new-bare');

        expect(await store.readUserInfo(), isNull);
        await expectLater(
          store.readUserInfo(idKey: other),
          throwsA(isA<CredentialReadException>()),
        );

        await store.clearPassword();
        await store.savePassword('new-other', idKey: other);
        expect(await store.readUserInfo(idKey: other), isNull);
        await expectLater(
          store.readUserInfo(),
          throwsA(isA<CredentialReadException>()),
        );
      },
    );
  });

  test('the macOS service name stays pinned', () {
    expect(
      macOsLoginKeychain.accountName,
      'com.navis.app.navis',
      reason:
          "Renaming the service name orphans every user's stored items "
          'in the login keychain.',
    );
  });

  test('clone diagnostics retries a failed shared backing read', () async {
    final backing = _CredentialStore();
    final firstLoad = Completer<String?>();
    when(backing.readPassword).thenAnswer((_) => firstLoad.future);
    final clone = CloneDiagnosticsCredentialStore(backing);
    final pending = [clone.readPassword(), clone.readPassword()];
    final failures = [
      for (final read in pending)
        expectLater(read, throwsA(isA<CredentialReadException>())),
    ];
    firstLoad.completeError(const CredentialReadException());
    await Future.wait(failures);
    verify(backing.readPassword).called(1);

    when(backing.readPassword).thenAnswer((_) async => 'fixture');
    expect(await clone.readPassword(), 'fixture');
    expect(await clone.readPassword(), 'fixture');
    verify(backing.readPassword).called(1);
    verifyNever(() => backing.savePassword(any()));
    verifyNever(backing.clearPassword);
  });

  test('clone diagnostics keeps a keyed profile in memory only', () async {
    final directory = await Directory.systemTemp.createTemp('navis-clone-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/password')
      ..writeAsStringSync('fixture-secret');
    for (final path in ['', file.path]) {
      final backing = _CredentialStore();
      when(backing.readPassword).thenAnswer((_) async => 'fixture-secret');
      final clone = CloneDiagnosticsCredentialStore(
        backing,
        credentialPath: path,
      );

      expect(await clone.readPassword(idKey: 'bbbbbbbb'), isNull);
      await clone.savePassword('keyed', idKey: 'bbbbbbbb');
      expect(await clone.readPassword(idKey: 'bbbbbbbb'), 'keyed');
      expect(await clone.readPassword(idKey: 'cccccccc'), isNull);
      await clone.clearPassword(idKey: 'bbbbbbbb');
      expect(await clone.readPassword(idKey: 'bbbbbbbb'), isNull);
      verifyZeroInteractions(backing);

      expect(await clone.readPassword(), 'fixture-secret');
    }
  });

  test(
    'Android auth reads preserve storage options and disable reset',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      const channel = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(channel, null);
      });
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        throw PlatformException(code: 'keystore_busy');
      });

      final store = FlutterSecureCredentialStore();
      await expectLater(
        store.readPassword(),
        throwsA(isA<CredentialReadException>()),
      );
      await expectLater(
        store.readUserInfo(),
        throwsA(isA<CredentialReadException>()),
      );

      expect(calls.map((call) => call.method), ['read', 'read']);
      for (final call in calls) {
        expect((call.arguments as Map)['options'], {
          ...AndroidOptions.defaultOptions.toMap(),
          'resetOnError': 'false',
        });
      }
    },
  );
}
