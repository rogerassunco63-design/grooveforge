// gf_stems.c - See gf_stems.h.
#include "gf_stems.h"

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "gf_fft.h"

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

/// Size of the transform behind the spectrogram, twice the bands.
#define FFT_SIZE (GF_STEMS_BANDS * 2)

/// Samples before the window at which its first column starts.
#define LEAD 1536

/// The part of a window that the next one hears again, as one over this: they
/// fade into each other there, as the network is less sure near an end.
#ifndef GF_STEMS_OVERLAP
#define GF_STEMS_OVERLAP 4
#endif

struct gf_stems {
    FILE* song;
    long data;          ///< Where its samples start.
    int64_t length;     ///< In frames.
    FILE* outputs[GF_STEMS_COUNT];

    int window;         ///< Samples in a window.
    int stride;         ///< Samples between the starts of two.
    int columns;
    int64_t start;      ///< First frame of the window under way.
    int64_t written;    ///< Frames written to every output.

    gf_fft fft;
    float hann[FFT_SIZE];
    float bins[FFT_SIZE * 2];   ///< Complex work area.
    int16_t* pcm;               ///< A window of the song, interleaved.
    float* wave;                ///< Two sides with room around them.
    /// What was made so far of each side of each instrument, from [written] on.
    float* made[GF_STEMS_COUNT][2];
};

// ─── Files ───────────────────────────────────────────────────────────────────

static uint32_t u32(const unsigned char* p) {
    return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 |
           (uint32_t)p[3] << 24;
}

static void put32(unsigned char* p, uint32_t value) {
    for (int i = 0; i < 4; ++i) p[i] = (unsigned char)(value >> (8 * i));
}

/// Opens the song and finds its samples. Only what the app's own decoder
/// writes is taken: stereo, 16 bits, at the right rate.
static int open_song(gf_stems* s, const char* path) {
    s->song = fopen(path, "rb");
    if (s->song == NULL) return 0;
    unsigned char h[44];
    if (fread(h, 1, 44, s->song) != 44) return 0;
    if (memcmp(h, "RIFF", 4) != 0 || memcmp(h + 36, "data", 4) != 0) return 0;
    if (h[22] != 2 || h[34] != 16 || u32(h + 24) != GF_STEMS_RATE) return 0;
    s->data = 44;
    s->length = u32(h + 40) / 4;
    return s->length > 0;
}

/// Writes a WAV header for [frames] frames at the start of [file].
static int write_header(FILE* file, int64_t frames) {
    unsigned char h[44] = {0};
    const uint32_t bytes = (uint32_t)(frames * 4);
    memcpy(h, "RIFF", 4);
    put32(h + 4, bytes + 36);
    memcpy(h + 8, "WAVEfmt ", 8);
    put32(h + 16, 16);
    h[20] = 1;   // PCM
    h[22] = 2;   // sides
    put32(h + 24, GF_STEMS_RATE);
    put32(h + 28, GF_STEMS_RATE * 4);
    h[32] = 4;   // bytes a frame
    h[34] = 16;  // bits a sample
    memcpy(h + 36, "data", 4);
    put32(h + 40, bytes);
    if (fseek(file, 0, SEEK_SET) != 0) return 0;
    return fwrite(h, 1, 44, file) == 44;
}

/// Writes the first [count] frames made of every instrument, and moves the
/// rest up.
static int flush(gf_stems* s, int count) {
    for (int stem = 0; stem < GF_STEMS_COUNT; ++stem) {
        for (int i = 0; i < count; ++i) {
            for (int side = 0; side < 2; ++side) {
                const float x = s->made[stem][side][i] * 32767.0f;
                s->pcm[i * 2 + side] =
                    (int16_t)lrintf(fmaxf(-32767.0f, fminf(32767.0f, x)));
            }
        }
        const size_t wanted = (size_t)count;
        if (fwrite(s->pcm, 4, wanted, s->outputs[stem]) != wanted) return 0;
        for (int side = 0; side < 2; ++side) {
            float* made = s->made[stem][side];
            const size_t rest = (size_t)(s->window - count);
            memmove(made, made + count, rest * sizeof(float));
            memset(made + rest, 0, (size_t)count * sizeof(float));
        }
    }
    s->written += count;
    return 1;
}

