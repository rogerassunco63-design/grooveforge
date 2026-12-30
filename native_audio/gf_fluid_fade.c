// gf_fluid_fade.c - See gf_fluid_fade.h. Compiled into libfluidsynth: the
// quick release it needs, meant for hi-hats, is not in the public interface.
#include "gf_fluid_fade.h"

#include <stddef.h>

#include "fluid_synth.h"
#include "fluid_voice.h"

/// Most voices looked at: more than any synth of the app is given.
#define MAX_VOICES 512

/// The release fluid_voice_kill_excl sets, which marks a voice as fading.
#define FADE_RELEASE (-2000.0f)

/// Whether [voice] is already on its way out.
static int is_fading(fluid_voice_t* voice) {
    return fluid_voice_gen_get(voice, GEN_VOLENVRELEASE) == FADE_RELEASE;
}

/// How much [voice] would be missed: 0 released, 1 on the pedal, 2 under a
/// finger.
static int rank(const fluid_voice_t* voice) {
    if (fluid_voice_is_on(voice)) return 2;
    return fluid_voice_is_sustained(voice) ? 1 : 0;
}

/// Whether [a] should go before [b].
static int goes_first(const fluid_voice_t* a, const fluid_voice_t* b) {
    const int rank_a = rank(a), rank_b = rank(b);
    if (rank_a != rank_b) return rank_a < rank_b;
    return fluid_voice_get_id(a) < fluid_voice_get_id(b);
}

/// The voice to fade next, or NULL when all are fading.
static fluid_voice_t* pick(fluid_voice_t** voices) {
    fluid_voice_t* first = NULL;
    for (int i = 0; i < MAX_VOICES && voices[i] != NULL; ++i) {
        if (is_fading(voices[i])) continue;
        if (first == NULL || goes_first(voices[i], first)) first = voices[i];
    }
    return first;
}

/// Fades every voice of the note [id]: half a stereo pair must not remain.
/// Returns how many there were.
static int fade_note(fluid_voice_t** voices, unsigned int id) {
    int count = 0;
    for (int i = 0; i < MAX_VOICES && voices[i] != NULL; ++i) {
        if (fluid_voice_get_id(voices[i]) != id || is_fading(voices[i])) continue;
        fluid_voice_kill_excl(voices[i]);
        ++count;
    }
    return count;
}

void gf_fluid_fade_oldest(fluid_synth_t* synth, int limit) {
    // Nearly always the case, and cheap to know.
    if (fluid_synth_get_active_voice_count(synth) <= limit) return;

    // The synth's own lock, which its public functions may take again.
    if (synth->use_mutex) fluid_rec_mutex_lock(synth->mutex);
    fluid_voice_t* voices[MAX_VOICES];
    fluid_synth_get_voicelist(synth, voices, MAX_VOICES, -1);
    int live = 0;
    for (int i = 0; i < MAX_VOICES && voices[i] != NULL; ++i) {
        if (!is_fading(voices[i])) ++live;
    }
    while (live > limit) {
        fluid_voice_t* oldest = pick(voices);
        if (oldest == NULL) break;
        live -= fade_note(voices, fluid_voice_get_id(oldest));
    }
    // Leaving any public function hands the changes to the audio thread.
    fluid_synth_get_active_voice_count(synth);
    if (synth->use_mutex) fluid_rec_mutex_unlock(synth->mutex);
}
