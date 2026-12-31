#include "gf_band.h"

#include <fluidsynth.h>
#include <stdatomic.h>
#include <string.h>

#if defined(_WIN32)
  #include <windows.h>
  static void restBriefly(void) { Sleep(1); }
#else
  #include <time.h>
  static void restBriefly(void) {
      const struct timespec t = { 0, 1000000 };
      nanosleep(&t, NULL);
  }
#endif

/** Frames rendered at a time, whatever the device asks for. */
#define CHUNK 256

/** A loaded soundfont. The audio thread sees it through [synth] alone. */
typedef struct {
    _Atomic(fluid_synth_t*) synth;
    fluid_settings_t* settings;
} Slot;

static Slot g_slots[GF_BAND_SYNTHS];

/** Set by the audio thread while it is using the synths. */
static _Atomic int g_isRendering;

static _Atomic(gf_arranger*) g_arranger;

/** Frames a second of the synths, for the arranger's clock. */
static _Atomic int g_rate = 48000;

/** The synth numbered [id], or NULL. */
static fluid_synth_t* synthOf(int id) {
    if (id < 1 || id > GF_BAND_SYNTHS) return NULL;
    return atomic_load(&g_slots[id - 1].synth);
}

/** Waits until no block that began before now is still being rendered. */
static void waitForAudio(void) {
    /* A block lasts a few milliseconds; a device that stopped in the middle
     * of one must not hold the app forever. */
    for (int i = 0; i < 200 && atomic_load(&g_isRendering); ++i) restBriefly();
}

int gf_band_load(const char* path, float sampleRate, float gain) {
    int free = 0;
    while (free < GF_BAND_SYNTHS && atomic_load(&g_slots[free].synth)) ++free;
    if (free == GF_BAND_SYNTHS) return -1;

    fluid_settings_t* settings = new_fluid_settings();
    if (!settings) return -1;
    fluid_settings_setnum(settings, "synth.sample-rate", sampleRate);
    fluid_settings_setint(settings, "synth.reverb.active", 0);
    fluid_settings_setint(settings, "synth.chorus.active", 0);
    fluid_synth_t* synth = new_fluid_synth(settings);
    if (!synth || fluid_synth_sfload(synth, path, 1) == FLUID_FAILED) {
        if (synth) delete_fluid_synth(synth);
        delete_fluid_settings(settings);
        return -1;
    }
    fluid_synth_set_gain(synth, gain);
    atomic_store(&g_rate, (int)sampleRate);
    g_slots[free].settings = settings;
    atomic_store(&g_slots[free].synth, synth);
    return free + 1;
}

void gf_band_unload(int id) {
    if (!synthOf(id)) return;
    Slot* slot = &g_slots[id - 1];
    fluid_synth_t* synth = atomic_exchange(&slot->synth, NULL);
    waitForAudio();
    delete_fluid_synth(synth);
    delete_fluid_settings(slot->settings);
    slot->settings = NULL;
}

void gf_band_program(int id, int channel, int bank, int program) {
    fluid_synth_t* synth = synthOf(id);
    int font = 0;
    if (!synth) return;
    fluid_sfont_t* sfont = fluid_synth_get_sfont(synth, 0);
    if (sfont) font = fluid_sfont_get_id(sfont);
    fluid_synth_program_select(synth, channel, font, bank, program);
}

void gf_band_control(int id, int channel, int control, int value) {
    fluid_synth_t* synth = synthOf(id);
    if (synth) fluid_synth_cc(synth, channel, control, value);
}

void gf_band_note(int id, int channel, int key, int velocity) {
    fluid_synth_t* synth = synthOf(id);
    if (!synth) return;
    if (velocity > 0) fluid_synth_noteon(synth, channel, key, velocity);
    else fluid_synth_noteoff(synth, channel, key);
}

void gf_band_set_gain(float gain) {
    for (int id = 1; id <= GF_BAND_SYNTHS; ++id) {
        fluid_synth_t* synth = synthOf(id);
        if (synth) fluid_synth_set_gain(synth, gain);
    }
}

int gf_native_arranger_open(void) {
    if (!atomic_load(&g_arranger))
        atomic_store(&g_arranger, gf_arranger_new(gf_band_note));
    return atomic_load(&g_arranger) != NULL;
}

gf_arranger* gf_native_arranger(void) { return atomic_load(&g_arranger); }

/** Adds [frames] frames of every synth to [outL] and [outR]. */
static void renderChunk(float* outL, float* outR, int frames) {
    float left[CHUNK], right[CHUNK];
    for (int id = 1; id <= GF_BAND_SYNTHS; ++id) {
        fluid_synth_t* synth = synthOf(id);
        if (!synth) continue;
        fluid_synth_write_float(synth, frames, left, 0, 1, right, 0, 1);
        for (int i = 0; i < frames; ++i) {
            outL[i] += left[i];
            outR[i] += right[i];
        }
    }
}

void gf_band_render_block(float* outL, float* outR, int frames) {
    memset(outL, 0, sizeof(float) * (size_t)frames);
    memset(outR, 0, sizeof(float) * (size_t)frames);
    gf_arranger* arranger = atomic_load(&g_arranger);
    if (!arranger) return;
    atomic_store(&g_isRendering, 1);
    for (int at = 0; at < frames; at += CHUNK) {
        const int count = frames - at < CHUNK ? frames - at : CHUNK;
        gf_arranger_process(arranger, count, atomic_load(&g_rate));
        renderChunk(outL + at, outR + at, count);
    }
    atomic_store(&g_isRendering, 0);
}
