# Navis just_audio extension

Based on just_audio 0.10.6 (MIT); original license and platform sources are
retained. The matching 4.6.0 platform interface is vendored separately.

Navis adds a typed, player-scoped parametric EQ configuration and status API.
Configurations are retained across idle/native player transitions. Android
installs a Media3 PCM processor after the existing silence/speed processors,
with independent filter history per output channel. Configurations cross from
the control thread to the processing thread at audio-block boundaries.

This extension does not replace Media3, audio_service, source loading, audio
focus, media sessions, or the Apple playback backend. Other backends may
implement the extension; unimplemented calls fail explicitly. Original system
audio effects remain available to upstream callers, but Navis retires their
experimental EQ/loudness UI and uses its own processing path.

`LockCachingAudioSource.originSupportsRangeRequests` exposes whether the
origin's download response advertised byte ranges (null until it arrives).
Navis uses it to decide whether a seek beyond the downloaded bytes can be
served natively (the source then issues its own Range request) or must wait for
the completed cache file, as for a server transcode streamed linearly.

`LockCachingAudioSource.cancelDownload()` stops a download in progress: pending
and in-progress responses fail, the partial file is discarded and the next
request starts over. Navis cancels downloads of songs the player has moved on
from, which otherwise ran to completion and starved the current song on a slow
link.
A `request()` or `prefetch()` issued after the cancel waits until the cancelled
fetch has finished unwinding (its partial file gone) and then starts a fresh
download; it never joins the dying fetch and fails with it.
`cancelDownload()` itself returns only after that unwind (also when called twice
or in the header phase), so callers can reuse the cache path at once. (A cancel
that lands before the fetch has installed its abort, during its first file
checks, is still not awaited; pre-existing.) A
`request()` whose proxy cancellation fires while it waits fails with
`StateError('Range request cancelled')` instead of starting a download.

`LockCachingAudioSource.prefetch()` starts (or joins) the whole-file download
without creating a response, so no in-progress replay buffer holds the body; a
later `request()` shares the same download. Navis warms the next song with it.
`isDownloading` reports whether the whole-file download is running, which the
warm uses to notice a download that died mid-body.

`LockCachingAudioSource.downloadedBytes` exposes the current download's
in-memory byte count. `downloadProgressStream` emits on every body chunk,
including repeated whole-percent values for sub-percent or unknown-length
transfers. Navis uses those events for player-side progress deadlines without
polling partial-file metadata. The completion value remains reserved for the
flushed, published cache file.

The stream proxy closes range requests whose response has no known content
length with HTTP 500 instead of dereferencing null while constructing
`Content-Range`. Navis can then recover the remote source; completed cache reads
still provide sized ranges.

