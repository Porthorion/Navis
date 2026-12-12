import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/app_localizations_en.dart';
import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/domain/playback_adjustments.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_info_chip.dart';
import 'package:navis/src/features/player/presentation/now_playing_info_pages.dart';
import 'package:navis/src/features/player/presentation/playback_adjustment_controller.dart';
import 'package:navis/src/features/player/presentation/replay_gain_untagged_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';

final AppLocalizations _l10n = AppLocalizationsEn();

const _playback = PlaybackSnapshot(
  queueSongIds: <String>['a', 's1', 'c'],
  currentSongId: 's1',
  currentIndex: 1,
  playing: true,
  processingState: AudioProcessingState.ready,
  position: Duration.zero,
  duration: Duration(minutes: 3),
  bufferedPosition: Duration.zero,
  shuffleMode: AudioServiceShuffleMode.none,
  repeatMode: AudioServiceRepeatMode.none,
);

const _song = SongsTableData(
  id: 's1',
  title: 'Aurora',
  artistName: 'Some Artist',
  albumName: 'Some Album',
  suffix: 'flac',
  bitRate: 900,
  sampleRate: 44100,
  size: 30 * 1024 * 1024,
  duration: 180,
  isProvisional: false,
  isExternal: false,
);

ReplayGainDecision _decision({
  double? cut = -6.2,
  double boost = 0,
  ReplayGainSource source = ReplayGainSource.album,
  String mode = 'album',
}) => ReplayGainDecision(
  mode: mode,
  resolvedMode: mode == 'smart' ? 'album' : mode,
  cutDb: cut,
  boostDb: boost,
  source: source,
);

List<NowPlayingInfoPage> _build({
  SongsTableData? song = _song,
  AlbumsTableData? album,
  PlaybackSnapshot playback = _playback,
  MediaItem? mediaItem,
  PlaybackAdjustments? adjustments,
  ReplayGainDecision? replayGain,
  bool untaggedAutomatic = true,
  String? castDevice,
  bool castSpeedOk = true,
  bool includePitch = true,
  bool castReplayGainOk = true,
}) => buildNowPlayingInfoPages(
  l10n: _l10n,
  song: song,
  album: album,
  playback: playback,
  currentMediaItem: mediaItem,
  playbackSpeed: 1,
  adjustments: adjustments,
  replayGain: replayGain,
  untaggedAutomatic: untaggedAutomatic,
  castDevice: castDevice,
  castSpeedOk: castSpeedOk,
  includePitch: includePitch,
  castReplayGainOk: castReplayGainOk,
);

String _kind(NowPlayingInfoPage p) => p.isCastPage
    ? 'cast'
    : p.isQualityPage
    ? 'quality'
    : p.isReplayGainPage
    ? 'replayGain'
    : p.isQueuePage
    ? 'queue'
    : p.isSpeedPitchPage
    ? 'speed'
    : p.isRatingPage
    ? 'rating'
    : 'release';

List<String> _kinds(List<NowPlayingInfoPage> pages) =>
    pages.map(_kind).toList();

NowPlayingInfoPage _page(List<NowPlayingInfoPage> pages, String kind) =>
    pages.singleWhere((p) => _kind(p) == kind);