// ─── Spectrograms ────────────────────────────────────────────────────────────

/// Fills the room on either side of [wave], which starts at its LEAD-th
/// sample, with its mirror image: silence there would sound like an attack.
static void mirror(float* wave, int length, int total) {
    float* first = wave + LEAD;
    for (int i = 1; i <= LEAD; ++i) first[-i] = first[i];
    for (int i = 0; i < total - LEAD - length; ++i) {
        first[length + i] = first[length - 2 - i];
    }
}

/// Computes the spectrogram of both sides of [mix]. Two real signals fit in
/// one complex transform and are told apart by its symmetry.
static void analyse(gf_stems* s, const float* mix, float* out) {
    const int total = s->columns * GF_STEMS_HOP + 2 * LEAD;
    float* sides[2] = {s->wave, s->wave + total};
    for (int side = 0; side < 2; ++side) {
        memcpy(sides[side] + LEAD, mix + side * s->window,
               (size_t)s->window * sizeof(float));
        mirror(sides[side], s->window, total);
    }
    const float scale = 0.5f / sqrtf(FFT_SIZE);
    for (int column = 0; column < s->columns; ++column) {
        const int at = column * GF_STEMS_HOP;
        for (int i = 0; i < FFT_SIZE; ++i) {
            s->bins[i * 2] = sides[0][at + i] * s->hann[i];
            s->bins[i * 2 + 1] = sides[1][at + i] * s->hann[i];
        }
        gf_fft_execute(&s->fft, s->bins, 0);
        for (int band = 0; band < GF_STEMS_BANDS; ++band) {
            const int twin = (FFT_SIZE - band) % FFT_SIZE;
            const float re = s->bins[band * 2], im = s->bins[band * 2 + 1];
            const float re2 = s->bins[twin * 2], im2 = s->bins[twin * 2 + 1];
            float* left = out + (band * s->columns + column) * 2;
            float* right = left + GF_STEMS_BANDS * s->columns * 2;
            left[0] = (re + re2) * scale;
            left[1] = (im - im2) * scale;
            right[0] = (im + im2) * scale;
            right[1] = (re2 - re) * scale;
        }
    }
}

/// Turns the spectrogram of one instrument, [4][bands][columns] with the real
/// and imaginary parts of each side in turn, back into sound in s->wave.
static void synthesise(gf_stems* s, const float* spectrogram) {
    const int total = s->columns * GF_STEMS_HOP + 2 * LEAD;
    const int size = GF_STEMS_BANDS * s->columns;
    memset(s->wave, 0, (size_t)total * 2 * sizeof(float));
    // Four windows overlap everywhere, and their squares add up to 1.5.
    const float scale = sqrtf(FFT_SIZE) / 1.5f;
    for (int column = 0; column < s->columns; ++column) {
        memset(s->bins, 0, sizeof(s->bins));
        for (int band = 0; band < GF_STEMS_BANDS; ++band) {
            const float* z = spectrogram + band * s->columns + column;
            const float lr = z[0], li = z[size];
            const float rr = z[2 * size], ri = z[3 * size];
            // Left plus i times right, and the mirror image that makes each
            // of them real.
            s->bins[band * 2] = lr - ri;
            s->bins[band * 2 + 1] = li + rr;
            if (band == 0) {
                // The lowest band has no imaginary part.
                s->bins[0] = lr;
                s->bins[1] = rr;
                continue;
            }
            const int twin = FFT_SIZE - band;
            s->bins[twin * 2] = lr + ri;
            s->bins[twin * 2 + 1] = rr - li;
        }
        gf_fft_execute(&s->fft, s->bins, 1);
        const int at = column * GF_STEMS_HOP;
        for (int i = 0; i < FFT_SIZE; ++i) {
            const float gain = s->hann[i] * scale;
            s->wave[at + i] += s->bins[i * 2] * gain;
            s->wave[total + at + i] += s->bins[i * 2 + 1] * gain;
        }
    }
}

// ─── The song ────────────────────────────────────────────────────────────────

int gf_stems_columns(int window) {
    return (window + GF_STEMS_HOP - 1) / GF_STEMS_HOP;
}

