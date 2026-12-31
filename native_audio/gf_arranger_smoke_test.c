/** Checks the arranger offline: timing, chords, and moving between sections. */
#include <stdio.h>
#include <string.h>

#include "gf_arranger.h"

#define BAR (4 * GF_ARR_PPQ)
#define RATE 48000.0
#define BLOCK 96

static int failures = 0;
#define CHECK(ok) \
    do { if (!(ok)) { ++failures; printf("FAIL line %d: %s\n", __LINE__, #ok); } } while (0)

static long now;                 /* Frames played so far. */
static int held[128][16];        /* Keys down, by channel. */
static struct { long at; int channel, key; } log_[4096];
static int logged;
static int lastDrum;             /* Velocity of the last drum. */

static void onNote(int id, int channel, int key, int velocity) {
    (void)id;
    held[key][channel] = velocity > 0;
    if (velocity > 0 && channel == 9) lastDrum = velocity;
    if (velocity > 0 && logged < 4096) {
        log_[logged].at = now;
        log_[logged].channel = channel;
        log_[logged++].key = key;
    }
}

static int heldCount(void) {
    int count = 0;
    for (int k = 0; k < 128; ++k)
        for (int c = 0; c < 16; ++c) count += held[k][c];
    return count;
}

/* Plays [bars] bars at 120: one bar is two seconds. */
static void play(gf_arranger* a, double bars) {
    const long end = now + (long)(bars * 2 * RATE);
    while (now < end) {
        gf_arranger_process(a, BLOCK, RATE);
        now += BLOCK;
    }
}

/* A style: a drum on each beat whose key tells the section, a bass on C and a
 * pad on C E G B held all bar. */
static gf_arr_style* makeStyle(int drumBase) {
    gf_arr_style* s = gf_arr_style_new(BAR);
    gf_arr_style_set_part(s, 0, 1, 9);
    gf_arr_style_set_part(s, 1, 1, 1);
    gf_arr_style_set_part(s, 2, 1, 2);
    const int sections[] = { GF_ARR_INTRO, GF_ARR_MAIN, GF_ARR_MAIN + 1,
                             GF_ARR_FILL, GF_ARR_FILL + 1, GF_ARR_ENDING };
    for (int i = 0; i < 6; ++i) {
        gf_arr_event e[16];
        int n = 0;
        const int pad[4] = { 60, 64, 67, 71 };
        e[n++] = (gf_arr_event){ 0, BAR, 1, 36, 100, GF_ARR_BASS };
        for (int k = 0; k < 4; ++k)
            e[n++] = (gf_arr_event){ 0, BAR, 2, (uint8_t)pad[k], 80, 1 };
        for (int b = 0; b < 4; ++b)
            e[n++] = (gf_arr_event){ b * GF_ARR_PPQ, 60, 0,
                                     (uint8_t)(drumBase + sections[i]), 100, 0 };
        CHECK(gf_arr_style_set(s, sections[i], 1, e, n));
    }
    return s;
}

int main(void) {
    gf_arranger* a = gf_arranger_new(onNote);
    gf_arranger_load(a, makeStyle(0));

    /* Without a chord only the drums play, on the beat. */
    gf_arranger_play(a, GF_ARR_MAIN, 0);
    play(a, 2);
    CHECK(logged == 8);
    for (int i = 0; i < logged; ++i) {
        const long late = log_[i].at - (long)(i * RATE / 2);
        CHECK(log_[i].channel == 9 && log_[i].key == GF_ARR_MAIN);
        CHECK(late >= -BLOCK && late <= BLOCK);
    }

    /* A minor chord in the middle of the bar: bass and pad come in with it. */
    play(a, 0.5);
    const int8_t minor7[12] = { 0, 0, 0, 0, -1, 0, 0, 0, 0, 0, 0, -1 };
    gf_arranger_set_chord(a, 9, 9, minor7); /* Am7 */
    play(a, 0.01);
    CHECK(held[33][1]);
    CHECK(held[57][2] && held[60][2] && held[64][2] && held[67][2]);

    /* D/F sharp: the bass takes the lower note, the pad stays D F# A. */
    const int8_t major[12] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 };
    gf_arranger_set_chord(a, 2, 6, major);
    play(a, 0.01);
    CHECK(!held[33][1] && held[30][1]);
    CHECK(held[62][2] && held[66][2] && held[69][2] && !held[57][2]);

    /* Another variation waits for the bar; a fill does not. */
    gf_arranger_play(a, GF_ARR_MAIN + 1, 1);
    play(a, 0.05);
    CHECK(gf_arranger_section(a) == GF_ARR_MAIN);
    CHECK(gf_arranger_waiting(a) == GF_ARR_MAIN + 1);
    play(a, 0.5);
    CHECK(gf_arranger_section(a) == GF_ARR_MAIN + 1);
    CHECK(gf_arranger_waiting(a) == -1);
    gf_arranger_play(a, GF_ARR_FILL, 0);
    play(a, 0.05);
    CHECK(gf_arranger_section(a) == GF_ARR_FILL);
    play(a, 1);
    CHECK(gf_arranger_section(a) == GF_ARR_MAIN);

    /* A new style takes over at the bar, and the beat never moves. */
    gf_arranger_load(a, makeStyle(40));
    play(a, 2);
    CHECK(log_[logged - 1].channel == 9);
    CHECK(log_[logged - 1].key == 40 + GF_ARR_MAIN);
    long last = -1;
    for (int i = 0; i < logged; ++i) {
        if (log_[i].channel != 9) continue;
        if (last >= 0) {
            const long gap = log_[i].at - last - (long)(RATE / 2);
            CHECK(gap >= -BLOCK && gap <= BLOCK);
        }
        last = log_[i].at;
    }

    /* The ending is played whole, then everything is released. */
    gf_arranger_play(a, GF_ARR_ENDING, 0);
    play(a, 1.2);
    CHECK(gf_arranger_section(a) == GF_ARR_ENDING);
    play(a, 1.2);
    CHECK(gf_arranger_section(a) == -1);
    CHECK(heldCount() == 0);

    /* The intro leads into the variation asked for; stop is immediate. */
    gf_arranger_play(a, GF_ARR_INTRO, 1);
    play(a, 0.5);
    CHECK(gf_arranger_section(a) == GF_ARR_INTRO);
    play(a, 1);
    CHECK(gf_arranger_section(a) == GF_ARR_MAIN + 1);
    CHECK(heldCount() > 0);
    gf_arranger_stop(a);
    play(a, 0.01);
    CHECK(gf_arranger_section(a) == -1 && heldCount() == 0);

    /* A drum turned down, then silenced, while it plays. */
    gf_arr_style* s = makeStyle(0);
    gf_arranger_load(a, s);
    gf_arranger_play(a, GF_ARR_MAIN, 0);
    play(a, 0.5);
    CHECK(lastDrum == 100);
    gf_arr_style_set_key(s, 0, GF_ARR_MAIN, 50);
    play(a, 0.5);
    CHECK(lastDrum == 50);
    gf_arr_style_set_key(s, 0, GF_ARR_MAIN, 0);
    const int before = logged;
    play(a, 0.9);
    CHECK(logged == before);

    gf_arranger_free(a);
    printf(failures ? "%d failures\n" : "arranger: ok\n", failures);
    return failures != 0;
}
