// gf_sfz — an SFZ instrument played by sfizz (BSD-2), behind the note calls the
// rest of the app uses for soundfonts.
//
// An SFZ instrument is a text file that says which recording plays for which
// key and force, next to the recordings themselves. A piano can take several
// gigabytes, so only the start of each recording is kept in memory: sfizz reads
// the rest from storage, on its own threads, while the note sounds.
#pragma once

#ifdef __cplusplus
extern "C" {
#endif

/// One SFZ instrument, ready to play.
typedef struct gf_sfz gf_sfz;

/// Loads the .sfz file at [path], to be rendered at [sampleRate] in blocks of
/// at most [maxFrames].
///
/// Slow: it opens every recording. Returns NULL when the file cannot be read
/// or none of its recordings can be found, since it would only be silent.
gf_sfz* gf_sfz_open(const char* path, double sampleRate, int maxFrames);

/// Frees [sfz]. Nothing may be rendering it or sending it events any more.
void gf_sfz_close(gf_sfz* sfz);

// ── Events ───────────────────────────────────────────────────────────────────
//
// From any thread but the audio one. They are queued and take effect at the
// next block, since sfizz takes events on the audio thread only.

/// Presses [key] with [velocity] (1–127).
void gf_sfz_note_on(gf_sfz* sfz, int key, int velocity);

/// Releases [key].
void gf_sfz_note_off(gf_sfz* sfz, int key);

/// Sends a MIDI controller. Volume (7) and pan (10) are applied here, as the
/// soundfont synth does, so a fader acts alike on both kinds of instrument.
void gf_sfz_cc(gf_sfz* sfz, int controller, int value);

/// Bends the pitch: 0–16383, 8192 at rest.
void gf_sfz_pitch_bend(gf_sfz* sfz, int value);

/// Lifts the pedal and cuts every note.
void gf_sfz_all_off(gf_sfz* sfz);

/// Sets the output level, 1 being the reference.
void gf_sfz_set_gain(gf_sfz* sfz, float gain);

// ── Rendering ────────────────────────────────────────────────────────────────

/// Writes the next [frames] samples to [outL] and [outR]. Audio thread only;
/// takes no lock and allocates nothing.
void gf_sfz_render(gf_sfz* sfz, float* outL, float* outR, int frames);

/// How many voices sound now. For tests.
int gf_sfz_active_voices(gf_sfz* sfz);

#ifdef __cplusplus
}
#endif
