// gf_song_features.c - See gf_song_features.h.
#include "gf_song_features.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "gf_fft.h"

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

#define MEL_FFT 1024
#define MEL_FFT_BINS (MEL_FFT / 2 + 1)
#define MEL_LOWEST 30.0
#define MEL_HIGHEST 11000.0

#define CQT_HOP 2048
#define CQT_PER_OCTAVE 24
/// The C three octaves below the middle one.
#define CQT_LOWEST 32.70319566257483

/// One row of the constant-Q transform: a tone faded in and out, as long as it
/// takes to tell it from its neighbours. Low ones last over a second.
typedef struct {
    int length;
    float* re;
    float* im;
} tone;

struct gf_features {
    float* song;
    int64_t length;
    gf_fft fft;
    float hann[MEL_FFT];
    float mel[GF_MEL_BANDS][MEL_FFT_BINS];
    tone tones[GF_CQT_BINS];
};

// ─── The song ────────────────────────────────────────────────────────────────

static uint32_t u32(const unsigned char* p) {
    return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 |
           (uint32_t)p[3] << 24;
}

/// Adds the WAV at [path] to the song, which grows to hold it.
static int add_file(gf_features* f, const char* path) {
    FILE* file = fopen(path, "rb");
    if (file == NULL) return 0;
    unsigned char h[44];
    int ok = fread(h, 1, 44, file) == 44 && memcmp(h, "RIFF", 4) == 0 &&
             memcmp(h + 36, "data", 4) == 0 && h[22] == 1 && h[34] == 16 &&
             u32(h + 24) == GF_FEATURES_RATE;
    const int64_t length = ok ? u32(h + 40) / 2 : 0;
    if (length > f->length) {
        float* song = realloc(f->song, (size_t)length * sizeof(float));
        if (song == NULL) {
            fclose(file);
            return 0;
        }
        memset(song + f->length, 0,
               (size_t)(length - f->length) * sizeof(float));
        f->song = song;
        f->length = length;
    }
    int16_t chunk[4096];
    int64_t at = 0;
    while (at < length) {
        const int64_t left = length - at;
        const size_t got = fread(chunk, 2, left < 4096 ? (size_t)left : 4096, file);
        if (got == 0) break;
        for (size_t i = 0; i < got; ++i) {
            f->song[at + (int64_t)i] += (float)chunk[i] / 32768.0f;
        }
        at += (int64_t)got;
    }
    fclose(file);
    return ok && at > 0;
}

/// The sample at [i], silent beyond the ends of [length] samples from [song].
static inline float sample_at(const float* song, int64_t length, int64_t i) {
    return i >= 0 && i < length ? song[i] : 0.0f;
}

/// The same, going back the way it came beyond the ends.
static inline float mirrored(const float* song, int64_t length, int64_t i) {
    if (i < 0) i = -i;
    if (i >= length) i = 2 * (length - 1) - i;
    return sample_at(song, length, i);
}

// ─── Mel ─────────────────────────────────────────────────────────────────────

/// The mel scale of Slaney's toolbox: straight up to 1 kHz, then logarithmic.
static double to_mel(double hz) {
    if (hz < 1000.0) return hz * 3.0 / 200.0;
    return 15.0 + log(hz / 1000.0) * 27.0 / log(6.4);
}

static double from_mel(double mel) {
    if (mel < 15.0) return mel * 200.0 / 3.0;
    return 1000.0 * exp((mel - 15.0) * log(6.4) / 27.0);
}

