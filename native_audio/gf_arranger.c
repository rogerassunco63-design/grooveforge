#include "gf_arranger.h"

#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

/** Keys held at most. A style rarely holds thirty; one more is not played. */
#define MAX_VOICES 128

/** Set in a packed chord that is one, so that zero means none. */
#define CHORD_SET (1ull << 63)

/** Set in a packed request that is one. */
#define REQUEST_SET 0x100u
#define REQUEST_STOP 0x200u

/** One section of a style. */
typedef struct {
    gf_arr_event* events;
    int count;
    int32_t length; /**< In ticks; 0 when the style has no such section. */
} Section;

struct gf_arr_style {
    int32_t barTicks;
    Section sections[GF_ARR_SECTIONS];
    struct { int id, channel; } parts[GF_ARR_PARTS];
    /** How far each key's velocity is from as written, in percent: 0. */
    _Atomic int16_t moves[GF_ARR_PARTS][128];
};

/** A key the arranger holds down. */
typedef struct {
    int id, channel;  /**< Where it was pressed, and must be released. */
    int key;          /**< The key that sounds. */
    int32_t ticks;    /**< Left before it is released. */
    gf_arr_event source;
} Voice;

struct gf_arranger {
    gf_arr_note_fn note;

    /* Written by the other thread, read by the audio thread. */
    _Atomic(gf_arr_style*) incoming; /**< Waiting to be played. */
    _Atomic(gf_arr_style*) retired;  /**< No longer played, to be freed. */
    _Atomic uint64_t chord;
    _Atomic uint32_t request;
    _Atomic double bpm;

    /* Written by the audio thread, read by the other. */
    _Atomic int shownSection, shownWaiting, shownPosition;

    /* The audio thread's own. */
    gf_arr_style* style;
    int section;     /**< Playing, or -1. */
    int waiting;     /**< Takes over at the next bar, or -1. */
    int main;        /**< The variation to go (back) to, 0 to 3. */
    int next;        /**< Index of the next event of the section. */
    double position; /**< In ticks, from the section's start. */
    uint64_t heardChord;
    Voice voices[MAX_VOICES];
    int voiceCount;
};

/* ── Styles ─────────────────────────────────────────────────────────────── */

gf_arr_style* gf_arr_style_new(int32_t barTicks) {
    if (barTicks <= 0) return NULL;
    gf_arr_style* style = calloc(1, sizeof(*style));
    if (style) style->barTicks = barTicks;
    return style;
}

void gf_arr_style_free(gf_arr_style* style) {
    if (!style) return;
    for (int i = 0; i < GF_ARR_SECTIONS; ++i) free(style->sections[i].events);
    free(style);
}

int gf_arr_style_set(gf_arr_style* style, int section, int bars,
                     const gf_arr_event* events, int count) {
    if (!style || section < 0 || section >= GF_ARR_SECTIONS) return 0;
    if (bars < 1 || count < 0) return 0;
    gf_arr_event* copy = malloc(sizeof(*copy) * (size_t)(count + 1));
    if (!copy) return 0;
    if (count > 0) memcpy(copy, events, sizeof(*copy) * (size_t)count);
    Section* s = &style->sections[section];
    free(s->events);
    s->events = copy;
    s->count = count;
    s->length = bars * style->barTicks;
    return 1;
}

void gf_arr_style_set_part(gf_arr_style* style, int part, int id, int channel) {
    if (!style || part < 0 || part >= GF_ARR_PARTS) return;
    style->parts[part].id = id;
    style->parts[part].channel = channel & 15;
}

void gf_arr_style_set_key(gf_arr_style* style, int part, int key, int percent) {
    if (!style || part < 0 || part >= GF_ARR_PARTS) return;
    if (key < 0 || key > 127 || percent < 0 || percent > 400) return;
    atomic_store(&style->moves[part][key], (int16_t)(percent - 100));
}

/* ── Orders from the other thread ───────────────────────────────────────── */