void main() {
  group('buildNowPlayingInfoPages', () {
    test('a song without ReplayGain or casting has five pages', () {
      expect(_kinds(_build()), <String>[
        'quality',
        'queue',
        'release',
        'speed',
        'rating',
      ]);
    });

    test('a casting device adds the cast page first', () {
      final pages = _build(castDevice: 'Kitchen');
      expect(_kinds(pages).first, 'cast');
      expect(pages.first.value, _l10n.castPlayingOn('Kitchen'));
    });

    test('ReplayGain page appears after quality only with a decision', () {
      expect(_kinds(_build(replayGain: _decision())), <String>[
        'quality',
        'replayGain',
        'queue',
        'release',
        'speed',
        'rating',
      ]);
      expect(
        _kinds(_build(replayGain: _decision(cut: null))),
        isNot(contains('replayGain')),
      );
    });

    test('cast-unavailable ReplayGain and speed drop their pages', () {
      final pages = _build(
        replayGain: _decision(),
        castReplayGainOk: false,
        castSpeedOk: false,
      );
      expect(_kinds(pages), <String>['quality', 'queue', 'release', 'rating']);
    });

    test('ReplayGain value: real minus, plus for a boost, never -0.0', () {
      String value(ReplayGainDecision d, {bool automatic = true}) => _page(
        _build(replayGain: d, untaggedAutomatic: automatic),
        'replayGain',
      ).value;
      expect(value(_decision()), contains('−6.2'));
      expect(value(_decision(cut: 0, boost: 3.5)), contains('+3.5'));
      expect(value(_decision(cut: -0.04)), contains('0.0'));
      expect(value(_decision(cut: -0.04)), isNot(contains('-0.0')));
      expect(value(_decision(cut: -0.04)), isNot(contains('−0.0')));
      expect(
        _page(_build(replayGain: _decision(boost: 3)), 'replayGain').icon,
        Icons.volume_up_outlined,
      );
      expect(
        _page(_build(replayGain: _decision()), 'replayGain').icon,
        Icons.volume_down_outlined,
      );
      final untagged = _decision(source: ReplayGainSource.untagged);
      expect(
        value(untagged),
        _l10n.nowPlayingReplayGainValue('−6.2', 'untaggedAutomatic'),
      );
      expect(
        value(untagged, automatic: false),
        _l10n.nowPlayingReplayGainValue('−6.2', 'untaggedFixed'),
      );
      expect(
        value(_decision(mode: 'smart')),
        _l10n.nowPlayingReplayGainValue('−6.2', 'smartAlbum'),
      );
    });

    test('speed value follows adjustments and the pitch switch', () {
      const adjustments = PlaybackAdjustments(speed: 1.25, pitchSemitones: 2);
      final withPitch = _page(_build(adjustments: adjustments), 'speed').value;
      final noPitch = _page(
        _build(adjustments: adjustments, includePitch: false),
        'speed',
      ).value;
      expect(withPitch, contains('·'));
      expect(noPitch, isNot(contains('·')));
      expect(noPitch, withPitch.split(' · ').first);
    });

    test('quality, queue, release and rating values', () {
      final pages = _build();
      expect(_page(pages, 'quality').value, 'FLAC • 900 Kb/s • 44.1 kHz');
      expect(_page(pages, 'quality').valueLeadingIcon, isNull);
      expect(_page(pages, 'queue').value, _l10n.nowPlayingQueuePosition(2, 3));
      expect(_page(pages, 'release').value, '-');
      expect(_page(pages, 'rating').value, contains(_l10n.ratingNoValue));

      final transcoded = _build(
        mediaItem: MediaItem(
          id: 's1',
          title: 'Aurora',
          extras: const <String, dynamic>{'transcodingApplied': true},
        ),
      );
      expect(_page(transcoded, 'quality').valueLeadingIcon, Icons.transform);
    });

    test('no song: dashes, and a radio-style empty queue', () {
      final pages = _build(
        song: null,
        playback: _playback.copyWith(queueSongIds: <String>[]),
      );
      expect(_page(pages, 'quality').value, '-');
      expect(_page(pages, 'queue').value, '-');
      expect(_page(pages, 'release').value, '-');
      expect(_page(pages, 'rating').value, '-');
    });

    test('release date prefers the song date, then the album year', () {
      final withDate = _build(
        song: _song.copyWith(createdAt: Value(DateTime(2024, 3, 7))),
      );
      expect(_page(withDate, 'release').value, '07/03/2024');
      final withYear = _build(album: _albumWithYear(1999));
      expect(_page(withYear, 'release').value, '1999');
    });
  });

  group('nowPlayingInfoPagesFor', () {
    Future<NowPlayingInfoPagesData> read(
      WidgetTester tester, {
      bool castActive = false,
      Set<CastFeature> unavailable = const <CastFeature>{},
      ReplayGainDecision? decision,
      String? castDevice,
      SongsTableData? song = _song,
      int? rating,
    }) async {
      late NowPlayingInfoPagesData data;
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            appSettingsProvider.overrideWithValue(
              AsyncData(AppSettingsModel.defaults()),
            ),
            playbackAdjustmentsProvider.overrideWithBuild(
              (ref, n) => PlaybackAdjustmentState(
                values: const PlaybackAdjustments(
                  speed: 1.25,
                  pitchSemitones: 2,
                ),
              ),
            ),
            nowPlayingReplayGainProvider.overrideWith((ref) => decision),
            castActiveProvider.overrideWith((ref) => castActive),
            castFeatureUnavailableProvider.overrideWith(
              (ref, feature) => unavailable.contains(feature),
            ),
            songRatingProvider.overrideWith((ref, id) => Stream.value(rating)),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Consumer(
              builder: (context, ref, _) {
                data = nowPlayingInfoPagesFor(
                  ref,
                  l10n: AppLocalizations.of(context)!,
                  song: song,
                  album: null,
                  playback: _playback,
                  mediaItem: null,
                  speed: 1,
                  castDevice: castDevice,
                );
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      await tester.pump();
      return data;
    }

    testWidgets(
      'plain state: six pages with ReplayGain, no rating without one',
      (t) async {
        final data = await read(t, decision: _decision());
        expect(_kinds(data.pages), <String>[
          'quality',
          'replayGain',
          'queue',
          'release',
          'speed',
          'rating',
        ]);
        expect(data.rating, isNull);
        expect(_page(data.pages, 'speed').value, contains('·'));
      },
    );

    testWidgets('casting hides pitch; unavailable features drop pages', (
      t,
    ) async {
      final data = await read(
        t,
        decision: _decision(),
        castActive: true,
        castDevice: 'Kitchen',
        unavailable: <CastFeature>{CastFeature.replayGain},
      );
      expect(_kinds(data.pages), <String>[
        'cast',
        'quality',
        'queue',
        'release',
        'speed',
        'rating',
      ]);
      expect(_page(data.pages, 'speed').value, isNot(contains('·')));
      final noSpeed = await read(
        t,
        unavailable: <CastFeature>{CastFeature.speed},
      );
      expect(_kinds(noSpeed.pages), isNot(contains('speed')));
    });

    testWidgets('rating comes from the song rating provider', (t) async {
      final data = await read(t, rating: 4);
      expect(data.rating, 4);
      final noSong = await read(t, song: null, rating: 4);
      expect(noSong.rating, isNull);
    });
  });

  group('infoPageOpen', () {
    Future<Map<String, bool>> targets(
      WidgetTester tester, {
      bool canOpenTrackInfo = true,
      bool hasQueue = true,
      bool selfIsTrackInfo = false,
      VoidCallback? onOpenQueue,
    }) async {
      final result = <String, bool>{};
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                final pages = _build(
                  castDevice: 'Kitchen',
                  replayGain: _decision(),
                );
                for (final page in pages) {
                  result[_kind(page)] =
                      infoPageOpen(
                        context,
                        ref,
                        page,
                        canOpenTrackInfo: canOpenTrackInfo,
                        hasQueue: hasQueue,
                        onOpenQueue: onOpenQueue,
                        selfIsTrackInfo: selfIsTrackInfo,
                      ) !=
                      null;
                }
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      return result;
    }

    testWidgets('a playing song opens every actionable line', (t) async {
      expect(await targets(t), <String, bool>{
        'cast': true,
        'quality': true,
        'replayGain': true,
        'queue': true,
        'release': false,
        'speed': true,
        'rating': false,
      });
    });

    testWidgets('an empty queue closes Queue and Speed & Pitch', (t) async {
      final opens = await targets(t, hasQueue: false);
      expect(opens['queue'], isFalse);
      expect(opens['speed'], isFalse);
      expect(opens['replayGain'], isTrue);
      expect(opens['cast'], isTrue);
    });

    testWidgets('no Track Info (radio or no song) closes Quality', (t) async {
      expect((await targets(t, canOpenTrackInfo: false))['quality'], isFalse);
    });

    testWidgets('inside Track Info, Quality opens nothing', (t) async {
      expect((await targets(t, selfIsTrackInfo: true))['quality'], isFalse);
    });

    testWidgets('trackInfoOpenFor: Queue, ReplayGain and Speed & Pitch open, '
        'Quality, Release and Rating do not', (t) async {
      final opens = <String, bool>{};
      var queueOpened = 0;
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                final openFor = trackInfoOpenFor(
                  context,
                  ref,
                  onOpenQueue: () => queueOpened++,
                );
                final pages = _build(
                  castDevice: 'Kitchen',
                  replayGain: _decision(),
                );
                for (final page in pages) {
                  opens[_kind(page)] = openFor(page) != null;
                }
                unawaited(openFor(_page(pages, 'queue'))?.call());
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      expect(opens['queue'], isTrue);
      expect(opens['replayGain'], isTrue);
      expect(opens['speed'], isTrue);
      expect(opens['quality'], isFalse);
      expect(opens['release'], isFalse);
      expect(opens['rating'], isFalse);
      expect(queueOpened, 1);
    });

    testWidgets('Queue calls the embedded panel callback when given', (
      t,
    ) async {
      var opened = 0;
      late Future<void> Function()? open;
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                open = infoPageOpen(
                  context,
                  ref,
                  _page(_build(), 'queue'),
                  canOpenTrackInfo: true,
                  hasQueue: true,
                  onOpenQueue: () => opened++,
                );
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      await open!();
      expect(opened, 1);
    });
  });
}

AlbumsTableData _albumWithYear(int year) => AlbumsTableData(
  id: 'al1',
  name: 'Some Album',
  year: year,
  artists: const <ArtistRef>[],
  songsHydrated: true,
  isProvisional: false,
  isExternal: false,
);
