import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/player/presentation/media_info.dart';
import 'package:navis/src/providers/app_providers.dart';

import 'package:navis/src/utils/connectivity.dart';

import '../../helpers/test_database.dart';

class _Api extends Mock implements SubsonicApiClient;

void main() {
  late NavisDatabase database;
  late _Api api;

  setUp(() {
    database = createTestDatabase();
    api = _Api();
    when(() => api.getAlbumInfo2('12'))
        .thenAnswer((_) async => const AlbumInfo(notes: 'album'));
    when(() => api.getArtistInfo2('12'))
        .thenAnswer((_) async => const ArtistInfo(biography: 'artist'));
    when(() => api.getSongPayload('12', cancelToken: any(named: 'cancelToken')))
        .thenAnswer((_) async => {'bpm': 90});
    when(() => api.getLyricsBySongId('12'))
        .thenAnswer((_) async => const LyricsList(value: 'words'));
  });
  tearDown(() => database.close());

  // [sourceFor] stands in for the real one; the client is connected either way.
  ProviderContainer container(SourceFor sourceFor) {
    final container = ProviderContainer(
      overrides: [
        navisDatabaseProvider.overrideWithValue(database),
        subsonicApiProvider.overrideWithValue(api),
        sourceForProvider.overrideWithValue(sourceFor),
        serverConfigStateProvider.overrideWithValue(
          AsyncData(
            ServerConfigModel(
              url: 'https://example.com',
              username: 'alice',
              password: 'secret',
              apiVersion: '1.16.1',
            ),
          ),
        ),
        networkTypeProvider.overrideWithValue(NetworkType.wifi),
        currentMediaItemProvider.overrideWithValue(
          const AsyncData<MediaItem?>(null),
        ),
        useLrclibProvider.overrideWithValue(false),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<T> read<T>(
    ProviderContainer container,
    ProviderListenable<AsyncValue<T>> provider,
    Refreshable<Future<T>> future,
  ) {
    // Listen first: Riverpod pauses providers nobody listens to.
    addTearDown(container.listen(provider, (_, _) {}).close);
    return container.read(future);
  }

  test('an unowned id sends no details or lyrics request', () async {
    final c = container((_) => null);

    expect(
      await read<AlbumInfo?>(
        c,
        albumInfoProvider('12'),
        albumInfoProvider('12').future,
      ),
      isNull,
    );
    expect(
      await read(c, artistInfoProvider('12'), artistInfoProvider('12').future),
      isNull,
    );
    expect(
      await read(
        c,
        songServerDetailsProvider('12'),
        songServerDetailsProvider('12').future,
      ),
      isNull,
    );
    final lyrics = await read(
      c,
      lyricsProvider('12'),
      lyricsProvider('12').future,
    );
    expect(lyrics.confirmedMiss, isFalse);
    verifyZeroInteractions(api);
  });

  test('a suffixed id is asked raw and stored in full', () async {
    final c = container(
      (id) => sourceOf(id, api: api, idKey: 'key', knownIdKeys: {'key'}),
    );
    const id = '12~key';

    final album = await read(
      c,
      albumInfoProvider(id),
      albumInfoProvider(id).future,
    );
    final artist = await read(
      c,
      artistInfoProvider(id),
      artistInfoProvider(id).future,
    );
    final song = await read(
      c,
      songServerDetailsProvider(id),
      songServerDetailsProvider(id).future,
    );
    final lyrics = await read(c, lyricsProvider(id), lyricsProvider(id).future);

    expect(album?.notes, 'album');
    expect(artist?.biography, 'artist');
    expect(song, {'bpm': 90});
    expect(lyrics.lyrics.value, 'words');
    final dao = database.libraryDao;
    expect(await dao.getAlbumInfoCache(id), isNotNull);
    expect(await dao.getAlbumInfoCache('12'), isNull);
  });
}
