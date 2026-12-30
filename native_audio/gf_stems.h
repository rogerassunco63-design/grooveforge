// gf_stems.h - The sound side of splitting a song into its instruments.
//
// The network (HTDemucs, six sources) works on windows of a few seconds and
// hears each twice: as a wave, and as a spectrogram. This prepares both, turns
// what comes back into sound, joins the windows without a seam and writes one
// WAV per instrument. Running the network is left to the caller, as it takes a
// different library on each platform.
//
//   gf_stems* s = gf_stems_open(song, files, window);
//   while (gf_stems_next(s, mix, spectrogram)) {
//     run the network;
//     gf_stems_add(s, spectrograms, waves);
//   }
//   gf_stems_close(s);
#ifndef GF_STEMS_H
#define GF_STEMS_H

#ifdef __cplusplus
extern "C" {
#endif

/// The instruments, in the order the network gives them: drums, bass, other,
/// vocals, guitar, piano.
#define GF_STEMS_COUNT 6

/// The only rate the network knows.
#define GF_STEMS_RATE 44100

/// Bands of a spectrogram, and samples between two of its columns.
#define GF_STEMS_BANDS 2048
#define GF_STEMS_HOP 1024

typedef struct gf_stems gf_stems;

/// Columns of the spectrogram of a [window] of samples.
int gf_stems_columns(int window);

/// Starts on [song], a stereo 16-bit WAV at GF_STEMS_RATE, to be split into
/// the GF_STEMS_COUNT files [outputs], in windows of [window] samples. NULL
/// when a file cannot be opened.
gf_stems* gf_stems_open(const char* song, const char* const* outputs,
                        int window);

/// How many windows the song takes.
int gf_stems_windows(const gf_stems* stems);

/// Prepares the next window: [mix], as [2][window], and its [spectrogram], as
/// [2][GF_STEMS_BANDS][columns][2]. Returns 0 when the song is over.
int gf_stems_next(gf_stems* stems, float* mix, float* spectrogram);

/// Adds what the network made of that window: [spectrograms], as
/// [GF_STEMS_COUNT][4][GF_STEMS_BANDS][columns], and [waves], as
/// [GF_STEMS_COUNT][2][window]. Returns 0 when the device is full.
int gf_stems_add(gf_stems* stems, const float* spectrograms,
                 const float* waves);

/// Finishes the files and frees everything. Before the end of the song, they
/// are left incomplete, for the caller to delete.
void gf_stems_close(gf_stems* stems);

#ifdef __cplusplus
}
#endif

#endif  // GF_STEMS_H