The stream proxy restores chunked framing for unknown-length bodies and
explicitly sends `Content-Length: 0` for empty HTTP 500 responses (#86). It
owns each local socket from acceptance, monitoring its read side independently
of origin headers or body activity. A disconnect cancels only that request's
pending/live origin range. Request-scoped cancellation follows virtual
`StreamAudioSource.request` overrides through a Dart zone without changing the
public API. Proxy shutdown closes its detached sockets. A range cancelled
before its returned stream is listened to never subscribes to the closed origin.
Sized and chunked responses use `Connection: close`; raw header field values
retain `HttpHeaders` validation and sized bodies retain length checks.

Lock-cache origin disconnects and the existing 30-second body-progress timeout
discard partial files and fail in-progress response streams. The stream proxy
uses `Socket.addStream` to propagate errors and destroys the connection without
sending a terminating chunk instead of publishing clean EOF (#86). The URI/header
proxy also aborts body errors, including short sized responses, without retrying them
as HTTP/0.9. Its raw HTTP/0.9 fallback destroys both sockets on read errors;
normal EOF remains valid for that unframed protocol. Complete bodies still
close cleanly, and radio retains native retries and no added body timeout.
Fixtures verify partial delivery, client errors, cache cleanup, fresh fetches,
and clean live-stream completion. A JVM fixture reads an incomplete chunked
body and verifies its `IOException` selects the existing fatal load policy.

Keep upgrades narrow and re-run the native response/lifecycle fixtures and
Navis playback tests when updating either vendored package.

Android source errors report Media3's `PlaybackException.errorCode` (for
example 2001 for a failed connection, 2005 for a missing file) instead of the
coarse `ExoPlaybackException.type`, and a bad HTTP status appends
` (HTTP <status>)` to the error message. Navis uses both to tell a dead radio
station from a network failure.

`AudioPlayer.play()` abandons a denied audio-focus request and asks again up
to three times, then throws `AudioFocusDeniedException`; Pause, Stop and
disposal cancel a pending request. It reports `playing` only once focus is
granted. A
load that runs while focus is pending therefore cannot start native playback
through the implicit play path, and a denied request never publishes a
transient playing state.

`UriAudioSource.positionOffset` (also `AudioSource.uri(positionOffset:)`) marks a
stream that starts that far into the song, as a server transcode opened with
`timeOffset`. The platform reports time from zero. `AudioPlayer` adds the offset
of the item at the event's `currentIndex` to `updatePosition`, `bufferedPosition`
and a non-null `duration` where a platform event becomes a `PlaybackEvent`, and
subtracts it from `seek` positions, the `load` initial position and the idle
platform's reported duration (clamped at zero). Every position the app reads is
therefore song time, and an auto-advance to an item without an offset reads
from its own zero. Platform adapters see platform time only.

The loop detector behind `positionDiscontinuityStream` judges an offset item in
platform time: `positionOffset` is subtracted from the interpolated previous
position, the current position and the duration before the heuristics, so a
native loop that restarts the stream at its own start is reported as an
`autoAdvance` discontinuity even when the platform emits only sparse events
(ExoPlayer). For an unknown duration an offset item needs the position to drop
by a second; an item without an offset behaves as before.

While a playlist edit (insert, add, remove, move, clear) is in flight, a
platform event that carries the previous event's index is translated with the
previous event's item, not the item the Dart sequence now holds at that index:
the platform only reports the shifted index once it has applied the edit. Its
duration is stored on that item too. Without offsets the only change is that
the stored duration lands on the right item during such a window.

`positionDiscontinuityStream` follows the same rule (`_sourceOfEvent`), also for
the events that play(), pause() and setSpeed() make by copying the last one: the
old index over the edited list is no advance. Without this, rows inserted,
removed or moved above the playing item reported an `autoAdvance` that did not
happen. An item that the edit removed is not kept, so removing the playing item
is still an advance at once.

Android progressive loads use a `DefaultLoadErrorHandlingPolicy` override to
make unknown-length HTTP response errors fatal (`C.TIME_UNSET`), handing them
to Navis's existing position-preserving recovery. Media3 1.4.1's live-stream
retry would otherwise reset a chunked VOD stream to byte zero. The decision
uses `LoadErrorInfo.loadEventInfo.responseHeaders` and `dataSpec.length`;
valid `Content-Length` or sized `Content-Range`, bounded requests, non-HTTP
sources, and connection failures without response headers retain the default
policy. `ProgressiveAudioSourceOptions.androidUseDefaultLoadErrorHandling`
opts radio initial loads and reconnects into the unchanged native policy.
`AudioSource.uri(options:)` forwards the option only for progressive sources.
The matching platform interface serializes this source option. No HTTP timeout
or HLS/DASH policy changes are made. `ProgressiveLoadRetryTest` supplies pure
JVM framing fixtures using the existing `EqualizerDspTest` executable pattern.

Android progressive HTTP Repeat One and Repeat All playlists containing a
progressive HTTP source keep the requested Dart loop mode but use native
repeat-off. Pause-at-end applies to the current item for owned One and only
the last item for owned All. The end-of-item PlayWhenReady reason (and an
idempotent ENDED fallback) restarts the same occurrence for One or wraps to
index zero for All, preserving Play/Pause intent without terminal completion.
Each post captures its current timeline window UID, surviving appends, inserts
and moves while current. Removing/replacing that occurrence cancels the old
post; fresh ENDED recovery captures the new current UID. A revision cancels
pending restarts on transport and selection/source replacement.

Keeping native repeat Off prevents Media3 1.4.1 from preloading another
occurrence of a linear stream and silently rewinding its current period when a
later request becomes seekable (#86). File-only playlists, HLS/DASH and radio's
existing default-retry opt-out retain native repeat; owned One loses its gapless
restart and owned All loses the gapless queue wrap.

Mode changes retain a captured boundary and apply the latest mode when it is
consumed. An end-of-item reason also arms recovery when an app-thread mode
change or root-playlist removal cleared the pause-policy UID before native
PlayWhenReady became false. A current window UID is still required; an empty
timeline publishes completion instead of capturing an invalid boundary.
ENDED with Play requested and native playback paused shares that recovery. Native ownership is recomputed from current playlist tags
before resuming, including removal of the last eligible stream elsewhere while
the paused occurrence remains current. Removing the current occurrence can also
recover an ENDED engine with a remaining stream, or a file-only Repeat All queue;
the old post's UID is never reused for the fresh boundary. Paused queue edits
refresh the policy snapshot; the legacy paused-ENDED rewind applies only without
a retained boundary UID. With one retained, mode/queue edits can leave the engine
ENDED or publish Off completion, and a later Play can advance to an appended
song instead of replaying. An in-item seek re-arms pause policy after seeking. Off releases a non-last pause
without restarting the song (advancing if already ENDED). On the last item it
resumes the current position when native state is not ENDED, including the late
end-after-scrub case that previously stayed paused. A truly ENDED engine publishes
completion without re-arming. Stale ENDED callbacks cannot publish completion
while Play is requested and native state has already moved on, including on
file-only queues; late end reasons cannot re-arm a resumed boundary.

Known limits: Pause/Play before the native boundary signal can advance under
Repeat One, and a seek before a delayed end reason can still be overwritten by
a restart at zero under Repeat One/All. Off now resumes that scrubbed last item
without seeking when the engine is not ENDED. Removing a current Repeat One
stream into any READY successor (streamed or local) can still require explicit
Play, as on the original implementation. Play can itself be lost if it reuses a
pending post and a second command removes the current occurrence before the post
runs in the same main-looper turn. Owned Repeat All removal of the playing last
song can start item 1 instead of item 0; this also predates these fixes. Existing
app-visible state cannot distinguish the pre-delivery races from ordinary
in-item Pause/Play or a fresh EOF after seeking.
`ProgressiveRepeatTest` covers policy and restart decisions in the existing JVM
harness; `JustAudioRepeatBoundaryTest` exercises the real bridge's policy,
playlist tag scan and posted action using the existing reflection/proxy JVM
fixtures, with the posted callback driven directly instead of an Android Looper.
`JustAudioRepeatCallbackTest` drives production scheduling, timeline and item
transition listeners, distinct occurrence UIDs and ExoPlayer-style callback
order. A host-only Handler queue in test sources records the actual posted
runnables and executes their captured lambdas later. This exercises the post call,
captured UID/revision, caller tails and completion suppression without changing
production code. It does not run an Android Looper or native playback thread.
The pairwise Dart loop detector now also recognizes unknown-duration
plain-stream backwards jumps; tail/zero/buffering/ready fixtures cover middle
and last items with and without offsets. Navis's existing offset handler and
crossfade controller remain the sole Dart owners of offset reloads and fades.

`LockCachingAudioSource.continuationUri` (with `onOggSplice`) opts an
unknown-length Ogg/Opus download into a cut splice. When the body is cut or
stalls, the source requests `continuationUri(floor(t) - 1)` and joins the new
body into the same stream with `OggOpusSplicer` (`lib/src/ogg_opus_splicer.dart`):
header pages dropped; serial, page sequence, granule and CRC rewritten;
overlapped packets dropped. Repacking splits at packet boundaries to keep every
page within 255 segments; durations that do not divide a second (including
60/80/120 ms) are refused. Valid empty original pages pass through unchanged.
A clean continuation EOF requires complete packets and an EOS page, including
at an otherwise complete page boundary. Missing EOS refuses the continuation,
deletes the partial file, and reports the original cut error and stack. An empty
EOS page is preserved with the original serial and mapped granule. A wholly
overlapped continuation page that carries EOS (the original lost its empty EOS
page after delivering the final audio) emits one empty EOS page at the delivered
granule unless EOS was already emitted. Mixed packet
durations retain every needed packet before end trim. Packet ends use the
original stream's decoded granule base; the final granule retains the trim. A cut after EOS cannot start a continuation. Pages ending
mid-packet fall back instead of splicing. Each attempt resets its dropped count
before connecting, so failed setup cannot report the previous attempt's drops.
At most two continuations per fetch. Continuation connect and headers share
a six-second deadline and race cancellation: this allows Navidrome startup
while staying below Media3's eight-second loopback read timeout. Continuation
body progress uses the normal configured `bodyProgressTimeout` (30 seconds by
default). Fallback flushes the withheld original bytes before the original
cut error and stack, unless rewritten audio has already been delivered: that
prefix cannot be rolled back or followed by the discarded original partial page. Failure deletes
the partial file. Cancel during pre-listen file I/O cannot publish a cache file
or completion progress. Playlist removal/clear/replacement retain whole-file
caching for plain and opted-in sources. Player `_dispose()` retains base range
cleanup and cancels the whole-file download only for opted-in sources; public
`dispose()` retains its base semantics. Cancellation disarms the six-second
setup timer and emits no failed-splice trace. Null keeps the plain fetch path.
`cancelDownload()` closes the HTTP client before awaiting subscription cancel.
The Navis resolver enables this hook on Android only.

When the finishing whole-file download finds its `.part` file gone (cleanup, or
another writer's rename) and no completed cache file exists, it fails like a cut
instead of throwing from the stream callback: pending and in-progress requests
fail, `_response` resets, `isDownloading` clears and a later request downloads
again. A completed cache file already in place counts as done.

A request or `prefetch()` that finds the cache file missing while no download is
running discards the finished download's stale `_response` (and resets progress to
0), so a completed file deleted by cache eviction or clearing is downloaded again
instead of leaving the request queued forever. A running fetch is kept (one
writer), and an existing cache file is still served first.

`LockCachingAudioSource.onDownloadStart` is called each time a whole-file download
starts, including the restart after a finished download's cache file was deleted
(`_discardFinishedFetch`). The Navis handler re-registers the source's progress
observer there, so the re-download is a registered running download again
(stale-download cancel, priority pause, rolling-cache completion).

Requests queued while a download finishes (after the dispatcher stopped, during the
flush and publication of the cache file) are served from the completed file once it
is published; if publishing fails they get that error and the fetch resets.

The failed-publication reset (removed `.part`) clears `_response` and `_downloading`
together after its last await and resets progress to 0, as `_abortDownload` does.

The failed-publication reset fails the requests still queued after its last await
(not before), so a request queued during that await is not left waiting. Owners
that retire a source clear `onDownloadStart` so it cannot re-register afterwards.

`UriAudioSource._onLoad` sends a source through the loopback header proxy only for
`http` and `https` URIs. Upstream proxied every non-`file` scheme once a user agent
or headers were set, so a Navis `content://` (Android SAF) download reached
`HttpClient.getUrl` ("Unsupported scheme 'content'") and ExoPlayer failed with
"unexpected end of stream". `content://`, `file://` and `asset` sources load directly.

`AudioPlayer.setReplayGainBoost` passes Navis's ReplayGain boost (positive
gain) to the platform, translating the boost of each queued source to the URI
the platform loads it from. A backend without a boost stage throws
`UnimplementedError`; the Android bridge no longer implements it (its stage is
`setReplayGainLevels`), and neither does mpv's adapter, which uses the same
levels path.

## iOS ReplayGain boost (I24)

The Darwin `AudioPlayer` answers `setReplayGainBoost` (iOS only; it returns
`boost_unavailable` without a tap and `FlutterMethodNotImplemented` on macOS). It
keeps the `byUri` map (clamped to 0..12 dB; the key is `UriAudioSource.uri`, or a
`ClippingAudioSource`'s child) and decides the target on the main thread with
`navis_boost_decide` (`NavisBoost.c`): the song's
own boost, or in the last 3 s of wall-clock time (and for songs shorter than 4 s or of
unknown length) the lower of its and the next item's (`_player.items[1]`), latched
until the next song event. A drop applies at once; a rise waits `kBoostRaiseAfterMs`
(500) after a command that moves the song: a seek or skip, `load:` and an
`enqueueFrom:` that changed the playing item. Commands record their destination item
(`navis_boost_note_command`); a `currentItem` change that is not the one a pending command
caused is a natural gapless advance and holds nothing (`navis_boost_note_current_item`,
#888). The `currentItem` change a command caused keeps the hold and re-arms its timer. A 250 ms time observer (installed only
while the map has a positive value, removed in `dispose:`), `setSpeed:`,
`enqueueFrom:` and `setReplayGainBoost` refresh it. `seek:index:` and `load:` store the
destination's value before `noteEqualizerFlush` (a seek decides from the remaining time at its
target position), and `enqueueFrom:` does the same when a queue edit changes the playing item
without a command having flushed. The map's `durationMsByUri` (the song tags' durations) times the
guard along with the player's duration: the smaller remaining time wins. `NavisEqualizer setBoostDb:guarded:`
hands the target to the tap as one atomic linear gain (`navis_tap_formats_set_boost`),
and `tapProcess` reads the flush generation with acquire so the first block after a
flush sees it. Each `NavisTapFormats` slot owns a `NavisBoostRamp` applied after pitch
and EQ (20 ms linear, snapped on its first block and on a reset). The state adds
`boostRequestedDb`, `boostAppliedDb`, `boostGuarded` and `boostClipSamples`. Tests:
`darwin/test/navis_boost_test.c` and `navis_tap_formats_test.c`.