gf_arranger* gf_arranger_new(gf_arr_note_fn note) {
    gf_arranger* a = calloc(1, sizeof(*a));
    if (!a) return NULL;
    a->note = note;
    a->section = a->waiting = -1;
    atomic_store(&a->bpm, 120.0);
    atomic_store(&a->shownSection, -1);
    atomic_store(&a->shownWaiting, -1);
    return a;
}

void gf_arranger_free(gf_arranger* a) {
    if (!a) return;
    gf_arr_style_free(a->style);
    gf_arr_style_free(atomic_load(&a->incoming));
    gf_arr_style_free(atomic_load(&a->retired));
    free(a);
}

void gf_arranger_load(gf_arranger* a, gf_arr_style* style) {
    /* The audio thread frees nothing: what it is done with is freed here. */
    gf_arr_style_free(atomic_exchange(&a->retired, NULL));
    /* One that was never taken up is simply replaced. */
    gf_arr_style_free(atomic_exchange(&a->incoming, style));
}

void gf_arranger_set_tempo(gf_arranger* a, double bpm) {
    if (!(bpm >= 20)) bpm = 20;
    if (bpm > 300) bpm = 300;
    atomic_store(&a->bpm, bpm);
}

/* A chord travels as one number, so the audio thread never sees half of one:
 * bits 0-3 the root, 4-7 the bass, then 3 bits per step of the shape. */
void gf_arranger_set_chord(gf_arranger* a, int root, int bass,
                           const int8_t* shape) {
    uint64_t packed = CHORD_SET | (uint64_t)(root % 12) |
                      (uint64_t)(bass % 12) << 4;
    for (int i = 0; i < 12; ++i) {
        int move = shape[i];
        if (move < -3) move = -3;
        if (move > 4) move = 4;
        packed |= (uint64_t)(move + 3) << (8 + 3 * i);
    }
    atomic_store(&a->chord, packed);
}

void gf_arranger_clear_chord(gf_arranger* a) { atomic_store(&a->chord, 0); }

void gf_arranger_play(gf_arranger* a, int section, int main) {
    if (section < 0 || section >= GF_ARR_SECTIONS) return;
    if (main < 0 || main > 3) main = 0;
    atomic_store(&a->request,
                 REQUEST_SET | (uint32_t)section | (uint32_t)main << 4);
}

void gf_arranger_stop(gf_arranger* a) {
    atomic_store(&a->request, REQUEST_STOP);
}

int gf_arranger_section(const gf_arranger* a) {
    return atomic_load(&a->shownSection);
}
int gf_arranger_waiting(const gf_arranger* a) {
    return atomic_load(&a->shownWaiting);
}
int gf_arranger_position(const gf_arranger* a) {
    return atomic_load(&a->shownPosition);
}

/* ── Notes (audio thread) ───────────────────────────────────────────────── */

/**
 * The key that [event] sounds under [chord], or -1 for none.
 *
 * Styles are written over C. The note first moves within the chord (its major
 * third down one step under a minor chord), then the whole goes to the root:
 * up to F, and down from F sharp, so no chord sends the bass out of range.
 */
static int keyUnder(const gf_arr_event* event, uint64_t chord) {
    if (event->follows == GF_ARR_FIXED) return event->note;
    if (!(chord & CHORD_SET)) return -1;
    const int step = event->note % 12;
    int root = (int)(chord & 15);
    const int bass = (int)(chord >> 4 & 15);
    int key = event->note + (int)(chord >> (8 + 3 * step) & 7) - 3;
    /* Under a slash chord the bass plays its lower note instead of the root. */
    if (event->follows == GF_ARR_BASS && step == 0) root = bass;
    key += root > 5 ? root - 12 : root;
    return key >= 0 && key < 128 ? key : -1;
}

/** Releases voice [i]; the last one takes its place. */
static void release(gf_arranger* a, int i) {
    const Voice* v = &a->voices[i];
    if (v->key >= 0) a->note(v->id, v->channel, v->key, 0);
    a->voices[i] = a->voices[--a->voiceCount];
}

static void releaseAll(gf_arranger* a) {
    while (a->voiceCount > 0) release(a, a->voiceCount - 1);
}

