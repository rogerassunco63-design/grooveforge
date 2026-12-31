/** Plays a bar of the arranger on a real soundfont, as a computer does. */
#include <math.h>
#include <stdio.h>

#include "gf_band.h"

static float left[960], right[960];

/** Renders [blocks] blocks and returns the loudest sample. */
static float play(int blocks) {
    float peak = 0;
    for (int b = 0; b < blocks; ++b) {
        gf_band_render_block(left, right, 960);
        for (int i = 0; i < 960; ++i) peak = fmaxf(peak, fabsf(left[i]));
    }
    return peak;
}

int main(int argc, char** argv) {
    if (argc < 2) return 2;
    int failures = 0;
    const float before = play(5);
    failures += before != 0;
    failures += !gf_native_arranger_open();
    const int id = gf_band_load(argv[1], 48000, 1);
    failures += id < 1;
    failures += gf_band_load("there is no such file.sf2", 48000, 1) != -1;
    gf_band_program(id, 0, 128, 0);

    gf_arr_style* style = gf_arr_style_new(4 * GF_ARR_PPQ);
    const gf_arr_event kick[] = { { 0, 60, 0, 36, 120, GF_ARR_FIXED },
                                  { 960, 60, 0, 36, 120, GF_ARR_FIXED } };
    gf_arr_style_set(style, GF_ARR_MAIN, 1, kick, 2);
    gf_arr_style_set_part(style, 0, id, 0);
    gf_arranger_load(gf_native_arranger(), style);
    gf_arranger_play(gf_native_arranger(), GF_ARR_MAIN, 0);
    const float playing = play(50);
    failures += playing < 0.01f || gf_arranger_section(gf_native_arranger()) != GF_ARR_MAIN;
    gf_band_control(id, 0, 7, 0);
    play(50);
    const float muted = play(50);
    failures += muted > playing / 20;
    gf_band_unload(id);
    failures += play(5) != 0;
    printf("band: playing %.3f, muted %.4f: %s\n", playing, muted,
           failures ? "FAILED" : "ok");
    return failures != 0;
}
