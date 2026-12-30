// gf_opus_track.h - The tracks of a song, kept small.
//
// Six instruments as WAV files take over a gigabyte every twenty minutes. As
// Opus (Xiph, BSD) they take a tenth, and sound the same. An Opus file cannot
// be jumped into at an exact frame, as the player must; so its packets, 20 ms
// each, are kept in a file of our own with a table of where each begins.
//
// A track is stereo at 48 kHz, the one rate Opus works at.
#ifndef GF_OPUS_TRACK_H
#define GF_OPUS_TRACK_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define GF_OPUS_RATE 48000

/// Packs [wav], 16-bit stereo at GF_OPUS_RATE, into [target], at about
/// [bitrate] bits a second; silence takes next to none. Returns the number of
/// frames, or -1.
int64_t gf_opus_pack(const char* wav, const char* target, int bitrate);

/// The other way round. Returns the number of frames, or -1.
int64_t gf_opus_unpack(const char* source, const char* wav);

/// A packed track being read, by one thread.
typedef struct gf_opus_track gf_opus_track;

/// Opens [path], or returns NULL when it is not a packed track.
gf_opus_track* gf_opus_open(const char* path);

int64_t gf_opus_frames(const gf_opus_track* track);

/// Reads up to [count] frames from [from] into [out], both sides interleaved.
/// Returns how many there were. Going on from the last read costs least.
int gf_opus_read(gf_opus_track* track, int64_t from, int count, int16_t* out);

void gf_opus_close(gf_opus_track* track);

#ifdef __cplusplus
}
#endif

#endif  // GF_OPUS_TRACK_H
