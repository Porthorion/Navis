import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_media_channel.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_message.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_receiver_channel.dart';
import 'package:navis/src/features/casting/data/googlecast/castv2_channel.dart';

Map<String, dynamic> _j(String s) => jsonDecode(s) as Map<String, dynamic>;

Future<Map<String, dynamic>> _golden(String name) async {
  final bytes = File('test/fixtures/casting/googlecast/$name.bin');
  final m = await CastV2Channel.parseMessages(
    Stream.value(bytes.readAsBytesSync()),
  ).first;
  return m.json!;
}

Map<String, dynamic> _media(Map<String, dynamic> media) =>
    CastMediaChannel.buildMediaInformation(
      contentId: 'http://h/t',
      contentType: 'audio/flac',
      title: 'T',
      artist: 'A',
      albumName: 'Al',
      imageUrl: 'http://h/a.jpg',
      duration: 12.5,
    );

void main() {
  group('receiver builders', () {
    test('CONNECT carries origin {}', () {
      expect(_j(CastReceiverChannel.buildConnect()), {
        'type': 'CONNECT',
        'origin': <String, dynamic>{},
      });
    });

    test('requestIds are unique and shared across channels', () {
      final ids = CastRequestIds();
      final receiver = CastReceiverChannel(ids: ids);
      final media = CastMediaChannel(ids: ids)..mediaSessionId = 1;
      final seen = <int>[
        _j(receiver.buildLaunch())['requestId'] as int,
        _j(media.buildGetStatus())['requestId'] as int,
        _j(receiver.buildGetStatus())['requestId'] as int,
        _j(media.buildPlay())['requestId'] as int,
        _j(receiver.buildSetVolume(level: 0.5))['requestId'] as int,
        _j(receiver.buildStop('s'))['requestId'] as int,
      ];
      expect(seen.toSet(), hasLength(seen.length));
      expect(ids.last, seen.last);
      expect(seen, [1, 2, 3, 4, 5, 6]);
    });

    test('volume is clamped and NaN becomes 0', () {
      final r = CastReceiverChannel(ids: CastRequestIds());
      expect(_j(r.buildSetVolume(level: 3))['volume'], {'level': 1.0});
      expect(_j(r.buildSetVolume(level: double.nan))['volume'], {'level': 0.0});
      expect(_j(r.buildSetVolume(muted: true))['volume'], {'muted': true});
    });

    test(
      'seek rejects non-finite positions; setVolume needs level or muted',
      () {
        final m = CastMediaChannel(ids: CastRequestIds())..mediaSessionId = 1;
        expect(() => m.buildSeek(double.nan), throwsArgumentError);
        expect(() => m.buildSeek(double.infinity), throwsArgumentError);
        expect(_j(m.buildSeek(2.5))['currentTime'], 2.5);
        final r = CastReceiverChannel(ids: CastRequestIds());
        expect(r.buildSetVolume, throwsArgumentError);
      },
    );

    test('LAUNCH defaults to the Default Media Receiver', () {
      expect(
        _j(CastReceiverChannel(ids: CastRequestIds()).buildLaunch())['appId'],
        'CC1AD845',
      );
    });
  });

  group('media builders', () {
    test('MusicTrackMetadata with images and BUFFERED', () {
      final info = _media(const {});
      expect(info['streamType'], 'BUFFERED');
      expect(info['duration'], 12.5);
      expect(info['metadata'], {
        'metadataType': 3,
        'title': 'T',
        'artist': 'A',
        'albumName': 'Al',
        'images': [
          {'url': 'http://h/a.jpg'},
        ],
      });
    });

    test('track fields are sent when given, as strings and ints', () {
      final info = CastMediaChannel.buildMediaInformation(
        contentId: 'u',
        contentType: 'audio/flac',
        title: 'T',
        albumArtist: 'AA',
        trackNumber: 3,
        discNumber: 2,
        releaseDate: '1999',
      );
      expect(info['metadata'], {
        'metadataType': 3,
        'title': 'T',
        'albumArtist': 'AA',
        'trackNumber': 3,
        'discNumber': 2,
        'releaseDate': '1999',
      });
    });

    test('without track fields the metadata map is unchanged', () {
      final info = CastMediaChannel.buildMediaInformation(
        contentId: 'u',
        contentType: 'audio/flac',
        title: 'T',
      );
      expect(info['metadata'], {'metadataType': 3, 'title': 'T'});
    });

    test('live info has no duration', () {
      final info = CastMediaChannel.buildMediaInformation(
        contentId: 'u',
        contentType: 'audio/mpeg',
        streamType: 'LIVE',
      );
      expect(info['streamType'], 'LIVE');
      expect(info.containsKey('duration'), isFalse);
    });

    test('QUEUE_LOAD: per-item autoplay, no top-level autoplay', () {
      final m = CastMediaChannel(ids: CastRequestIds());
      final json = _j(
        m.buildQueueLoad(
          items: [
            CastMediaChannel.buildQueueItem(
              media: _media(const {}),
              startTime: 3,
              customData: {'navis': 't1', 's': 'n'},
            ),
            CastMediaChannel.buildQueueItem(
              media: _media(const {}),
              autoplay: false,
            ),
          ],
          currentTime: 3,
        ),
      );
      expect(json['type'], 'QUEUE_LOAD');
      expect(json.containsKey('autoplay'), isFalse);
      expect(json['startIndex'], 0);
      expect(json['repeatMode'], 'REPEAT_OFF');
      expect(json['currentTime'], 3);
      final items = json['items'] as List;
      expect((items[0] as Map)['autoplay'], isTrue);
      expect((items[0] as Map)['startTime'], 3);
      expect((items[0] as Map)['customData'], {'navis': 't1', 's': 'n'});
      expect((items[1] as Map)['autoplay'], isFalse);
      expect((items[1] as Map).containsKey('startTime'), isFalse);
    });

    test('LOAD carries autoplay and omits currentTime when live', () {
      final m = CastMediaChannel(ids: CastRequestIds());
      final load = _j(m.buildLoad(media: _media(const {}), autoplay: false));
      expect(load['autoplay'], isFalse);
      expect(load.containsKey('currentTime'), isFalse);
      expect(
        _j(
          m.buildLoad(media: _media(const {}), startPosition: 4),
        )['currentTime'],
        4,
      );
    });

    test('queue edits and commands use the latest mediaSessionId', () {
      final m = CastMediaChannel(ids: CastRequestIds())..mediaSessionId = 7;
      expect(_j(m.buildGetStatus())['mediaSessionId'], 7);
      m.mediaSessionId = 9;
      for (final (type, json) in [
        ('PLAY', m.buildPlay()),
        ('PAUSE', m.buildPause()),
        ('STOP', m.buildStop()),
        ('SEEK', m.buildSeek(1)),
        ('SET_PLAYBACK_RATE', m.buildSetPlaybackRate(1)),
        ('QUEUE_INSERT', m.buildQueueInsert(items: const [])),
        ('QUEUE_REMOVE', m.buildQueueRemove([1])),
        ('QUEUE_GET_ITEMS', m.buildQueueGetItems([1])),
        ('QUEUE_UPDATE', m.buildQueueJump(1)),
      ]) {
        expect(_j(json)['type'], type);
        expect(_j(json)['mediaSessionId'], 9, reason: type);
      }
    });

    test('QUEUE_INSERT insertBefore is optional; REMOVE carries itemIds', () {
      final m = CastMediaChannel(ids: CastRequestIds())..mediaSessionId = 1;
      expect(
        _j(
          m.buildQueueInsert(items: const [], insertBefore: 4),
        )['insertBefore'],
        4,
      );
      expect(
        _j(m.buildQueueInsert(items: const [])).containsKey('insertBefore'),
        isFalse,
      );
      expect(_j(m.buildQueueRemove([2, 3]))['itemIds'], [2, 3]);
    });

    test('SEEK carries resumeState only when given', () {
      final m = CastMediaChannel(ids: CastRequestIds())..mediaSessionId = 1;
      expect(
        _j(m.buildSeek(5, resumeState: 'PLAYBACK_START'))['resumeState'],
        'PLAYBACK_START',
      );
      expect(_j(m.buildSeek(5)).containsKey('resumeState'), isFalse);
      expect(_j(m.buildSeek(5))['currentTime'], 5);
    });

    test('SET_PLAYBACK_RATE clamps to 0.5-2.0', () {
      final m = CastMediaChannel(ids: CastRequestIds())..mediaSessionId = 1;
      expect(_j(m.buildSetPlaybackRate(3))['playbackRate'], 2.0);
      expect(_j(m.buildSetPlaybackRate(0.1))['playbackRate'], 0.5);
      expect(_j(m.buildSetPlaybackRate(1.25))['playbackRate'], 1.25);
      expect(_j(m.buildSetPlaybackRate(double.nan))['playbackRate'], 1.0);
    });

    test('a command before any status throws, GET_STATUS does not', () {
      final m = CastMediaChannel(ids: CastRequestIds());
      expect(m.buildPlay, throwsStateError);
      expect(_j(m.buildGetStatus()).containsKey('mediaSessionId'), isFalse);
    });
  });

  group('parsers', () {
    test('parseItems reads an ITEMS reply and ignores other types', () {
      final items = CastMediaChannel.parseItems({
        'type': 'ITEMS',
        'requestId': 3,
        'items': [
          {
            'itemId': 7,
            'customData': {'navis': 1, 's': 'n'},
            'media': {'contentId': 'http://lan/t1'},
          },
          {'itemId': 'x'},
          {'media': <String, Object?>{}},
        ],
      })!;
      expect(items, hasLength(1));
      expect(items.single.itemId, 7);
      expect(items.single.customData, {'navis': 1, 's': 'n'});
      expect(items.single.contentId, 'http://lan/t1');
      expect(CastMediaChannel.parseItems({'type': 'MEDIA_STATUS'}), isNull);
      expect(CastMediaChannel.parseItems({'type': 'ITEMS'}), isEmpty);
    });

    test('RECEIVER_STATUS keeps the app namespaces; junk reads as none', () {
      final s = CastReceiverChannel.parseReceiverStatus({
        'status': {
          'applications': [
            {
              'appId': 'A',
              'sessionId': 'a',
              'transportId': 'a',
              'namespaces': [
                {'name': 'urn:x-cast:one'},
                {'name': 7},
                'junk',
                {'other': 'x'},
              ],
            },
            {
              'appId': 'B',
              'sessionId': 'b',
              'transportId': 'b',
              'namespaces': 'not a list',
            },
            {'appId': 'C', 'sessionId': 'c', 'transportId': 'c'},
          ],
        },
      })!;
      expect(s.applications[0].namespaces, {'urn:x-cast:one'});
      expect(s.applications[1].namespaces, isEmpty);
      expect(s.applications[2].namespaces, isEmpty);
    });

    test('RECEIVER_STATUS golden', () async {
      final s = CastReceiverChannel.parseReceiverStatus(
        await _golden('receiver_status'),
      )!;
      expect(s.applications, isNotEmpty);
      final app = s.applications.first;
      expect(app.appId, isNotEmpty);
      expect(app.sessionId, isNotEmpty);
      expect(app.transportId, isNotEmpty);
      expect(s.volume, isNotNull);
      expect(s.volume!.level, inInclusiveRange(0, 1));
    });

    test(
      'RECEIVER_STATUS isIdleScreen: true only when the receiver says so',
      () {
        final s = CastReceiverChannel.parseReceiverStatus({
          'status': {
            'applications': [
              {
                'appId': 'E8C28D3C',
                'sessionId': 'a',
                'transportId': 'a',
                'isIdleScreen': true,
              },
              {'appId': 'CC1AD845', 'sessionId': 'b', 'transportId': 'b'},
              {
                'appId': 'X',
                'sessionId': 'c',
                'transportId': 'c',
                'isIdleScreen': 'yes',
              },
            ],
          },
        })!;
        expect(s.applications.map((a) => a.isIdleScreen), [true, false, false]);
      },
    );

    test('RECEIVER_STATUS fields', () {
      final s = CastReceiverChannel.parseReceiverStatus({
        'status': {
          'applications': [
            {'appId': 'X', 'sessionId': 's1', 'transportId': 't1'},
            {'appId': 'CC1AD845', 'sessionId': 's2', 'transportId': 't2'},
            {'appId': 'bad', 'sessionId': 3, 'transportId': 't'},
            'junk',
          ],
          'volume': {
            'level': 0.4,
            'muted': true,
            'controlType': 'fixed',
            'stepInterval': 0.05,
          },
        },
      })!;
      expect(s.applications.map((a) => a.appId), ['X', 'CC1AD845']);
      expect(s.app('CC1AD845')!.transportId, 't2');
      expect(s.app('nope'), isNull);
      expect(s.volume!.level, 0.4);
      expect(s.volume!.muted, isTrue);
      expect(s.volume!.controlType, 'fixed');
      expect(s.volume!.stepInterval, 0.05);
    });

    test('RECEIVER_STATUS tolerates missing and wrong-typed fields', () {
      expect(CastReceiverChannel.parseReceiverStatus({}), isNull);
      expect(CastReceiverChannel.parseReceiverStatus({'status': 'x'}), isNull);
      final none = CastReceiverChannel.parseReceiverStatus({
        'status': <String, dynamic>{},
      })!;
      expect(none.applications, isEmpty);
      expect(none.volume, isNull);
      final odd = CastReceiverChannel.parseReceiverStatus({
        'status': {
          'applications': 'x',
          'volume': {'level': 1, 'muted': 'yes', 'controlType': 5},
        },
      })!;
      expect(odd.applications, isEmpty);
      expect(odd.volume!.level, 1.0);
      expect(odd.volume!.muted, isFalse);
      expect(odd.volume!.controlType, isNull);
    });

    test('MEDIA_STATUS golden', () async {
      final s = CastMediaChannel.parseMediaStatus(
        await _golden('media_status'),
      )!;
      expect(s.mediaSessionId, isA<int>());
      expect(s.playerState, isNotEmpty);
    });

    test('MEDIA_STATUS fields', () {
      final s = CastMediaChannel.parseMediaStatus({
        'type': 'MEDIA_STATUS',
        'status': [
          {
            'mediaSessionId': 4,
            'playerState': 'IDLE',
            'idleReason': 'FINISHED',
            'currentTime': 12,
            'currentItemId': 2,
            'preloadedItemId': 3,
            'playbackRate': 1.5,
            'supportedMediaCommands': 8207,
            'media': {'contentId': 'u2', 'duration': 200.5},
            'items': [
              {
                'itemId': 2,
                'customData': {'navis': 'a'},
                'media': {'contentId': 'u2'},
              },
              {'itemId': 3},
              {'noId': 1},
            ],
          },
        ],
      })!;
      expect(s.mediaSessionId, 4);
      expect(s.playerState, 'IDLE');
      expect(s.idleReason, 'FINISHED');
      expect(s.currentTime, 12.0);
      expect(s.currentItemId, 2);
      expect(s.preloadedItemId, 3);
      expect(s.playbackRate, 1.5);
      expect(s.supportedMediaCommands & 8192, 8192);
      expect(s.duration, 200.5);
      expect(s.contentId, 'u2');
      expect(s.items!.map((i) => i.itemId), [2, 3]);
      expect(s.items![0].customData, {'navis': 'a'});
      expect(s.items![0].contentId, 'u2');
      expect(s.items![1].customData, isNull);
    });

    test('MEDIA_STATUS defaults and wrong types', () {
      final s = CastMediaChannel.parseMediaStatus({
        'status': [
          {
            'mediaSessionId': 1,
            'playerState': 7,
            'currentTime': 'x',
            'items': 'x',
            'media': 'x',
            'playbackRate': null,
          },
        ],
      })!;
      expect(s.playerState, 'UNKNOWN');
      expect(s.currentTime, 0);
      expect(s.items, isNull);
      expect(s.duration, isNull);
      expect(s.playbackRate, 1);
      expect(s.supportedMediaCommands, 0);
      for (final bad in <Map<String, dynamic>>[
        {},
        {'status': 'x'},
        {'status': <Object>[]},
        {
          'status': [
            {'playerState': 'IDLE'},
            3,
            {'mediaSessionId': 'x'},
          ],
        },
      ]) {
        expect(CastMediaChannel.parseMediaStatus(bad), isNull);
        expect(CastMediaChannel.parseMediaStatuses(bad), isEmpty);
      }
    });

    test('several media sessions: pick ours by id', () {
      final json = {
        'status': [
          {'mediaSessionId': 1, 'playerState': 'PLAYING'},
          {'mediaSessionId': 2, 'playerState': 'PAUSED'},
        ],
      };
      expect(CastMediaChannel.parseMediaStatuses(json), hasLength(2));
      expect(
        CastMediaChannel.parseMediaStatus(json, mediaSessionId: 2)!.playerState,
        'PAUSED',
      );
      expect(CastMediaChannel.parseMediaStatus(json)!.mediaSessionId, 1);
      expect(
        CastMediaChannel.parseMediaStatus(json, mediaSessionId: 3),
        isNull,
      );
    });

    test('errors', () {
      final failed = CastMediaChannel.parseError({
        'type': 'LOAD_FAILED',
        'requestId': 5,
        'itemId': 2,
        'detailedErrorCode': 104,
      })!;
      expect(failed.type, 'LOAD_FAILED');
      expect(
        [failed.requestId, failed.itemId, failed.detailedErrorCode],
        [5, 2, 104],
      );
      final invalid = CastMediaChannel.parseError({
        'type': 'INVALID_REQUEST',
        'requestId': 6,
        'reason': 'INVALID_MEDIA_SESSION_ID',
      })!;
      expect(invalid.reason, 'INVALID_MEDIA_SESSION_ID');
      expect(
        CastMediaChannel.parseError({'type': 'LOAD_CANCELLED'})!.type,
        'LOAD_CANCELLED',
      );
      expect(
        CastMediaChannel.parseError({
          'type': 'LAUNCH_ERROR',
          'reason': 'NOT_FOUND',
        })!.reason,
        'NOT_FOUND',
      );
      expect(CastMediaChannel.parseError({'type': 'MEDIA_STATUS'}), isNull);
      expect(CastMediaChannel.parseError({'type': 4}), isNull);
      expect(
        CastMediaChannel.parseError({'type': 'LOAD_FAILED', 'itemId': 'x'})!
            .itemId,
        isNull,
      );
    });

    test('messages from the codec feed the parsers', () {
      final m = CastMessage.json(
        sourceId: 'tr',
        destinationId: '*',
        namespace: CastMediaChannel.mediaNamespace,
        payload: jsonEncode({
          'type': 'MEDIA_STATUS',
          'status': [
            {'mediaSessionId': 1, 'playerState': 'PLAYING'},
          ],
        }),
      );
      final back = CastMessage.decode(m.encode());
      expect(
        CastMediaChannel.parseMediaStatus(back.json!)!.playerState,
        'PLAYING',
      );
    });

    test('non-finite numbers (1e999) read as absent, never throw', () {
      final status = jsonDecode(
        '{"type":"MEDIA_STATUS","status":[{"mediaSessionId":1e999},'
        '{"mediaSessionId":2,"currentTime":1e999,"playbackRate":1e999,'
        '"supportedMediaCommands":1e999,"currentItemId":-1e999,'
        '"media":{"duration":1e999},"items":[{"itemId":1e999}]}]}',
      );
      final all = CastMediaChannel.parseMediaStatuses(
        status as Map<String, dynamic>,
      );
      expect(all, hasLength(1));
      expect(all.single.mediaSessionId, 2);
      expect(all.single.currentTime, 0);
      expect(all.single.playbackRate, 1);
      expect(all.single.supportedMediaCommands, 0);
      expect(all.single.currentItemId, isNull);
      expect(all.single.duration, isNull);
      expect(all.single.items, isEmpty);
      final err = CastMediaChannel.parseError(
        _j('{"type":"LOAD_FAILED","requestId":1e999,"itemId":1e999}'),
      );
      expect(err!.requestId, isNull);
      expect(err.itemId, isNull);
      final rs = CastReceiverChannel.parseReceiverStatus(
        _j('{"status":{"volume":{"level":1e999,"stepInterval":1e999}}}'),
      );
      expect(rs!.volume, isNull);
      final rs2 = CastReceiverChannel.parseReceiverStatus(
        _j('{"status":{"volume":{"level":0.5,"stepInterval":1e999}}}'),
      );
      expect(rs2!.volume!.level, 0.5);
      expect(rs2.volume!.stepInterval, isNull);
    });
  });
}
