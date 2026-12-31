/**
 * The arranger: plays a style (drums, bass, accompaniment) under the player's
 * hands, following the chord held in the left one.
 *
 * It runs on the audio clock: gf_arranger_process() is called once per audio
 * block, before the instruments render, so the rhythm holds steady however
 * busy the screen is. It makes no sound itself; it presses and releases keys
 * through a callback.
 *
 * Threads: gf_arranger_process() belongs to the audio thread and never
 * allocates, locks or waits. Everything else is called from one other thread.
 */
#ifndef GF_ARRANGER_H
#define GF_ARRANGER_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/** Ticks in a quarter note. */
#define GF_ARR_PPQ 480

/** Parts of a style: each plays one sound on a channel of its own. */
#define GF_ARR_PARTS 16

/** How a note answers the chord held. */
enum {
    GF_ARR_FIXED = 0,  /**< Not at all: drums. */
    GF_ARR_CHORD = 1,  /**< Moves to fit it. */
    GF_ARR_BASS = 2    /**< The same, but takes the lower note of a slash chord. */
};

/** Sections of a style, by what they are for. */
enum {
    GF_ARR_INTRO = 0,   /**< 3 intros, each leading into a variation. */
    GF_ARR_MAIN = 3,    /**< 4 variations (A to D), which loop. */
    GF_ARR_FILL = 7,    /**< 4 fills, one leading into each variation. */
    GF_ARR_BREAK = 11,  /**< 1 break, going back to the variation. */
    GF_ARR_ENDING = 12, /**< 3 endings, after which the arranger stops. */
    GF_ARR_SECTIONS = 15
};

/** One note of a section, written as if the chord were C major seventh. */
typedef struct {
    int32_t tick;         /**< When it starts, from the section's start. */
    int32_t length;       /**< How long it is held, in ticks. */
    uint8_t part;         /**< Which part plays it. */
    uint8_t note;         /**< MIDI key. */
    uint8_t velocity;     /**< 1 to 127. */
    uint8_t follows;      /**< GF_ARR_FIXED, GF_ARR_CHORD or GF_ARR_BASS. */
} gf_arr_event;

typedef struct gf_arranger gf_arranger;
typedef struct gf_arr_style gf_arr_style;

/** Presses (velocity above 0) or releases (0) a key of instrument [id]. */
typedef void (*gf_arr_note_fn)(int id, int channel, int key, int velocity);

gf_arranger* gf_arranger_new(gf_arr_note_fn note);
void gf_arranger_free(gf_arranger* a);

/** A new, empty style whose bars last [barTicks]. */
gf_arr_style* gf_arr_style_new(int32_t barTicks);
void gf_arr_style_free(gf_arr_style* style);

/**
 * Gives [style] its [section], [bars] long, with [count] events sorted by
 * tick. The events are copied. Returns 0 when refused.
 */
int gf_arr_style_set(gf_arr_style* style, int section, int bars,
                     const gf_arr_event* events, int count);

/**
 * Has [part] of [style] play on [channel] of instrument [id]; a part never
 * set is silent. It goes with the style, so that the one still playing keeps
 * its own sounds.
 */
void gf_arr_style_set_part(gf_arr_style* style, int part, int id, int channel);

/**
 * Has [key] of [part] play at [percent] of its written velocity, 0 silencing
 * it. Until set, a key plays as written. May be called while the style plays,
 * as long as no other has been loaded after it.
 */
void gf_arr_style_set_key(gf_arr_style* style, int part, int key, int percent);

/**
 * Hands over [style], which the arranger now owns. A style already playing
 * goes on to the end of its bar.
 */
void gf_arranger_load(gf_arranger* a, gf_arr_style* style);

/** Quarter notes per minute, from 20 to 300. */
void gf_arranger_set_tempo(gf_arranger* a, double bpm);

/**
 * The chord to follow. [root] and [bass] are pitch classes (0 is C). [shape]
 * has 12 steps, one per pitch class above the root, each saying how far
 * (-3 to 4) a note written there moves to fit the chord.
 */
void gf_arranger_set_chord(gf_arranger* a, int root, int bass,
                           const int8_t* shape);

/** Forgets the chord: only the drums go on. */
void gf_arranger_clear_chord(gf_arranger* a);

/**
 * Starts with [section], then goes on to variation [main] (0 to 3). While
 * playing: a variation or an ending waits for the next bar, a fill or a break
 * takes over at once for the rest of the bar.
 */
void gf_arranger_play(gf_arranger* a, int section, int main);

/** Stops at once, releasing every key. */
void gf_arranger_stop(gf_arranger* a);

/** Plays the next [frames] frames. Audio thread only. */
void gf_arranger_process(gf_arranger* a, int frames, double sampleRate);

/** The section playing, or -1 when stopped. */
int gf_arranger_section(const gf_arranger* a);

/** The section about to take over, or -1. */
int gf_arranger_waiting(const gf_arranger* a);

/** Ticks since the start of the section playing. */
int gf_arranger_position(const gf_arranger* a);

#ifdef __cplusplus
}
#endif

#endif