/** Starts [event] on its part's instrument. */
static void start(gf_arranger* a, const gf_arr_event* event) {
    if (event->part >= GF_ARR_PARTS || a->voiceCount == MAX_VOICES) return;
    const int id = a->style->parts[event->part].id;
    const int channel = a->style->parts[event->part].channel;
    if (id == 0) return;
    /* As the player set this drum. */
    const int percent = 100 + atomic_load(&a->style->moves[event->part][event->note & 127]);
    if (percent == 0) return;
    int velocity = (event->velocity * percent + 50) / 100;
    if (velocity < 1) velocity = 1;
    if (velocity > 127) velocity = 127;
    const int key = keyUnder(event, a->heardChord);
    /* The same key pressed again: let go first, or its release would cut
     * the new note short. */
    for (int i = a->voiceCount - 1; i >= 0 && key >= 0; --i) {
        const Voice* v = &a->voices[i];
        if (v->id == id && v->channel == channel && v->key == key) release(a, i);
    }
    a->voices[a->voiceCount++] = (Voice){ id, channel, key,
                                          event->length > 0 ? event->length : 1,
                                          *event };
    a->voices[a->voiceCount - 1].source.velocity = (uint8_t)velocity;
    if (key >= 0) a->note(id, channel, key, velocity);
}

/** Moves the notes held to [chord], so a pad changes along with the hand. */
static void followChord(gf_arranger* a, uint64_t chord) {
    if (chord == a->heardChord) return;
    a->heardChord = chord;
    /* First let go of all that move: one may land where another was. */
    for (int i = 0; i < a->voiceCount; ++i) {
        Voice* v = &a->voices[i];
        if (v->key < 0 || v->key == keyUnder(&v->source, chord)) continue;
        a->note(v->id, v->channel, v->key, 0);
        v->key = -1;
    }
    for (int i = 0; i < a->voiceCount; ++i) {
        Voice* v = &a->voices[i];
        if (v->key >= 0) continue;
        v->key = keyUnder(&v->source, chord);
        if (v->key >= 0) a->note(v->id, v->channel, v->key, v->source.velocity);
    }
}

/** Lets [ticks] go by for the notes held. */
static void age(gf_arranger* a, int32_t ticks) {
    for (int i = a->voiceCount - 1; i >= 0; --i) {
        a->voices[i].ticks -= ticks;
        if (a->voices[i].ticks <= 0) release(a, i);
    }
}

/* ── Sections (audio thread) ────────────────────────────────────────────── */

static int has(const gf_arranger* a, int section) {
    return a->style && section >= 0 && a->style->sections[section].length > 0;
}

/** The variation nearest to [main] that the style has, or -1. */
static int mainFor(const gf_arranger* a, int main) {
    for (int i = main; i >= 0; --i)
        if (has(a, GF_ARR_MAIN + i)) return GF_ARR_MAIN + i;
    for (int i = main + 1; i < 4; ++i)
        if (has(a, GF_ARR_MAIN + i)) return GF_ARR_MAIN + i;
    return -1;
}

/** Goes to [section], [offset] ticks into it. A negative section stops. */
static void enter(gf_arranger* a, int section, double offset) {
    a->section = section;
    a->position = offset;
    a->next = 0;
    if (section < 0) {
        a->waiting = -1;
        releaseAll(a);
        return;
    }
    const Section* s = &a->style->sections[section];
    while (a->next < s->count && s->events[a->next].tick < offset) ++a->next;
}

/** Takes up a style that was handed over, if any. */
static void takeStyle(gf_arranger* a) {
    /* The last one played must have been collected, or there is nowhere to
     * put this one: it waits for another bar. */
    if (atomic_load(&a->retired)) return;
    gf_arr_style* style = atomic_exchange(&a->incoming, NULL);
    if (!style) return;
    atomic_store(&a->retired, a->style);
    a->style = style;
}