/// Fills the weights: one triangle for each band, each up to the peaks of its
/// two neighbours.
static void prepare_mel(gf_features* f) {
    const double low = to_mel(MEL_LOWEST), high = to_mel(MEL_HIGHEST);
    double edges[GF_MEL_BANDS + 2];
    for (int i = 0; i < GF_MEL_BANDS + 2; ++i) {
        edges[i] = from_mel(low + (high - low) * i / (GF_MEL_BANDS + 1));
    }
    for (int band = 0; band < GF_MEL_BANDS; ++band) {
        const double left = edges[band], peak = edges[band + 1],
                     right = edges[band + 2];
        for (int bin = 0; bin < MEL_FFT_BINS; ++bin) {
            const double hz = (double)bin * GF_FEATURES_RATE / MEL_FFT;
            const double up = (hz - left) / (peak - left);
            const double down = (right - hz) / (right - peak);
            f->mel[band][bin] = (float)fmax(0.0, fmin(up, down));
        }
    }
    for (int i = 0; i < MEL_FFT; ++i) {
        f->hann[i] = (float)(0.5 - 0.5 * cos(2 * M_PI * i / MEL_FFT));
    }
}

int gf_features_mel_columns(const gf_features* f) {
    return (int)(f->length / GF_MEL_HOP) + 1;
}

void gf_features_mel(gf_features* f, int first, int count, float* out) {
    const int total = gf_features_mel_columns(f);
    float bins[MEL_FFT * 2];
    float loudness[MEL_FFT_BINS];
    const float scale = 1.0f / sqrtf(MEL_FFT);
    for (int c = 0; c < count; ++c) {
        float* column = out + c * GF_MEL_BANDS;
        const int at = first + c;
        if (at < 0 || at >= total) {
            memset(column, 0, GF_MEL_BANDS * sizeof(float));
            continue;
        }
        const int64_t start = (int64_t)at * GF_MEL_HOP - MEL_FFT / 2;
        for (int i = 0; i < MEL_FFT; ++i) {
            bins[i * 2] = mirrored(f->song, f->length, start + i) * f->hann[i];
            bins[i * 2 + 1] = 0.0f;
        }
        gf_fft_execute(&f->fft, bins, 0);
        for (int bin = 0; bin < MEL_FFT_BINS; ++bin) {
            loudness[bin] = hypotf(bins[bin * 2], bins[bin * 2 + 1]) * scale;
        }
        for (int band = 0; band < GF_MEL_BANDS; ++band) {
            float sum = 0.0f;
            for (int bin = 0; bin < MEL_FFT_BINS; ++bin) {
                sum += f->mel[band][bin] * loudness[bin];
            }
            column[band] = log1pf(1000.0f * sum);
        }
    }
}

// ─── Constant Q ──────────────────────────────────────────────────────────────

/// Prepares every tone. Returns 0 when there is not enough memory.
static int prepare_tones(gf_features* f) {
    // How many turns tell a tone from the next, a quarter tone away.
    const double r = pow(2.0, 1.0 / CQT_PER_OCTAVE);
    const double turns = (r * r + 1) / (r * r - 1);
    for (int bin = 0; bin < GF_CQT_BINS; ++bin) {
        const double hz = CQT_LOWEST * pow(2.0, (double)bin / CQT_PER_OCTAVE);
        const double exact = turns * GF_FEATURES_RATE / hz;
        const int length = (int)exact;
        tone* t = &f->tones[bin];
        t->length = length;
        t->re = malloc((size_t)length * sizeof(float));
        t->im = malloc((size_t)length * sizeof(float));
        if (t->re == NULL || t->im == NULL) return 0;
        double sum = 0;
        for (int i = 0; i < length; ++i) {
            sum += 0.5 - 0.5 * cos(2 * M_PI * i / length);
        }
        // Weighed so that a tone counts by its loudness and by the square root
        // of its length, as in librosa.
        const double scale = sqrt(exact) / sum;
        for (int i = 0; i < length; ++i) {
            const double fade = (0.5 - 0.5 * cos(2 * M_PI * i / length)) * scale;
            const double turn = 2 * M_PI * hz * (i - length / 2) / GF_FEATURES_RATE;
            t->re[i] = (float)(fade * cos(turn));
            t->im[i] = (float)(fade * sin(turn));
        }
    }
    return 1;
}

int gf_features_cqt_blocks(const gf_features* f) {
    return (int)((f->length + GF_CQT_BLOCK - 1) / GF_CQT_BLOCK);
}

