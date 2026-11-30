#!/usr/bin/env python3
"""Assertions for the `boost` phase of ios_gapless_diagnostics.sh (I24).

usage: ios_boost_check.py KIND SAMPLES.jsonl GAP_TOLERANCE_MS

SAMPLES.jsonl holds one row per 250 ms: the playing song, its position and the
equalizer's boost fields (see boost_sample in the script). The fixture songs
are 12 s long: 16, 18 (Q, 44.1 kHz) and 19 (Q48, 48 kHz) are -30 dBFS tagged
+10 dB with their peak, so they are boosted 10 dB; 17 and 20 (H, 0.98 of full
scale, tagged -3 dB) are cut and not boosted (except at a +6 dB pre-amp, where
the limiter lets them reach +3 dB). Q's boost leaking onto H shows in H's
boostAppliedDb; whatever the limiter fails to hold counts in boostClipSamples.
Exit 1 with the problems on stdout.
"""
import json
import statistics
import sys

kind, path, tolerance = sys.argv[1], sys.argv[2], float(sys.argv[3])
rows = [json.loads(line) for line in open(path)]
Q = {"fixture-song-16", "fixture-song-18", "fixture-song-19"}  # fixture-song-21 is the clip control
H = {"fixture-song-17", "fixture-song-20"}
problems = []


def fail(message):
    problems.append(message)


def of(song):
    return [r for r in rows if r["songId"] == song and r.get("playing") is not False]


def mid(song, low=1000, high=8500):
    return [r for r in of(song) if low <= r["positionMs"] <= high and r["boostAppliedDb"] is not None]


def expect_level(song, wanted, high=8500):
    samples = mid(song, high=high)
    if len(samples) < 8:
        fail("%s: only %d mid-song samples" % (song, len(samples)))
        return None
    worst = max(abs(r["boostAppliedDb"] - wanted) for r in samples)
    if worst > 0.1:
        fail("%s: boostAppliedDb off by %.2f dB from %g mid-song" % (song, worst, wanted))
    return statistics.median(r["boostAppliedDb"] for r in samples)


def increase(key, stop=None):
    """How much a cumulative per-tap counter grew during this run (up to row `stop`). The first row
    is the baseline, and a counter that restarts (a new native player) counts from its new value."""
    total, previous = 0, None
    for r in rows:
        value = r.get(key) or 0
        if previous is not None:
            total += value - previous if value >= previous else value
        previous = value
        if r is stop:
            break
    return total


def max_clip():
    return increase("boostClipSamples")


def table():
    lines = []
    for song in sorted({r["songId"] for r in rows if r["songId"]}):
        samples = mid(song)
        if not samples:
            continue
        applied = statistics.median(r["boostAppliedDb"] for r in samples)
        eq = [r["levelDeltaDb"] for r in samples if r["levelDeltaDb"] is not None]
        level = statistics.median(eq) if eq else float("nan")
        lines.append("  %-16s requested %5.2f applied %6.2f eq %6.2f dB -> level delta %6.2f dB, rate %s Hz" % (
            song, statistics.median(r["boostRequestedDb"] for r in samples), applied, level, level + applied,
            samples[0].get("sampleRate")))
    return lines


