// gf_player.h - Plays a song, as one file or as separate tracks, under the
// instruments: backing tracks on stage, practice at home.
//
// One worker thread reads every track, mixes them and changes tempo and pitch
// if asked, a tenth of a second ahead. The audio thread only copies the
// result, so a song costs the instruments nothing however many tracks it has.
// And as the tracks are read and mixed together, block by block, from a single
// position, they cannot drift apart: not after a seek, a loop or an hour.
//
// The functions are for one control thread, except gf_player_render.
#ifndef GF_PLAYER_H
#define GF_PLAYER_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Most tracks a song can be split into.
#define GF_PLAYER_MAX_TRACKS 8

/// Opens the [count] files at [paths], 16-bit WAV in mono or stereo or packed
/// tracks (gf_opus_track.h), as the tracks of one song, stopped at its start. All must be at [sample_rate],
/// the rate of the output. What was open is closed first.
///
/// Returns the length in frames, or -1 when a file cannot be played.
int64_t gf_player_open(const char* const* paths, int count, int sample_rate);

/// Stops and closes the song. The files can then be deleted.
void gf_player_close(void);

/// Starts or resumes; from the start again when the song was over.
void gf_player_play(void);

/// Pauses, keeping the position.
void gf_player_pause(void);

/// Moves to [frame], playing or not.
void gf_player_seek(int64_t frame);

/// Whether the song is playing. Turns to 0 by itself at the end.
int gf_player_is_playing(void);

/// Whether the song has played to its end, until played or moved again.
int gf_player_has_ended(void);

/// The frame being heard.
int64_t gf_player_position(void);

/// Level of the whole song, 1 as recorded. Immediate.
void gf_player_set_volume(float gain);

/// Level of [track] on each side, 1 as recorded.
void gf_player_set_track(int track, float left, float right);

/// The loudest sample of [track] heard since the last call, for a meter.
float gf_player_take_peak(int track);

/// Plays at [speed] times the tempo (0.25 to 2) and [semitones] higher or
/// lower (-12 to 12), each without changing the other.
void gf_player_set_stretch(float speed, float semitones);

/// Repeats from [start] to [end], in frames; nowhere when end <= start.
void gf_player_set_loop(int64_t start, int64_t end);

/// Renders a block, for the audio thread: writes [frames] to both sides.
void gf_player_render(float* left, float* right, int frames, void* unused);

#ifdef __cplusplus
}
#endif

#endif  // GF_PLAYER_H