## iOS equalizer

The Darwin player accepts the same `equalizerConfiguration`, `setEqualizer` and
`getEqualizerState` as Android. `NavisEqualizerDsp.c/.h` is a C port of
`EqualizerDsp.java` plus the bank swap and 20 ms crossfade of
`NavisEqualizerProcessor.java`. `NavisEqualizer.m/.h` (one per `AudioPlayer`)
creates one `MTAudioProcessingTap` (pre-effects) per player and gives every
item of the `AVQueuePlayer` an `AVMutableAudioMix` with that tap and the
first audio track (`trackID` 1, or its real ID when the asset's `tracks` key is
already loaded; checked with `statusOfValueForKey:`, never loaded here), synchronously and in the same run-loop turn as the insert
(`AudioPlayer attachEqualizerToQueue`, called at the end of `enqueueFrom:`). No
tracks are loaded, so covering the whole queue costs no network. Two
constraints come from `AVQueuePlayer` and were measured (I23, iOS 27.2
simulator and macOS): an item with its own tap gets its own audio pipeline that
starts only after the previous item's drained (0.4 to 1.2 s of silence at every
song change, which I9 shipped), so all items share one tap; and setting the mix
of an item that is already queued rebuilds the pipeline and stalls playback for
about 0.5 s, so a mix is set once, before the item is queued, and never again
(a file whose audio track ID differs from the one mixed plays unchanged, with a
state `reason`; not tested with a real file).
The state reports Android's keys plus `processedFrames`, `levelDeltaDb`,
`resetCount`, `tapPrepareCount`, `flushCount` and `transitionGapsMs` (a 50 Hz
main-thread gap meter that runs only while playing and only when the app set
`diagnostics` in the equalizer configuration at creation, i.e. in builds that
can run the diagnostics API; it reads `item.duration` and skips a tick while that
is not finite). The filter history resets
on StartOfStream and when `AudioPlayer` calls `noteFlush` (a seek or skip, at
the top of `seek:index:completionHandler:`, and a new `load:`); the render
thread compares the flush counter at each block with audio
(`navis_eq_stream_begin_block`), never the source time range, which re-bases
mid-song when an item is queued behind the playing one. `enqueueFrom:` no longer
removes and re-inserts the queued items that already sit in the right order at
the head of the queue (an append used to remove the prefetched next item, whose
removal restarts the shared pipeline); it still rebuilds the queue for any other
change, and while looping. This is iOS only (`TARGET_OS_IOS`): macOS behaves as
before. The class is compiled for iOS only
(`TARGET_OS_IOS`); the C DSP is inert on macOS, which never sends a
configuration. `MediaToolbox` is linked for iOS in the podspec and
`Package.swift`. Host-side C fixtures live in
`darwin/test/navis_equalizer_dsp_test.c`. Known limitation: putting another
song in front of the prefetched next one ("play next" in the middle of a song)
rebuilds the shared pipeline and stalls the playing song for about 0.8 s.

