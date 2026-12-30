// gf_fluid_fade_smoke_test.c - Low chords under a held pedal, on the bundled
// soundfont: the synth must never cut a note short.
//
//   gf_fluid_fade_smoke_test assets/soundfonts/default.sf2
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "gf_fluid_fade.h"

#define RATE 48000
#define BLOCK 96
#define BLOCKS (RATE * 10 / BLOCK)

/// Plays ten seconds of [program] and returns its left side. [polyphony] is
/// the synth's own limit, [limit] the one notes are faded at, 0 for none.
static float* play(const char* path, int program, int polyphony, int limit,
                   int* peak) {
    static const int keys[] = {36, 43, 48, 52, 55, 60, 64, 67,
                               41, 48, 53, 57, 60, 65, 69, 72};
    fluid_settings_t* settings = new_fluid_settings();
    fluid_settings_setnum(settings, "synth.sample-rate", RATE);
    fluid_settings_setint(settings, "synth.polyphony", polyphony);
    fluid_settings_setint(settings, "synth.reverb.active", 0);
    fluid_settings_setint(settings, "synth.chorus.active", 0);
    fluid_synth_t* synth = new_fluid_synth(settings);
    const int font = fluid_synth_sfload(synth, path, 0);
    fluid_synth_program_select(synth, 0, font, 0, program);
    fluid_synth_cc(synth, 0, 64, 127);

    float* out = calloc((size_t)BLOCKS * BLOCK, sizeof(float));
    float right[BLOCK], fx[BLOCK];
    int step = 0;
    *peak = 0;
    for (int block = 0; block < BLOCKS; ++block) {
        if (block % 60 == 0) {  // two notes every 120 ms
            for (int i = 0; i < 2; ++i) {
                const int key = keys[(step * 2 + i) % 16] + (step / 8 % 2) * 2;
                fluid_synth_noteon(synth, 0, key, 100);
                if (limit > 0) gf_fluid_fade_oldest(synth, limit);
                fluid_synth_noteoff(synth, 0, key);
            }
            ++step;
        }
        memset(right, 0, sizeof(right));
        float* outs[2] = {out + block * BLOCK, right};
        float* fxs[4] = {fx, fx, fx, fx};
        fluid_synth_process(synth, BLOCK, 4, fxs, 2, outs);
        const int voices = fluid_synth_get_active_voice_count(synth);
        if (voices > *peak) *peak = voices;
    }
    delete_fluid_synth(synth);
    delete_fluid_settings(settings);
    return out;
}

/// How sharply [x] turns at [i]: next to nothing in a wave, large at a cut.
static double turn(const float* x, int i) {
    return x[i] - 2.0 * x[i - 1] + x[i - 2];
}

/// Counts the notes cut short in [out], against [reference] where none is.
///
/// The difference between the two is the notes that are missing. One that was
/// faded is missing smoothly; one that was cut starts to be missing within a
/// sample, a turn far sharper than those of the wave on either side.
static int count_cuts(const float* out, const float* reference) {
    const int count = BLOCKS * BLOCK, around = RATE / 200;
    float* missing = malloc(sizeof(float) * (size_t)count);
    double power = 0;
    for (int i = 0; i < count; ++i) {
        missing[i] = reference[i] - out[i];
        power += reference[i] * reference[i];
    }
    const double audible = 0.02 * sqrt(power / count);
    int cuts = 0;
    for (int i = around + 2; i < count - around; ++i) {
        const double sharp = fabs(turn(missing, i));
        if (sharp < audible) continue;
        double usual = 0;
        for (int j = -around; j < around; ++j) {
            if (abs(j) > 2) usual += turn(missing, i + j) * turn(missing, i + j);
        }
        if (sharp < 8 * sqrt(usual / (2 * around))) continue;
        ++cuts;
        i += around;
    }
    free(missing);
    return cuts;
}

int main(int argc, char** argv) {
    if (argc < 2) return 2;
    static const int programs[] = {0, 4, 19, 48, 50, 61, 89};
    int failures = 0, old_cuts = 0;
    for (int i = 0; i < 7; ++i) {
        int peak;
        float* reference = play(argv[1], programs[i], 1024, 0, &peak);
        float* before = play(argv[1], programs[i], 32, 0, &peak);
        float* now = play(argv[1], programs[i], 256, 160, &peak);
        const int cuts_before = count_cuts(before, reference);
        const int cuts = count_cuts(now, reference);
        old_cuts += cuts_before;
        const int ok = cuts == 0 && peak < 256;
        if (!ok) ++failures;
        printf("%s program %d: %d cuts (32 voices: %d), %d voices at most\n",
               ok ? "PASS" : "FAIL", programs[i], cuts, cuts_before, peak);
        free(reference);
        free(before);
        free(now);
    }
    // The test must be able to hear what it looks for.
    if (old_cuts == 0) ++failures;
    printf("%s\n", failures == 0 ? "PASS" : "FAIL");
    return failures == 0 ? 0 : 1;
}