gf_stems* gf_stems_open(const char* song, const char* const* outputs,
                        int window) {
    gf_stems* s = calloc(1, sizeof(gf_stems));
    if (s == NULL) return NULL;
    s->window = window;
    s->stride = window - window / GF_STEMS_OVERLAP;
    s->columns = gf_stems_columns(window);
    int ok = open_song(s, song) && gf_fft_init(&s->fft, FFT_SIZE);
    for (int i = 0; i < FFT_SIZE; ++i) {
        s->hann[i] = (float)(0.5 - 0.5 * cos(2 * M_PI * i / FFT_SIZE));
    }
    const size_t total = (size_t)(s->columns * GF_STEMS_HOP + 2 * LEAD);
    s->pcm = malloc((size_t)window * 2 * sizeof(int16_t));
    s->wave = malloc(total * 2 * sizeof(float));
    ok = ok && s->pcm != NULL && s->wave != NULL;
    for (int stem = 0; stem < GF_STEMS_COUNT; ++stem) {
        s->outputs[stem] = fopen(outputs[stem], "wb");
        ok = ok && s->outputs[stem] != NULL && write_header(s->outputs[stem], 0);
        for (int side = 0; side < 2; ++side) {
            s->made[stem][side] = calloc((size_t)window, sizeof(float));
            ok = ok && s->made[stem][side] != NULL;
        }
    }
    if (ok) return s;
    gf_stems_close(s);
    return NULL;
}

int gf_stems_windows(const gf_stems* s) {
    const int64_t beyond = s->length - s->window;
    if (beyond <= 0) return 1;
    return 1 + (int)((beyond + s->stride - 1) / s->stride);
}

int gf_stems_next(gf_stems* s, float* mix, float* spectrogram) {
    if (s->written >= s->length) return 0;
    const long at = s->data + (long)(s->start * 4);
    if (fseek(s->song, at, SEEK_SET) != 0) return 0;
    memset(s->pcm, 0, (size_t)s->window * 4);
    // Beyond the end there is silence.
    if (fread(s->pcm, 4, (size_t)s->window, s->song) == 0) return 0;
    for (int i = 0; i < s->window; ++i) {
        mix[i] = (float)s->pcm[i * 2] / 32768.0f;
        mix[s->window + i] = (float)s->pcm[i * 2 + 1] / 32768.0f;
    }
    analyse(s, mix, spectrogram);
    return 1;
}

int gf_stems_add(gf_stems* s, const float* spectrograms, const float* waves) {
    const int total = s->columns * GF_STEMS_HOP + 2 * LEAD;
    const int overlap = s->window - s->stride;
    const int is_first = s->start == 0;
    const int is_last = s->start + s->window >= s->length;
    for (int stem = 0; stem < GF_STEMS_COUNT; ++stem) {
        synthesise(s, spectrograms + (size_t)stem * 4 * GF_STEMS_BANDS *
                                         (size_t)s->columns);
        for (int side = 0; side < 2; ++side) {
            const float* wave = waves + (size_t)(stem * 2 + side) *
                                            (size_t)s->window;
            const float* made = s->wave + side * total + LEAD;
            float* sum = s->made[stem][side];
            for (int i = 0; i < s->window; ++i) {
                // Each window comes in as the one before goes out, except at
                // the two ends of the song.
                float gain = 1.0f;
                const int left = s->window - 1 - i;
                if (!is_first && i < overlap) {
                    gain = ((float)i + 0.5f) / (float)overlap;
                } else if (!is_last && left < overlap) {
                    gain = ((float)left + 0.5f) / (float)overlap;
                }
                sum[i] += (wave[i] + made[i]) * gain;
            }
        }
    }
    int count = s->stride;
    if (is_last) count = (int)(s->length - s->written);
    s->start += s->stride;
    return flush(s, count);
}

void gf_stems_close(gf_stems* s) {
    if (s == NULL) return;
    if (s->song != NULL) fclose(s->song);
    for (int stem = 0; stem < GF_STEMS_COUNT; ++stem) {
        if (s->outputs[stem] != NULL) {
            write_header(s->outputs[stem], s->written);
            fclose(s->outputs[stem]);
        }
        free(s->made[stem][0]);
        free(s->made[stem][1]);
    }
    gf_fft_free(&s->fft);
    free(s->pcm);
    free(s->wave);
    free(s);
}