## Darwin independent pitch (I21)

`setPitch` is implemented for iOS (`AudioPlayer.m`): the factor (0.25 to 4,
else `pitch_invalid`) becomes `1200*log2(factor)` cents, sent to the player's
`NavisEqualizer` (`setPitchCents:`), which hands it to an `AUNewTimePitch` inside
the one shared `MTAudioProcessingTap` (rate 1, before the EQ, so the order is
as on Android). Without a tap only pitch 1 succeeds; anything else returns the
error code `pitch_unavailable`, which the app reads as "no pitch here" (macOS
never sends it). Items keep their time-domain algorithm and are never re-mixed,
so speed and pitch stay independent and lock-to-speed is just the app sending
`pitchFactor = speed`. (I25 moved the stage and its AU into per-format slots.)

`NavisPitchStage.c/.h` (plain C11, host-tested with a fake renderer) holds the
state machine: bit-exact bypass at 0 cents; wet from the first frame (one AU
latency of silence, 4096 frames at 44.1/48 kHz, 8192 at 96 kHz) after a reset
and for a stage created at non-zero cents; dry while the AU fills, then a 20 ms
ramp, for a user switch from 0 mid-play; a 20 ms ramp, then bypass, for a
switch to 0. It resets exactly when `navis_eq_stream_begin_block` returns true
(StartOfStream or a new flush generation), latched before the layout checks in
`tapProcess`, and its `resetCount` counts exactly those. Like the equalizer's,
it moves by 0 or 1 for a seek or skip: AVFoundation usually re-prepares the tap
first, and a new stage has an empty buffer (and, at non-zero cents, starts wet),
so there is nothing to reset. A natural song change in the shared tap is not a
reset: the AU carries over. Pause and resume reset nothing in a pipeline that
keeps running; since I25 a re-prepare reuses the format's slot, so the resume
after a pause that re-prepared counts one reset (the stage restarts empty, as a
new one did).
`NavisPitchAU.c/.h` binds the unit (one `AudioUnitRender` and one input pull per
block, a monotonic sample time, AudioToolbox linked for iOS in the podspec and
`Package.swift`); it is built for iOS and for the host test only. The AU and the
stage are created in `tapPrepare`, one per audio format, and freed with the tap
(I25; see below).
The state adds `pitchCents`, `pitchActive`, `pitchLatencyFrames`,
`pitchResetCount`, `pitchInputHz` and `pitchOutputHz` (zero-crossing estimates
over a tumbling one-second window, computed on the audio thread) and
`pitchReason`, `pitchPullMismatches` (AU input pulls that did not match the block, zero-filled). Host fixtures: `darwin/test/navis_pitch_stage_test.c` (ASan/UBSan,
portable) and `darwin/test/navis_pitch_au_test.c` (the real unit, macOS only).
Known limits: the heard audio lags `currentTime` by one AU latency while pitch
is on; the AU runs while lock-to-speed is on at a speed other than 1x.

## Darwin one tap stream per audio format (I25)

