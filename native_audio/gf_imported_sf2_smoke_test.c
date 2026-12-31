/**
 * Plays the soundfont that the app's tests made of an imported set (see
 * test/services/style_import_test.dart), to be sure that FluidSynth reads it:
 * a kit on program 0 and a looped bass on program 2. The loop holds 1891
 * frames and rises three times: 70 Hz.
 */
#include <fluidsynth.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

#define RATE 44100

static float sound[2][RATE];

/** Holds [key] for a second and returns how loud it is from [from] on. */
static double play(fluid_synth_t* synth, int font, int program, int key,
                   int from) {
    fluid_synth_all_sounds_off(synth, 0);
    fluid_synth_program_select(synth, 0, font, 0, program);
    fluid_synth_noteon(synth, 0, key, 100);
    fluid_synth_write_float(synth, RATE, sound[0], 0, 1, sound[1], 0, 1);
    fluid_synth_noteoff(synth, 0, key);
    double sum = 0;
    for (int i = from; i < RATE; ++i) sum += sound[0][i] * sound[0][i];
    return sqrt(sum / (RATE - from));
}

/** Times a second that the sound rises through zero, over the last half. */
static int pitch(void) {
    int rises = 0;
    for (int i = RATE / 2 + 1; i < RATE; ++i)
        rises += sound[0][i - 1] <= 0 && sound[0][i] > 0;
    return rises * 2;
}

int main(int argc, char** argv) {
    if (argc < 2) return 2;
    fluid_settings_t* settings = new_fluid_settings();
    fluid_settings_setnum(settings, "synth.sample-rate", RATE);
    fluid_settings_setint(settings, "synth.reverb.active", 0);
    fluid_settings_setint(settings, "synth.chorus.active", 0);
    fluid_synth_t* synth = new_fluid_synth(settings);
    const int font = fluid_synth_sfload(synth, argv[1], 1);
    int failures = font < 0;
    const double drum = play(synth, font, 0, 36, 0);
    const double stereo = play(synth, font, 0, 81, 0);
    const double absent = play(synth, font, 0, 50, RATE / 2);
    /* The recording lasts a twentieth of a second: only its loop is left. */
    const double bass = play(synth, font, 2, 36, RATE / 2);
    const int low = pitch();
    play(synth, font, 2, 48, 0);
    const int high = pitch();
    printf("drum %.4f, stereo %.4f, absent %.6f, bass %.4f, %d Hz, %d Hz\n",
           drum, stereo, absent, bass, low, high);
    failures += drum < 0.001 || stereo < 0.001 || absent > 0.0001;
    failures += bass < 0.001 || abs(low - 70) > 2 || abs(high - 140) > 4;
    delete_fluid_synth(synth);
    delete_fluid_settings(settings);
    puts(failures ? "imported soundfont: FAILED" : "imported soundfont: ok");
    return failures != 0;
}
