#include "NavisBoost.h"

#include <float.h>
#include <math.h>
#include <string.h>

// MARK: decision

static double clampDb(double db) {
    if (!(db > 0)) return 0; // NaN, zero and negative
    return db > NAVIS_BOOST_MAX_DB ? NAVIS_BOOST_MAX_DB : db;
}

static double lower(double a, double b) { return a < b ? a : b; }

void navis_boost_decide(const NavisBoostInput *in, int windowMs, NavisBoostOutput *out) {
    double own = clampDb(in->ownDb);
    double next = isnan(in->nextDb) ? own : clampDb(in->nextDb);
    double speed = in->speed > 0 && isfinite(in->speed) ? in->speed : 1;
    double duration = NAN; // the smaller known duration
    if (isfinite(in->playerDurationMs) && in->playerDurationMs > 0) duration = in->playerDurationMs;
    if (isfinite(in->tagDurationMs) && in->tagDurationMs > 0 && !(in->tagDurationMs >= duration)) duration = in->tagDurationMs;
    bool unknown = !isfinite(duration) || !isfinite(in->positionMs);
    bool guarded = in->latched || unknown || duration < windowMs + 1000
                   || (duration - in->positionMs) / speed <= windowMs;
    double db = guarded ? lower(own, next) : own;
    // The latch and the hold both bound the value by the one in force.
    if (in->latched || in->held) db = lower(db, clampDb(in->previousDb));
    out->targetDb = db;
    out->guarded = guarded;
    // Unknown timing guards but does not latch: it lasts only until the item is ready, and a latch
    // taken then would hold the song at min(own, next) for the whole song.
    out->latched = guarded && !unknown;
}

// MARK: song events

void navis_boost_events_init(NavisBoostEvents *s) { memset(s, 0, sizeof *s); }

uint64_t navis_boost_note_command(NavisBoostEvents *s, const void *destination) {
    s->latched = false;
    s->held = true;
    s->commandPending = true;
    s->commandItem = destination;
    return ++s->generation;
}

bool navis_boost_note_current_item(NavisBoostEvents *s, const void *item, uint64_t *generation) {
    if (item == s->lastItem) return false;
    s->lastItem = item;
    bool commanded = s->commandPending && (!s->commandItem || s->commandItem == item);
    s->commandPending = false;
    s->commandItem = NULL;
    s->latched = false;
    if (commanded) { // the command's own change: still held, and the hold counts from here
        *generation = ++s->generation;
        return true;
    }
    s->held = false; // natural: the tap rendered past the old song's end before this change
    s->generation++; // a pending rise timer is stale
    return false;
}

bool navis_boost_hold_expired(NavisBoostEvents *s, uint64_t generation) {
    if (generation != s->generation) return false;
    s->held = false;
    return true;
}

float navis_boost_linear(double db) {
    if (!(db > 0)) return 1.0f;
    return (float)pow(10.0, clampDb(db) / 20.0);
}

float navis_replaygain_cut_linear(double db) {
    if (!isfinite(db) || db >= 0) return 1.0f;
    float linear = powf(10.0f, (float)db / 20.0f);
    const float floorLinear = 0.001f; // -60 dB
    return linear < floorLinear ? floorLinear : linear;
}

// MARK: ramp

static float clampTarget(float target) {
    if (!(target >= 1.0f)) return 1.0f; // NaN and a cut
    return target > NAVIS_BOOST_MAX_LINEAR ? NAVIS_BOOST_MAX_LINEAR : target;
}

void navis_boost_ramp_init(NavisBoostRamp *r, int sampleRate) {
    r->rampFrames = sampleRate / 50 > 1 ? sampleRate / 50 : 1;
    r->gain = r->target = r->start = 1.0f;
    r->step = 0;
    r->remaining = 0;
    r->primed = false;
}

void navis_boost_ramp_snap(NavisBoostRamp *r, float target) {
    r->gain = r->target = r->start = clampTarget(target);
    r->step = 0;
    r->remaining = 0;
    r->primed = true;
}