`AVQueuePlayer` runs one audio pipeline per run of items with an identical
source format (rate, channels, int or float samples, codec, bit depth) and each
one prepares and unprepares the one shared tap, with no pipeline identity, on
other threads than the render thread. The single stream and pitch stage of I23
and I21 therefore ran song N at song N+1's format, were freed at each unprepare
and left the last pipeline with no EQ or pitch (evidence in
the I25 format-streams plan). `NavisTapFormats.c/.h` (plain C11 +
pthread, host-tested in `darwin/test/navis_tap_formats_test.c` with a fake AU
under ASan/UBSan, and its concurrency tests under ThreadSanitizer on macOS)
holds the lock, counters and a slot per (rounded rate, channels): an EQ stream,
a pitch stage and its AU. Slots are published with release stores and live until
`navis_tap_formats_free` (the tap's finalize), at most 16; only a 17th format
with no pipeline live frees them all (clearing `lastSlot` first). `tapProcess`
passes the source-range duration (value and timescale) and the slot is the one
of the block's channel count with the nearest rate within 4 % or inside the
CMTime rounding interval; one slot takes every block of its channel count;
otherwise the block passes dry (`unmatchedFrames`, counted only for blocks with a
valid range), and a slot in use by another render thread passes the later block
dry (`overlapBlocks`). `NavisEqualizer.m` keeps the MediaToolbox glue, the item
records and the meter, and its `NavisPitchFactory` wraps `NavisPitchAU`. The
state adds `formatStreams`, `unmatchedFrames`, `overlapBlocks` and the balance of
pipelines (`livePipelines`, `prepareCalls`, `unprepareCalls`, `clampedUnprepares`); the other
fields describe the slot of the last audio block and the counters are sums over
the slots. The layout checks in `tapProcess` now run before the reset decision.
After review: a block with no usable rate goes to the slot of the latest prepare
(its StartOfStream too), a coarse clock that admits several rates keeps the song on
the last slot, a StartOfStream dropped on a busy slot waits in a per-slot flag, a
reused slot without a pitch stage gets one built again, and reasons stay until a
block is processed (a layout-failing block calls `navis_tap_formats_note_dry`).
Deviations from the plan: `process` takes `(durationValue, timescale)` instead of
`blockRate`, so the rounding interval is computed in the tested C; `unprepare`
returns false for an unmatched call and the glue logs it.

`IndexedAudioSource.replayGainDb` (signed dB, null by default) is carried by
the progressive, DASH, HLS and stream source messages (and a clipping source's
child), so a backend that applies ReplayGain in its audio path has each song's
first level with its `load`/`insert` message. `AudioPlayer.setReplayGainLevels`
sends later updates (`byId`, `byUri`, `live`) and skips an identical non-live
request, until a load, insert or removal (stamped sources change what native
holds). A clipping source's own level wins over its child's.

ReplayGain in the Android audio processor (#392 phase 3a). `NavisEqualizerProcessor`
applies one signed dB per queue entry (`levels` by just_audio source id,
`EqualizerDsp.GainRamp`: cuts allowed, +12 dB max, 20 ms ramps). The first value
of an entry comes from its source message (`replayGainDb` on a progressive or
DASH message, noted while decoding and published on `load` (replaces) and
`concatenatingInsertAll` (merges)); `setReplayGainLevels` (`byId`, `live`)
merges later values. An unknown or untagged (HLS) key plays at 0 dB.
`NavisAudioRenderer` (a `MediaCodecAudioRenderer` subclass, built in the
factory only when the processor exists) reads the entry's tag in
`onStreamChanged` and marks it in `onOutputStreamOffsetUsChanged`. The key
becomes current at the first `onFlush` after that offset event (a join is two or
three flushes; at speed 1.5 the outgoing song's Sonic tail still arrives after
the event), or at the event itself when no input arrived since the last flush
(first song, explicit skip). A flush with no new key (a seek in the song) keeps
the frozen gain; only a `live` update changes it mid-song, with a ramp.
`getEqualizerState` adds `replayGainCurrentKey`, `replayGainAppliedDb` and
`boostClipSamples` (samples that hit the clamp while boosting, cumulative for
the processor's life).

Phase 3b removed the Dart-timed Android boost: the `setReplayGainBoost` channel
case, the native end-of-song latch (`applyBoost`), `lowerBoost` and its call
sites, `NavisEqualizerProcessor.setBoost` and the `boostRequestedDb`,
`boostAppliedDb` and `boostGuarded` state keys. `setReplayGainLevels` keys a
clipping source by its child's id and URI, because native tags the child item.

ReplayGain cut in the iOS item audio mix (I26, #392 phase 4). The Darwin
`UriAudioSource.replayGainDb` (an `NSNumber`, nil when unstamped) is read from the
source message at decode time. `NavisEqualizer` gives every item its audio mix
with the cut as the input volume (`setVolume:atTime:` at zero, via
`navis_replaygain_cut_linear` in `NavisBoost.c`: never above 1, floor -60 dB, nil
or non-finite is 1) in the same run-loop turn as the insert
(`attachToItem:volume:`). `setReplayGainLevels` (iOS main thread, always replies
`{}`) updates the stamps by source id (`byId`; a clip by its child) and calls
`setVolume:forItem:`, which assigns a new mix object (same tap and track) when the
value moved. The heard item is skipped unless the push is `live`. A queue rebuild
that keeps the playing item never re-assigns it, but a re-inserted item gets its
current value. A failed tap creation still gives the item a tap-less mix
(`NavisEqItemVolumeOnly`, never retried). `getEqualizerState` adds
`replayGainCutDb` and `replayGainNextCutDb`, read from the item records.

A native playback event whose `updatePosition` and `currentIndex` equal the
current event's and whose `updateTime` is older keeps the current `updateTime`
(everything else is taken from the event). `play()` and `pause()` stamp the
frozen position locally; an event in flight from before that carried the
load-time stamp, and the position then extrapolated by the whole buffering
time until the next native event snapped it back (I32d, #152).

Lock-cache followers on the other crossfade deck (#653). `LockCachingAudioSource`
remembers the user agent of the player it was last attached to
(`_attachedUserAgent`, set in `_onAttach`), so its fetches keep it after that
player is disposed. `retainDownloadForFollowers` (default false) is set by Navis
on a writer whose `LockCacheFollowerSource` plays on the other deck. While it is
true, player disposal and removal from a playlist skip the range-fetch cancel and,
for an Ogg-splice writer, the `cancelDownload()` that disposal otherwise issues.
Navis then cancels such a download itself: handler dispose and the keep-window
cancel stop registered downloads by song id. Timeout recovery and handler dispose
clear the flag on every writer before the players are disposed, so no download
outlives them.

Disposal only disposes sources attached to the disposing player (#674).
`AudioPlayer.dispose` used to run `_dispose()` on every source it ever registered,
including a writer another player had since taken over through `_onAttach`; that
nulled the writer's `_player` (the playing deck's next reload threw at
`StreamAudioSource._onLoad`) and could cancel its download. It now skips a source
whose `_player` is not the disposing player. Not covered: the earlier attacher
still playing a writer that a later attacher is disposed with; Navis never attaches
a writer to the inactive deck.

Terminal close of a lock-cache writer (#720). `LockCachingAudioSource.close()` sets
`_closed`, runs `cancelDownload()` and then awaits `_finishing`, the completion
work (flush, close, publish or delete of the partial file) that `onDone` and
`onError` now run through `_trackFinishing`. `request()`, `prefetch()` and
`_fetch()` throw the cancel `StateError` when closed, `_fetch()` after each await
before it creates a client or a file, which is the starting window where
`cancelDownload()` finds no `_abortDownload` to call. Ordinary `cancelDownload()` is
unchanged: a cancelled source still downloads on a later request. A cancel after
the headers or mid-body also deletes the `.mime` written for that download (when
no cache file exists), not only the `.part`. Handler dispose closes every writer it
can reach; a closed source that was finishing may publish its file, which no
registry knows and the startup orphan sweep removes after two hours.
The abort path tolerates `sink.close()` throwing "StreamSink is bound to a stream"
(an abort landing while `dispatchRequests` awaits `sink.flush()`): waiting
requests and responses still fail, the `.part` and `.mime` are deleted and the
state resets in a `finally`. `close()` never throws (a failure is swallowed so
disposal goes on); the handler also guards each writer's close and a late queue
load closes the sources it resolved after disposal began.

`AudioPlayer.userAgent` and `AudioPlayer.useProxyForRequestHeaders` are
read-only getters exposing the constructor values, so Navis tests can assert
the request identity of the players it builds (#847).

Origin error memory of a lock-cache writer (#670). `LockCachingAudioSource` takes
`failureCooldown` (default 30 s). The whole-file `_fetch()` throws
`_OriginHttpStatusError` (status >= 400; same `toString()` as the plain
`Exception` it replaces) and `_startFetch`'s error handler remembers it: a 4xx at
once, a 5xx only as the second consecutive HTTP-error answer (`_httpErrorStreak`),
so one transient 5xx is forgotten as before. For the cooldown, measured on a
per-writer `Stopwatch` (a wall-clock step does not move it), `request()` and
`prefetch()` throw the remembered error without contacting the origin, after the
completed-cache-file check. Cancels, closes, header or connection timeouts, socket
errors and body cuts are never remembered. A successful fetch, `clearCache()` and
`close()` reset the memory and the count; `cancelDownload()` does not.

Proxy liveness (#527). A loopback proxy whose listener died unseen (the OS reclaimed
the socket, so `onDone` never fired) left `_running` true and every uncached load threw
`HttpException: HttpServer is not bound to a socket` from `HttpServer.port`.
`_ProxyHttpServer.port` now returns the cached `_boundPort`, and `ensureRunning` (the
single choke point of `UriAudioSource`/`StreamAudioSource` loads, `start()` is folded
into it) probes a running proxy with a raw `GET` expecting the unknown-key 404 (a bare
TCP connect is not enough, the kernel backlog accepts for a dead accept loop), at most
once a second, shared by concurrent callers. A failed probe rebinds in place: handlers and
detached stream sockets are kept (never `stop()`), the old port is tried first so URIs
already handed to the native player stay valid, then port 0; `_running` is set only after
the bind. A death within 1 s of the last good probe is caught one load later (that
load fails natively once and the player recovery reloads it). `stop()` (dispose) wins
over an in-flight rebind: the new listener is closed at once. Diagnostics hooks (`@visibleForTesting`): `AudioPlayer.debugProxyState`,
`debugEnsureProxyRunning()` and `debugKillProxy({notified})` (a plain `close()`, not
forced, like an OS reclaim), plus `debugAudioFocusDenialsRemaining`.

Cast server hooks. `navisParseRangeHeader` (the proxy's `Range` parser, returns a record)
and `navisRunWithRequestCancellation` (runs a body in the `requestCancellation` zone) let
the LAN cast server serve a `StreamAudioSource` outside the loopback proxy.
`LockCachingAudioSource` takes an optional `userAgent` that its origin requests use until a
player is attached, so a source served without a player does not send Dart's default
agent. All three are additive; the local playback path is unchanged.

Android pitch resampler (BE-33, #1235). Media3's Sonic now only time-stretches, at
`(speed / pitch, 1)`; its rate step is a two-tap linear interpolator with no low-pass, which
dulled and aliased every pitch change (lock-pitch at 1.25 measured -23.6 dB multitone
noise+distortion). `NavisPitchResampler` (a `BaseAudioProcessor`, Kaiser beta 8.6, cutoff
0.91 x Nyquist/ratio, `64 x max(1, ratio)` taps capped at 128 so ratios above 2 keep a bounded
per-frame cost with a weaker stopband, 256 phases, tables built in `onFlush` and cached per scale) applies the pitch ratio after
Sonic and before the equalizer; it reaches -76 dB (the s16 floor). `NavisAudioProcessorChain`
sends `pitch` to the resampler and `(speed / pitch, 1)` to Sonic, still returns the requested
`PlaybackParameters` to the sink, and composes `getMediaDuration` (`playout x ratio`, then
Sonic's). At pitch 1 the stage is out of the pipeline, so speed-only and null playback are
byte-identical to stock Media3. `onConfigure` only returns the format; the ratio, tables and
buffers are taken in `onFlush`, and the flush that follows an end-of-stream drain (gapless
join, parameter change) carries the history and output phase once. A stage that drops out of
the pipeline after a drain loses its held-back tail (at most `32 / min(1, ratio)` frames: 0.7 ms
at ratio >= 1, 7.3 ms at 0.1 at 44.1 kHz); after a carry the sink's position leads the audio by
that tail until its next checkpoint. A seek after the queue ended would look like a gapless join,
so `NavisEqualizerProcessor.dropPendingStreams()` (run by `NavisAudioRenderer` on every seek or
disable before the sink flushes) clears the carry. A fresh start fills the history with the first
frame, not zeros. Tests:
`JustAudioPitchQualityTest` (the app module takes `media3-exoplayer` as `testImplementation`
for the types).

A failed load followed at once by an empty `setAudioSources` (the app clearing
a queue it cannot load) no longer leaves the player throwing "Loading
interrupted" until restart. The clear marks the failed load request as
interrupted while the switch to the idle player is still tearing down the
failed one; that switch now ends silently and still subscribes to the idle
player's events. One other, older way to a failed `_platform` remains: a second
`setAudioSources` while the native player is still being created. It needs two
commands within about a tenth of a second: Clear Queue while the crossfade
player is being created, or Play while a new album is replacing the old one
(#1619).

Float-capable processors (#1428 P2). `NavisEqualizerProcessor` and `NavisPitchResampler` accept PCM_16BIT and
PCM_FLOAT and output the encoding they receive (float: clamp at |x| > 1; the 16-bit path counts a clip when
round(x * 32768) > 32767; NaN and infinities are sanitized to 0 and +-1 before the filters; the encoding is
latched in `onFlush`; `encoding` is in the raw native state map only). `NavisAudioProcessorChain` is a bare `SonicAudioProcessor`, the
resampler and the EQ: it no longer wraps `DefaultAudioProcessorChain`, whose silence skipper is 16-bit only;
skip-silence is reported off and no frames are skipped. The sink was unchanged in P2 (still 16-bit), and the cast
render chain (`NavisTrackRenderer`: ToInt16, Sonic, EQ) is untouched. Tests: `EqualizerFloatTest`,
`NavisAudioProcessorChainTest`, and the float cases of `JustAudioPitchQualityTest`.

Float sink (#1428 P3). Media3 1.11.2 bypasses every custom processor when float output is on and stops applying
speed and pitch, and `DefaultAudioSink` is final with no hook, so `NavisAudioSink` is a copy of the 1.11.2 class
(package `com.ryanheise.just_audio`, header names the tag, each patch hunk is marked `// NAVIS:`). Patches: the float
branch of `configure` appends the Navis chain after `ToFloatPcmAudioProcessor`; `shouldApplyAudioProcessorPlaybackParameters`
no longer excludes float; `shouldUseFloatOutput` is `enableFloatOutput && !floatRejected` for any linear PCM (a lossy
decoder ignoring `KEY_PCM_ENCODING=FLOAT` would otherwise switch float/16-bit at codec boundaries and recreate the
AudioTrack); the deprecated provider interfaces and Builder setters, and the nullness annotations, are not vendored.
Float output is OFF by default. `AudioPlayer` reads the equalizer map key `floatOutput` (absent means false; Dart
sends `true` only in builds with `--dart-define=NAVIS_FLOAT_OUTPUT=true`, and stops after a float failure). Off means
`AudioPlayer.buildEqualizerSink` builds Media3's own `DefaultAudioSink` (16-bit, same Navis chain), not
`NavisAudioSink`. The EQ-off path is unchanged.

Mislabelled float (re-land after the revert). Media3 asks every decoder for float once the sink takes float;
Samsung's `c2.sec.flac.decoder` then labels a 16-bit FLAC's output float while writing 16-bit samples (full-scale
noise, proven on an S26). Two protections:
1. `NavisAudioRenderer.getMediaFormat` replaces the float request with 16-bit unless
   `Util.isEncodingHighResolutionPcm(format.pcmEncoding)`. Native and Ogg FLAC, FLAC in Matroska and ALAC in MP4 fill
   it; MP3, AAC, Opus and Vorbis carry none. Limitation: FLAC in MP4 (`dfLa`) leaves it unset and a 20-bit FLAC maps to
   no PCM encoding, so both decode as 16-bit. A depth change never reuses the codec
   (`DISCARD_REASON_AUDIO_ENCODING_CHANGED`).
2. `NavisAudioSink.handleBuffer` scans each new float-labelled input buffer (`isMislabelledFloat`: absolute reads,
   position unchanged, before ToFloat and the EQ) and refuses a non-finite sample or `|x| > 16` with the tagged
   `InitializationException`, setting `floatRejected`; nothing of that buffer is written. Backstop only: s16 data with
   a silent right channel reads as tiny floats and passes. A genuine float source above +24 dBFS falls back to 16-bit.

Fallback: when `AudioOutputProvider.getAudioOutput` fails for a float format at every buffer size, the sink sets the
process-wide `NavisAudioSink.floatRejected` (shared by both crossfade decks), logs a warning and rethrows. Media3
holds a non-recoverable initialization failure for 200 ms before surfacing it. Sinks built afterwards (the Dart rebuild
`_rebuildPlayerWithoutFloatOutput`, which keeps the EQ and posts no state message) and `getFormatSupport(FLOAT)` then
use 16-bit; a second float failure in the same session rebuilds nothing. A transient audio-server
death also sets the flag for the rest of the process (accepted). Re-sync on a Media3 bump: copy the new
`DefaultAudioSink`, re-apply the `// NAVIS:` hunks; `NavisAudioSinkTest.theVendoredSinkTagMatchesTheMedia3Version`
fails when the header tag differs from the plugin's Media3 version or the app test pins. D4: the version stays two
literals (plugin and app test pin) plus that guard, not a shared property. Skip-silence stays out of the chain.
Tests: `NavisAudioSinkTest` (float output for 16- and 24-bit, Sonic speed and position at 1.5x with pitch 1.2, +12 dB EQ
peak at or below 1.0, the rejection flag, the drift guard, the mislabelled-float guard, the renderer's codec request,
codec reuse across bit depths, the off-by-default switch). The `getMediaFormat` override itself needs a device:
host `MediaFormat` is a stub.

Android offline track render (BE-32 A, casting R3). A second method channel,
`com.navis.just_audio/render`, registered next to the main one by `JustAudioPlugin` (detach cancels
every job in flight and releases its codec), renders one track to a canonical 44-byte 16-bit WAV at the
source rate, untimed, so a cast receiver plays what the phone would (ReplayGain, EQ, speed).
`NavisTrackRenderer` is the engine: a `PcmSource` (`NavisCodecSource`: `MediaExtractorCompat` plus the
decoder `MediaCodecAudioRenderer` would pick, configured with the same keys and never with the
extractor's `encoder-delay`/`encoder-padding`) feeds one trim (delay + padding once, none for Opus), then
`ToInt16`, Sonic (speed only, never a resample) and `NavisEqualizerProcessor` (RG via
`replaceLevels` + `noteStream` + `streamOffsetChanged`), every decoder buffer reaching `queueInput` whole
for limiter parity. Raw PCM skips the decoder; 24-bit and float are truncated by ToInt16 as local does.
Pure parts in `NavisRenderPlan`; extractor/MediaCodec adapters, the channel handler and its argument
validation (`parseRender`) in `NavisRenderAndroid`. Tests: `NavisTrackRendererTest` (the app module).

Channel contract (Dart owns the `.part` name and the rename; the engine writes and, on any failure,
deletes exactly the `part` path it is given, so pass a path unique to the job, never the final path):

- `render` `{job: String, input: String, part: String, ua?: String, rgDb?: double, speed?: double,
  eq?: Map, headers?: Map<String,String>}`. `job` is the caller's unique id; `input` is a `file:`,
  `content:` or `http(s):` URI, or a plain file path. `rgDb` is the signed ReplayGain dB (absent = 0).
  `speed` is finite and within 0.1..8 (absent = 1). `eq` is `EqualizerConfigurationMessage.toMap()`:
  `{enabled: bool, preampDb: double, autoHeadroom: bool, filters: [{type, frequencyHz, gainDb, q,
  enabled}]}` with at most 32 filters (absent = identity). `ua` and `headers` go to the http source,
  which also follows http<->https redirects, like local playback (`AudioPlayer.java:974-979`).
  A missing `job`/`input`/`part`, a bad `speed`/`rgDb`/`eq`/`headers` shape or type answers a
  `PlatformException` with code `bad_args` before anything opens. Every other outcome, failures
  included, is a normal result map.
- Result `{code: String, detail: String?, decoder: String?, mime: String?, sampleRate: int, channels: int,
  frames: int, encoderDelay: int, encoderPadding: int, limitedFrames: int, wallMs: int}`. `frames`,
  `sampleRate` and `channels` describe the written WAV (after trim and speed). `code` is `ok`, or the
  failure: `cancelled` (cancel, detach or dispose), `thermal` (status >= SEVERE, before any open), `rate`
  (> 48 kHz), `channels` (> 2), `empty` (no frames, or EOF before the first one), `format` (PCM format
  changed after output, or an unsupported one), `codec` (no decoder, creation, configure or decode
  failure, or an unexpected Error), `io` (the source failed mid-render: see below) and `stall` (60 s
  without progress). Anything but `ok` leaves no file at `part`. `ok` is the only code with a valid WAV.
- `cancel` `{job}` answers `null` at once; the render answers `cancelled` when its loop next turns.
  Await that reply before reusing or deleting the `part` path (the cancelled job deletes it).
- Two jobs run at once; others queue. An identical format re-announce after output is ignored; a
  change of rate, channel count or encoding fails `format`.
- `peaks` `{job: String, input: String}` (waveform seek bar, #1359) runs the same extractor and decoder
  but with no WAV, speed, ReplayGain or EQ and no rate or channel limit: the s16 output is folded by
  `PeakBucketer` into one (rms, peak) byte pair per 100 ms over all channels, with the Dart
  `waveformByte` formula (`waveform_peaks.dart`). It answers `{code, peaks: bytes (rms, peak interleaved),
  frames, sampleRate, ...}`, `peaks` only with `ok`. Codes, `cancel` and the thermal guard are the
  `render` ones. Peaks jobs run on their own single thread at `THREAD_PRIORITY_BACKGROUND`, never the
  two-thread render pool, so a cast render never queues behind one; they share the job-id namespace.

Media3 1.4.1 traps handled here: `MediaExtractorCompat` forgets END_OF_INPUT and `FlacExtractor` then
re-emits its last frame forever, so for `audio/flac` only, end of input is `advance()` false or a sample
time that does not increase (other formats end on `advance()` false: Vorbis starts t=0,t=0 and laced
Matroska frames share times; FLAC in Matroska with laced equal times would be cut). The extractor format
has no duration, so nothing depends on one. `MediaExtractorCompat` also logs every `IOException` from
its data source (open, reopen, read) and treats it as the end of input; `NavisIoGuard` wraps the
`DataSource.Factory`, records the first one and rethrows it as `io` when the extractor reports the end.
`readSampleData` leaves the buffer at position 0, limit = the sample size; do not `flip()` it again.

Android `compileSdk` is 37 (upstream 35), matching the app.

## Media3 1.11.2 (#1427, L1)

Android runs on Media3 1.11.2 (was 1.4.1) with no intended behaviour change. The version is a literal in
`android/build.gradle.kts` and in the app's JVM-test pin (`android/app/build.gradle.kts`); change both together.
`minSdk` is 23 (Media3 1.9.0 requires it). `MediaExtractorCompat` now lives in `media3-inspector`. Compile fixes:
`MediaCodecUtil.getDecoderInfosSortedByFormatSupport` takes a `Context`; `NavisAudioRenderer.onPositionReset` has the
`sampleStreamIsResetToKeyFrame` parameter. Release notes to watch at runtime: 1.11.0 uses a fixed 500 ms PCM
AudioTrack buffer (latency of EQ/volume response and crossfade timing); 1.9.0 makes AudioProcessors seek-aware;
1.11.0 forwards `StreamMetadata.positionOffsetUs` and the timeline; 1.11.0 also makes Xing/Info MP3 durations gapless-aware
(encoder delay/padding adjusted, ~25-60 ms shorter) and adds a 100 ms grace before the renderer reports not-ready. On API 35+ `MediaCodecAudioRenderer` attaches a platform `LoudnessCodecController` to the decoder (1.4.1 had none): streams that carry loudness metadata (some AAC/xHE-AAC) may get platform loudness adjustment on top of ReplayGain. `AudioProcessor.onFlush()`/`flush()` and
`setEnableAudioTrackPlaybackParams` are deprecated but still work; migrating `NavisAudioRenderer` to
`flush(StreamMetadata)` is a separate follow-up.

### Debug: forced float init failure (#1428)
Diagnostics builds (the Dart gate sends `diagnostics: true` in the equalizer map) read the Android system property
`debug.navis.force_float_fail`. While it is `1`, `NavisAudioSink.buildAudioOutput` fails every float `AudioOutput` init
like a HAL rejection. Set: `adb shell setprop debug.navis.force_float_fail 1`; clear: `adb shell setprop debug.navis.force_float_fail ""`
(`floatRejected` stays set until the process restarts). Release builds never pass the flag.
A failed FLOAT `AudioOutput` init is tagged `navis:float-output-init` (`NavisAudioSink.FLOAT_INIT_FAILED_MARKER`, appended to
the error message by `AudioPlayer.describeError`). Dart classifies a float failure only by that text (`navisFloatInitFailedMarker`);
Media3's code 5001 alone also covers 16-bit route changes and configuration errors.

`LockCachingAudioSource`: a response opens its cache file when it is listened
to. A small or fast download could be renamed from `.part` to its final name
just before that, and the song failed with "Cannot open file". The response now
reads the final file then.

## Seeks that are answered late or never (#1770)

`AudioPlayer.java` answers a seek at READY or at the next seek, and never after
an error or `dispose()`; the app now stops waiting for such a seek and keeps the
player. So in `just_audio.dart` only the newest seek clears `_seeking` or
reactivates the platform, and a new source list or a platform switch retires the
one outstanding. Otherwise a lost reply would hide every later gapless advance,
and a late one would report the next seek as an advance.

### A newer list no longer kills an activation (#1774)
`_setPlatformActive(true)`: a newer `setAudioSources` while the native player is still being set up (Play pressed
while the old one closes) threw "Loading interrupted" out of the activation. `_platform` stayed that failed future
with `_active` true, so every later call failed. Now only a newer activation or `dispose` aborts it. Its own load is
skipped and its duration fails with "Loading interrupted"; the newer request loads itself. `load()` gives up the same
way when a newer list arrived while it waited for the activation.

### A refused insert leaves the list as it was (#1774)
`add`, `insert`, `addAll`, `insertAll` share `ConcatenatingAudioSource._insert`. When the platform insert throws, the
new sources and their shuffle positions are taken out again and the sequence is broadcast, then the error goes on.
Upstream keeps them, so the list no longer matched the player. After a Stop or a native
idle while the insert was running they are taken out too, as nothing has loaded the list yet. The list stays as it is
when a new native player is active, or after dispose.
when a new native player is active, or after dispose.

### iOS: removing many rows before the playing one kept the wrong index
`concatenatingRemoveRange` in `AudioPlayer.m` compared rows of the old list with `_index` while the same loop lowered it.
With more than about half of the rows before the playing song removed in one call (the trim of a long queue does that)
it stopped too early, and another song started. It now compares with the index from before the removal.

### A playlist edit returns once its index event has arrived (#1898)
media_kit sends the index event of an edit before it answers, but the event has to pass async streams before
`currentIndex` reads it. An edit awaited by the app therefore returned with the old index over the new list, and a jump
on desktop wrote a song never heard into the history. `add`/`insert` (`_insert`), `removeAt`, `removeRange`, `move` and
`clear` now wait one event-loop turn (`_letEditEventArrive`) after `_sequenceEditsInFlight` is lowered. The wait comes
after it on purpose: an event handled while the counter is up keeps the old song where the index did not change, so the
next song would start with the old position and length. For the same reason the adapter must not wait at the end of
`_editPlaylist`.
