import 'dart:async';
import 'dart:io';

import 'package:navis/src/api/subsonic_error.dart';

typedef ServerCreateIdentity = ({String id, String name});

/// Resolves bodyless or uncertain creates using new ids, retaining the original
/// snapshot until the caller has committed its local replacement. An id found
/// by name is a guess until [run]'s `verify` accepts it against that snapshot.
/// A later call that finds no such item creates again: the earlier create may
/// never have reached the server.
class ServerCreateRecovery<T> {
  // ponytail: App kills after create but before the local swap can duplicate on
  // retry; persist pending create metadata when restart-safe recovery is needed.
  final _pending = <String, _PendingCreate<T>>{};
  final _active = <String, Future<({String id, T snapshot})>>{};

  Future<({String id, T snapshot})> run(
    String key, {
    required T snapshot,
    required String name,
    required Future<List<ServerCreateIdentity>> Function() list,
    required Future<String?> Function() create,
    required Future<bool> Function(String id, T snapshot) verify,
  }) => _active.putIfAbsent(
    key,
    () => _run(key, snapshot, name, list, create, verify).whenComplete(() {
      unawaited(_active.remove(key));
    }),
  );

  Future<({String id, T snapshot})> _run(
    String key,
    T snapshot,
    String name,
    Future<List<ServerCreateIdentity>> Function() list,
    Future<String?> Function() create,
    Future<bool> Function(String id, T snapshot) verify,
  ) async {
    Future<List<String>> matches(_PendingCreate<T> pending) async => [
      for (final row in await list())
        if (!pending.before.contains(row.id) &&
            row.name == pending.name &&
            row.id.isNotEmpty &&
            await verify(row.id, pending.snapshot))
          row.id,
    ];
    String only(List<String> ids) => ids.length == 1
        ? ids.single
        : throw StateError(
            'Could not identify the created server item. The device copy was kept.',
          );

    var pending = _pending[key];
    if (pending != null && pending.id == null) {
      // Left by an earlier call: nothing matching means start over.
      final found = await matches(pending);
      if (found.isEmpty) {
        pending = null;
      } else {
        pending.id = only(found);
      }
    }
    if (pending == null) {
      final before = await list();
      pending = _PendingCreate(
        snapshot,
        name,
        before.map((row) => row.id).toSet(),
      );
      _pending[key] = pending;
      try {
        pending.id = await create();
      } on Object catch (error) {
        // A proxy's 5xx may stand for an answer that was lost. Subsonic's own
        // codes are below 100.
        if (error is! SubsonicConnectionException &&
            error is! TimeoutException &&
            error is! SocketException &&
            !(error is SubsonicGenericException && (error.code ?? 0) >= 500)) {
          _pending.remove(key);
          rethrow;
        }
        // The server may have committed. Resolve before allowing another create.
        final found = await matches(pending);
        // A 5xx that left nothing behind is the server's own answer. A later
        // call still looks for a create that lands late.
        if (found.isEmpty && error is SubsonicGenericException) rethrow;
        pending.id = only(found);
      }
      pending.id ??= only(await matches(pending));
    }
    return (id: pending.id!, snapshot: pending.snapshot);
  }

  void complete(String key) => _pending.remove(key);
}

class _PendingCreate<T> {
  new(this.snapshot, this.name, this.before);

  final T snapshot;
  final String name;
  final Set<String> before;
  String? id;
}