if kind == "on":
    for song in sorted(Q | H):
        expect_level(song, 10 if song in Q else 0)
    songs = [s for s in ("fixture-song-16", "fixture-song-17", "fixture-song-18", "fixture-song-19", "fixture-song-20") if of(s)]
    if len(songs) != 5:
        fail("only %d of 5 songs played" % len(songs))
    for song in songs[:-1]:
        # The guard is on for the last 3 s of a song (and a tick), never earlier.
        early = [r for r in of(song) if 1000 <= r["positionMs"] < 8500 and r["boostGuarded"]]
        if early:
            fail("%s: guarded at %d ms" % (song, early[0]["positionMs"]))
        tail = [r for r in of(song) if r["positionMs"] >= 9500]
        if tail and not any(r["boostGuarded"] for r in tail):
            fail("%s: never guarded in its last 2.5 s" % song)
        # The tail of a song that is followed by a quieter one drops to that song's boost.
    gaps = rows[-1].get("transitionGapsMs") or []
    if len(gaps) < 4:
        fail("only %d transition gaps measured" % len(gaps))
    else:
        for index, gap in enumerate(gaps[-4:]):
            limit = tolerance if index < 2 else 1500  # Q -> Q48 and Q48 -> H switch the source format
            if gap > limit:
                fail("gap %d is %.1f ms (limit %g)" % (index + 1, gap, limit))
    # Q's tail before H: at or under H's boost (0) from the guard on.
    for q, h in (("fixture-song-16", "fixture-song-17"), ("fixture-song-18", "fixture-song-19")):
        tail = [r for r in of(q) if r["positionMs"] >= 9500 and r["boostGuarded"]]
        if q == "fixture-song-16" and tail and max(r["boostAppliedDb"] for r in tail) > 0.1:
            fail("%s: its tail still plays at %.2f dB before %s" % (q, max(r["boostAppliedDb"] for r in tail), h))
    if max_clip() != 0:
        fail("boostClipSamples reached %d" % max_clip())
    print("  gaps %s, clip samples %d" % (gaps[-4:], max_clip()))
elif kind == "off":
    worst = max((abs(r["boostAppliedDb"] or 0) for r in rows), default=0)
    requested = max((abs(r["boostRequestedDb"] or 0) for r in rows), default=0)
    if worst > 0.01 or requested > 0:
        fail("boost applied %.3f dB, requested %.3f dB with ReplayGain off" % (worst, requested))
    if max_clip() != 0:
        fail("boostClipSamples reached %d with ReplayGain off" % max_clip())
elif kind == "skip":
    # The skip is requested at 4000 ms; a sample after it can still name Q.
    expect_level("fixture-song-16", 10, high=3600)
    h = of("fixture-song-17")
    if len(h) < 4:
        fail("fixture-song-17 never played")
    elif max(r["boostAppliedDb"] for r in h) > 0.1:
        fail("H boosted by up to %.2f dB after the skip" % max(r["boostAppliedDb"] for r in h))
    if max_clip() != 0:
        fail("boostClipSamples reached %d" % max_clip())
elif kind == "seek":
    # Seeking inside Q from 4 s to 7 s (outside the guard window) keeps Q's own boost: no dip at all.
    expect_level("fixture-song-16", 10)
    if max_clip() != 0:
        fail("boostClipSamples reached %d" % max_clip())
elif kind == "insert":
    h = of("fixture-song-17")
    if len(h) < 4:
        fail("the inserted H never played")
    elif max(r["boostAppliedDb"] for r in h) > 0.1:
        fail("the inserted H was boosted by up to %.2f dB" % max(r["boostAppliedDb"] for r in h))
    expect_level("fixture-song-18", 10)
    if max_clip() != 0:
        fail("boostClipSamples reached %d" % max_clip())
elif kind == "remove":
    # The playing Q is removed from the queue while H is next: H, tagged -3 dB at 0.98 FS, must not
    # inherit Q's +10 dB, not even for its first samples.
    expect_level("fixture-song-16", 10, high=3600)
    h = of("fixture-song-17")
    if len(h) < 4:
        fail("H never played after the removal")
    elif max(r["boostAppliedDb"] for r in h) > 0.1:
        fail("H boosted by up to %.2f dB after the removal" % max(r["boostAppliedDb"] for r in h))
    if max_clip() != 0:
        fail("boostClipSamples reached %d" % max_clip())
elif kind == "rising":
    # H (44.1 kHz, 0.98 FS) then Q48: the boost rises across a format change while the old pipeline
    # still holds H's tail. Nothing of H may be boosted.
    h = of("fixture-song-20")
    if len(h) < 20:
        fail("H played %d samples" % len(h))
    elif max(r["boostAppliedDb"] for r in h) > 0.1:
        fail("H boosted by up to %.2f dB" % max(r["boostAppliedDb"] for r in h))
    expect_level("fixture-song-19", 10)
    if max_clip() != 0:
        fail("boostClipSamples reached %d (H's tail was boosted)" % max_clip())
    gaps = rows[-1].get("transitionGapsMs") or []
    if gaps and gaps[-1] > 1500:
        fail("the format change took %.0f ms" % gaps[-1])
