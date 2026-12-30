// gf_song_features.h - What the networks that find beats and chords look at.
//
// Neither hears the song itself. "Beat This!" reads a mel spectrogram, fifty
// columns a second; BTC reads a constant-Q transform, whose rows are quarter
// tones, ten seconds at a time. Both must be computed exactly as when the
// networks were trained: the formulas are those of torchaudio and librosa.
#ifndef GF_SONG_FEATURES_H
#define GF_SONG_FEATURES_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// The rate both networks know, in one channel.
#define GF_FEATURES_RATE 22050

/// Rows of the mel spectrogram, and samples between two columns.
#define GF_MEL_BANDS 128
#define GF_MEL_HOP 441

/// Rows and columns of a block of the constant-Q transform, and its length.
#define GF_CQT_BINS 144
#define GF_CQT_COLUMNS 108
#define GF_CQT_BLOCK (GF_FEATURES_RATE * 10)

/// A song being looked at.
typedef struct gf_features gf_features;

/// Loads the sum of [count] files, 16-bit mono WAVs at GF_FEATURES_RATE: some
/// of the instruments of a song, or the song itself as one. NULL when a file
/// cannot be read.
gf_features* gf_features_open(const char* const* paths, int count);

/// Columns of the mel spectrogram, and blocks of the constant-Q transform.
int gf_features_mel_columns(const gf_features* features);
int gf_features_cqt_blocks(const gf_features* features);

/// Computes [count] columns of the mel spectrogram from [first], as
/// [count][GF_MEL_BANDS]. Columns beyond either end are silent.
void gf_features_mel(gf_features* features, int first, int count, float* out);

/// Computes [block] of the constant-Q transform, in decibel-like units, as
/// [GF_CQT_COLUMNS][GF_CQT_BINS].
void gf_features_cqt(gf_features* features, int block, float* out);

/// How strongly each of the twelve notes, from C, is played in the bass, as
/// [GF_CQT_COLUMNS][12], from a block of gf_features_cqt.
void gf_features_bass(const float* cqt, float* out);

void gf_features_close(gf_features* features);

#ifdef __cplusplus
}
#endif

#endif  // GF_SONG_FEATURES_H