static int isEnding(int section) { return section >= GF_ARR_ENDING; }
static int isMain(int section) {
    return section >= GF_ARR_MAIN && section < GF_ARR_FILL;
}
static int isFill(int section) {
    return section >= GF_ARR_FILL && section <= GF_ARR_BREAK;
}

/** Starts from silence with [section], or with the variation without it. */
static void begin(gf_arranger* a, int section) {
    takeStyle(a);
    a->waiting = -1;
    enter(a, has(a, section) ? section : mainFor(a, a->main), 0);
}

/** Takes a fill at once, joining it at the same point of the bar. */
static void joinFill(gf_arranger* a, int section) {
    const int32_t bar = a->style->barTicks;
    const int32_t inBar = (int32_t)a->position % bar;
    a->waiting = -1;
    enter(a, section, inBar + (a->position - (int32_t)a->position));
}

/** Does what the player asked for since the last block. */
static void obey(gf_arranger* a) {
    const uint32_t request = atomic_exchange(&a->request, 0);
    if (request == 0) return;
    if (request & REQUEST_STOP) {
        enter(a, -1, 0);
        return;
    }
    const int section = (int)(request & 15);
    a->main = (int)(request >> 4 & 3);
    if (a->section < 0) {
        /* A song does not begin by its end. */
        if (!isEnding(section)) begin(a, section);
    } else if (isFill(section)) {
        if (has(a, section)) joinFill(a, section);
        else a->waiting = mainFor(a, a->main);
    } else if (isEnding(section) && !has(a, section)) {
        enter(a, -1, 0);
    } else if (isMain(section)) {
        a->waiting = mainFor(a, a->main);
    } else {
        a->waiting = section;
    }
}

/** What to play once a bar has ended at [position]: stays, or moves on. */
static void turnBar(gf_arranger* a, int32_t position) {
    const int section = a->section;
    const int isOver = position >= a->style->sections[section].length;
    /* An intro and an ending are heard whole. */
    const int isWhole = section < GF_ARR_MAIN || isEnding(section);
    const int next = a->waiting;
    if (!isOver && (next < 0 || isWhole) && !atomic_load(&a->incoming)) return;
    if (!isOver && isWhole) return;
    if (isOver && isEnding(section)) {
        enter(a, -1, 0);
        return;
    }
    takeStyle(a);
    a->waiting = -1;
    if (next >= 0 && has(a, next)) enter(a, next, 0);
    else if (!isMain(section) || !has(a, section)) enter(a, mainFor(a, a->main), 0);
    else enter(a, section, isOver ? 0 : position % a->style->sections[section].length);
}

/**
 * Plays up to [ticks] of the section, not past the end of its bar. Returns
 * how many were played.
 */
static double playWithinBar(gf_arranger* a, double ticks) {
    const Section* s = &a->style->sections[a->section];
    const int32_t bar = a->style->barTicks;
    const int32_t barEnd = ((int32_t)a->position / bar + 1) * bar;
    const double end = a->position + ticks;
    const double stop = end < barEnd ? end : barEnd;
    int32_t at = (int32_t)a->position;
    while (a->next < s->count && s->events[a->next].tick < stop) {
        const gf_arr_event* event = &s->events[a->next++];
        /* Keys due before this one are released before it is pressed. */
        if (event->tick > at) {
            age(a, event->tick - at);
            at = event->tick;
        }
        start(a, event);
    }
    const int32_t reached = (int32_t)stop;
    if (reached > at) age(a, reached - at);
    const double played = stop - a->position;
    a->position = stop;
    if (stop >= barEnd) turnBar(a, barEnd);
    return played;
}

void gf_arranger_process(gf_arranger* a, int frames, double sampleRate) {
    followChord(a, atomic_load(&a->chord));
    obey(a);
    double left = frames / sampleRate * atomic_load(&a->bpm) / 60.0 * GF_ARR_PPQ;
    while (a->section >= 0 && left > 1e-9) left -= playWithinBar(a, left);
    atomic_store(&a->shownSection, a->section);
    atomic_store(&a->shownWaiting, a->waiting);
    atomic_store(&a->shownPosition, a->section < 0 ? 0 : (int)a->position);
}