elif kind == "preamp":
    # Pre-amp +6 raises Q's boost from 10 to 12 (the cap) without a song change.
    q = [r for r in of("fixture-song-16") if r["positionMs"] >= 6000 and r["positionMs"] <= 8500]
    if not q or abs(statistics.median(r["boostAppliedDb"] for r in q) - 12) > 0.1:
        fail("Q did not rise to 12 dB after the pre-amp change")
    # H (-3 dB tag) at +6 is raw +3 dB; a pre-amp above Normal arms the limiter (#846), which lets a
    # boost pass the peak ceiling by up to 6 dB, so H plays at no more than +3 dB, limited, unclipped.
    h = of("fixture-song-17")
    mid_h = [r for r in h if r["positionMs"] >= 500]
    if mid_h and not 2.9 <= statistics.median(r["boostAppliedDb"] for r in mid_h) <= 3.1:
        fail("H at %.2f dB, rule: 3" % statistics.median(r["boostAppliedDb"] for r in mid_h))
    if h and max(r["boostAppliedDb"] for r in h) > 3.1:
        fail("H boosted by up to %.2f dB (rule: at most 3)" % max(r["boostAppliedDb"] for r in h))
    if max_clip() != 0:
        fail("boostClipSamples reached %d" % max_clip())
elif kind in ("again", "seekback"):
    # Q plays a second time in this run (a loop-all wrap or a jump back to it), or is sought back
    # from inside its guard window: the clock the native side reads must not leave it latched at
    # min(own, next), so Q is back at 10 dB mid-song with no clip.
    if kind == "again":
        runs = []
        for r in rows:
            if not runs or runs[-1][0] != r["songId"]:
                runs.append((r["songId"], []))
            runs[-1][1].append(r)
        q = [run for song, run in runs if song == "fixture-song-16"]
        if len(q) < 2:
            fail("Q played %d time(s), expected 2" % len(q))
            again = []
        else:
            again = [r for r in q[-1] if 1500 <= r["positionMs"] <= 8500]
    else:
        drop = next((i for i in range(1, len(rows)) if rows[i]["songId"] == rows[i - 1]["songId"] == "fixture-song-16"
                     and rows[i]["positionMs"] < rows[i - 1]["positionMs"] - 3000), None)
        if drop is None:
            fail("no seek back seen")
            again = []
        else:
            again = [r for r in rows[drop:] if r["songId"] == "fixture-song-16" and 3500 <= r["positionMs"] <= 8500]
    if len(again) < 8:
        fail("only %d mid-song samples of the second play" % len(again))
    elif max(abs(r["boostAppliedDb"] - 10) for r in again) > 0.1:
        fail("Q is at %.2f dB mid-song after the wrap/jump/seek (min %.2f)" % (
            statistics.median(r["boostAppliedDb"] for r in again), min(r["boostAppliedDb"] for r in again)))
    if max_clip() != 0:
        fail("boostClipSamples reached %d" % max_clip())
elif kind == "clip":
    # Positive control: fixture-song-21 is a 0.5 FS sine boosted 10 dB by an (artificially) wrong peak
    # tag, so without the limiter |x| > 1 on 56 % of its samples. The tap's limiter (#846) guards every
    # boost, so it must engage on most frames up to the next song's start and leave no clipped sample.
    expect_level("fixture-song-21", 10)
    after = next((r for r in rows if r["songId"] == "fixture-song-16"), None)
    if after is None or not after.get("processedFrames"):
        fail("the song after the control never played")
    else:
        limited, frames = increase("limitedFrames", after), increase("processedFrames", after)
        share = limited / max(frames, 1)
        print("  limited share %.3f (%d of %d frames), clip samples %d" % (share, limited, frames, max_clip()))
        if share < 0.45:
            fail("limited share %.3f under 0.45: the limiter did not hold the boost" % share)
        if max_clip() != 0:
            fail("boostClipSamples reached %d past the limiter" % max_clip())
elif kind == "level":
    pass
else:
    fail("unknown kind %s" % kind)

for line in table():
    print(line)
if problems:
    print("FAIL: " + "; ".join(problems))
    sys.exit(1)
print("ok")