void navis_boost_ramp_process(NavisBoostRamp *r, float *const *channels, int count, int frames, float target,
                              uint64_t *clipCount) {
    if (frames <= 0) return;
    target = clampTarget(target);
    if (!r->primed) navis_boost_ramp_snap(r, target);
    if (target != r->target) {
        r->target = target;
        r->start = r->gain;
        r->step = (target - r->gain) / (float)r->rampFrames;
        r->remaining = r->rampFrames;
    }
    if (r->remaining == 0 && r->gain == 1.0f) return; // unity: bit-exact, nothing can clip
    float endGain = r->gain;
    int endRemaining = r->remaining;
    uint64_t clipped = 0;
    for (int c = 0; c < count; c++) {
        float *x = channels[c];
        float gain = r->gain;
        int remaining = r->remaining;
        for (int i = 0; i < frames; i++) {
            if (remaining > 0) {
                remaining--;
                gain = remaining == 0 ? r->target : r->start + r->step * (float)(r->rampFrames - remaining);
            }
            float y = x[i] * gain;
            x[i] = y;
            if (gain > 1.0f && fabsf(y) > 1.0f) clipped++;
        }
        endGain = gain;
        endRemaining = remaining;
    }
    r->gain = endGain; // every channel ends on the same gain
    r->remaining = endRemaining;
    *clipCount += clipped;
}

// MARK: limiter

void navis_limiter_init(NavisLimiter *l, int sampleRate, float *scratch, int capacity) {
    int attack = (int)lroundf((float)sampleRate * 0.002f);
    l->attackStep = 1.0f / (float)(attack > 1 ? attack : 1);
    l->releaseCoef = 1.0f - expf(-1.0f / ((float)sampleRate * 0.1f));
    l->need = scratch;
    l->capacity = scratch ? capacity : 0;
    l->gain = 1.0f;
    l->deficit = 0;
}

void navis_limiter_reset(NavisLimiter *l) { l->gain = 1.0f, l->deficit = 0; }

static uint64_t limitChunk(NavisLimiter *l, float *const *channels, int count, int off, int n, bool armed) {
    float *g = l->need;
    bool over = false;
    for (int i = 0; i < n; i++) {
        float peak = 0;
        for (int c = 0; c < count && armed; c++) { // unarmed: no need, the limiter only releases
            float v = fabsf(channels[c][off + i]);
            if (v > peak && v <= FLT_MAX) peak = v; // NaN and infinity never count
        }
        over |= peak > NAVIS_LIMITER_CEILING;
        g[i] = peak > NAVIS_LIMITER_CEILING ? NAVIS_LIMITER_CEILING / peak : 1.0f;
    }
    if (!over && l->gain >= 1.0f) return 0; // bit-exact
    for (int i = n - 2; i >= 0; i--) {
        float a = g[i + 1] + l->attackStep;
        if (a < g[i]) g[i] = a;
    }
    // The release works on the deficit 1 - g: near unity a float gain cannot hold a step that small
    // and would stall below 1.
    float deficit = l->deficit, keep = 1.0f - l->releaseCoef;
    uint64_t limited = 0;
    for (int i = 0; i < n; i++) {
        deficit *= keep;
        if (1.0f - deficit > g[i]) deficit = 1.0f - g[i];
        g[i] = 1.0f - deficit;
        limited += g[i] < NAVIS_LIMITER_COUNT_BELOW;
    }
    for (int c = 0; c < count; c++) {
        float *x = channels[c] + off;
        for (int i = 0; i < n; i++) x[i] *= g[i];
    }
    if (deficit < 1e-6f) deficit = 0;
    l->deficit = deficit;
    l->gain = 1.0f - deficit;
    return limited;
}

uint64_t navis_limiter_process(NavisLimiter *l, float *const *channels, int count, int frames, bool armed) {
    if (l->capacity <= 0 || frames <= 0 || (!armed && l->gain >= 1.0f)) return 0;
    uint64_t limited = 0;
    for (int off = 0; off < frames;) {
        int n = frames - off < l->capacity ? frames - off : l->capacity;
        limited += limitChunk(l, channels, count, off, n, armed);
        off += n;
    }
    return limited;
}
