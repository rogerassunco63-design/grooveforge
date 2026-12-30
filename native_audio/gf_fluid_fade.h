// gf_fluid_fade.h - Keeps a FluidSynth synth from running out of voices.
#ifndef GF_FLUID_FADE_H
#define GF_FLUID_FADE_H

#include <fluidsynth.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Fades out the oldest notes of [synth] until [limit] voices are left.
///
/// A voice is one recording being played; a stereo string layer under a pedal
/// takes hundreds. Out of voices, FluidSynth stops one dead to start the next,
/// which is heard as a click. Called after each note with a limit under the
/// synth's polyphony, this makes room beforehand with a fade of a fraction of
/// a second, which the new notes cover.
///
/// Notes already released go first, then those the pedal holds, then those
/// under the fingers. Not for the audio thread.
FLUIDSYNTH_API void gf_fluid_fade_oldest(fluid_synth_t* synth, int limit);

#ifdef __cplusplus
}
#endif

#endif  // GF_FLUID_FADE_H