void gf_features_cqt(gf_features* f, int block, float* out) {
    // Each block is taken by itself, silent on either side, as in training.
    const float* song = f->song + (int64_t)block * GF_CQT_BLOCK;
    int64_t length = f->length - (int64_t)block * GF_CQT_BLOCK;
    if (length > GF_CQT_BLOCK) length = GF_CQT_BLOCK;
    for (int column = 0; column < GF_CQT_COLUMNS; ++column) {
        for (int bin = 0; bin < GF_CQT_BINS; ++bin) {
            const tone* t = &f->tones[bin];
            const int64_t start = (int64_t)column * CQT_HOP - t->length / 2;
            const int64_t from = start < 0 ? -start : 0;
            const int64_t to =
                start + t->length > length ? length - start : t->length;
            float re = 0.0f, im = 0.0f;
            for (int64_t i = from; i < to; ++i) {
                const float x = song[start + i];
                re += x * t->re[i];
                im += x * t->im[i];
            }
            out[column * GF_CQT_BINS + bin] = logf(hypotf(re, im) + 1e-6f);
        }
    }
}

// ─── Both ────────────────────────────────────────────────────────────────────

gf_features* gf_features_open(const char* const* paths, int count) {
    gf_features* f = calloc(1, sizeof(gf_features));
    if (f == NULL) return NULL;
    gf_fft_init(&f->fft, MEL_FFT);
    prepare_mel(f);
    int ok = prepare_tones(f);
    for (int i = 0; ok && i < count; ++i) ok = add_file(f, paths[i]);
    if (ok && f->length >= MEL_FFT) return f;
    gf_features_close(f);
    return NULL;
}

// ─── The bass ───────────────────────────────────────────────────────────────

/// The lowest and highest notes looked for: an E1, the lowest of a bass, and
/// an E flat 3, as low as a pianist's left hand mostly goes.
#define BASS_LOW 28
#define BASS_HIGH 51

/// The note of the first row of the transform, a C1.
#define FIRST_NOTE 24

/// Partials that tell a note from another's, and what each counts.
#define PARTIALS 4

/// The loudest of the row [row] and those beside it: a bass is rarely in tune
/// to the quarter tone.
static float loudest_near(const float* rows, int row) {
    float best = 0;
    for (int i = row - 1; i <= row + 1; ++i) {
        if (i >= 0 && i < GF_CQT_BINS && rows[i] > best) best = rows[i];
    }
    return best;
}

/// How strongly the note [note] sounds in a column of amplitudes.
static float bass_note(const float* rows, int note) {
    /// Rows from a note to its partials: an octave is 24.
    static const int distance[PARTIALS] = {0, 24, 38, 48};
    static const float weight[PARTIALS] = {1.0f, 0.8f, 0.6f, 0.4f};
    const int row = (note - FIRST_NOTE) * 2;
    float sum = 0;
    for (int i = 0; i < PARTIALS; ++i) {
        sum += weight[i] * loudest_near(rows, row + distance[i]);
    }
    // Partials alone are those of a chord above, not of a note down here.
    const float own = loudest_near(rows, row) * 3;
    if (own < sum) sum = own;
    // Between two octaves, the lower.
    return sum * (1 - 0.02f * (float)(note - BASS_LOW));
}

void gf_features_bass(const float* cqt, float* out) {
    float rows[GF_CQT_BINS];
    for (int column = 0; column < GF_CQT_COLUMNS; ++column) {
        for (int i = 0; i < GF_CQT_BINS; ++i) {
            rows[i] = expf(cqt[column * GF_CQT_BINS + i]);
        }
        float* notes = out + column * 12;
        memset(notes, 0, 12 * sizeof(float));
        for (int note = BASS_LOW; note <= BASS_HIGH; ++note) {
            const float strength = bass_note(rows, note);
            if (strength > notes[note % 12]) notes[note % 12] = strength;
        }
    }
}

void gf_features_close(gf_features* f) {
    if (f == NULL) return;
    for (int bin = 0; bin < GF_CQT_BINS; ++bin) {
        free(f->tones[bin].re);
        free(f->tones[bin].im);
    }
    gf_fft_free(&f->fft);
    free(f->song);
    free(f);
}
