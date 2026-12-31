/**
 * The band of the arranger on a computer: soundfonts of its own, played by
 * gf_arranger in time with the sound.
 *
 * On Android both live in the audio bus of flutter_midi_pro. Here the desktop
 * audio device calls gf_band_render_block() for each block.
 *
 * Threads: gf_band_render_block() belongs to the audio thread. Loading and
 * unloading come from one other thread at a time; the rest from any.
 */
#ifndef GF_BAND_H
#define GF_BAND_H

#include "gf_arranger.h"

#if defined(_WIN32)
  #define GF_BAND_API __declspec(dllexport)
#else
  #define GF_BAND_API __attribute__((visibility("default")))
#endif

/** Soundfonts loaded at once: the app's own, and those being swapped. */
#define GF_BAND_SYNTHS 4

/** Loads the soundfont at [path] (UTF-8). Returns its number from 1, or -1. */
GF_BAND_API int gf_band_load(const char* path, float sampleRate, float gain);

/** Lets go of soundfont [id], once the audio thread is done with it. */
GF_BAND_API void gf_band_unload(int id);

GF_BAND_API void gf_band_program(int id, int channel, int bank, int program);
GF_BAND_API void gf_band_control(int id, int channel, int control, int value);

/** Presses (velocity above 0) or releases (0) a key. */
GF_BAND_API void gf_band_note(int id, int channel, int key, int velocity);

/** The master level, the same as the keyboards'. */
GF_BAND_API void gf_band_set_gain(float gain);

/** Gets the arranger ready. Returns 0 when there is no memory for it. */
GF_BAND_API int gf_native_arranger_open(void);

/** The arranger that the gf_arranger_* functions take. */
GF_BAND_API gf_arranger* gf_native_arranger(void);

/** Plays the arranger and its band into [outL] and [outR]. Audio thread. */
GF_BAND_API void gf_band_render_block(float* outL, float* outR, int frames);

#endif
