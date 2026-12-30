// gf_split.h - Splits a song into its instruments, from file to files.
//
// The network is HTDemucs with six sources (Meta, MIT), run by MNN (Alibaba,
// Apache 2.0) in half precision, which today's phones compute twice as fast;
// tools/stem_model makes its file. gf_stems.h does the sound around it.
#ifndef GF_SPLIT_H
#define GF_SPLIT_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Told how many windows of the song are done; returns 0 to stop there.
typedef int (*gf_split_progress)(void* context, int done, int total);

/// How a separation ended.
typedef enum { GF_SPLIT_DONE, GF_SPLIT_CANCELLED, GF_SPLIT_FAILED } gf_split_end;

/// Splits [song] into the files [outputs], both as in gf_stems_open, with the
/// [size] bytes of the network at [model], on [threads] threads.
gf_split_end gf_split_song(const void* model, size_t size, const char* song,
                           const char* const* outputs, int threads,
                           gf_split_progress progress, void* context);

#ifdef __cplusplus
}
#endif

#endif  // GF_SPLIT_H
