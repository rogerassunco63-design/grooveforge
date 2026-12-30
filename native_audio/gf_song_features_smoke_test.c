// gf_song_features_smoke_test.c - Plays one note, an A of 440 Hz for eleven
// seconds, and looks for it where the networks were taught it would be.
//
//   gcc -O2 -ffast-math -Inative_audio native_audio/gf_song_features_smoke_test.c
//       native_audio/gf_song_features.c native_audio/gf_fft.c -lm
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#include "gf_song_features.h"

#define FRAMES (GF_FEATURES_RATE * 11)

/// The row of an A4 in quarter tones above the lowest, a C1.
#define NOTE_ROW 90

static int g_failures = 0;

static void check(int ok, const char* what) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", what);
    if (!ok) ++g_failures;
}

/// Writes a tone of [hertz].
static void write_song(const char* path, double hertz) {
    FILE* file = fopen(path, "wb");
    const uint32_t bytes = FRAMES * 2, riff = bytes + 36, size = 16,
                   rate = GF_FEATURES_RATE, speed = GF_FEATURES_RATE * 2;
    const uint16_t one = 1, two = 2, bits = 16;
    fwrite("RIFF", 1, 4, file); fwrite(&riff, 4, 1, file);
    fwrite("WAVEfmt ", 1, 8, file); fwrite(&size, 4, 1, file);
    fwrite(&one, 2, 1, file); fwrite(&one, 2, 1, file);
    fwrite(&rate, 4, 1, file); fwrite(&speed, 4, 1, file);
    fwrite(&two, 2, 1, file); fwrite(&bits, 2, 1, file);
    fwrite("data", 1, 4, file); fwrite(&bytes, 4, 1, file);
    for (int i = 0; i < FRAMES; ++i) {
        const double turn = 2 * M_PI * hertz * i / GF_FEATURES_RATE;
        const int16_t value = (int16_t)(12000 * sin(turn));
        fwrite(&value, 2, 1, file);
    }
    fclose(file);
}

/// Index of the largest of [count] values.
static int peak(const float* values, int count) {
    int best = 0;
    for (int i = 1; i < count; ++i) {
        if (values[i] > values[best]) best = i;
    }
    return best;
}

int main(void) {
    const char* path = "gf_song_features_test.wav";
    check(gf_features_open(&path, 1) == NULL, "a missing file is refused");
    write_song(path, 440);
    gf_features* song = gf_features_open(&path, 1);
    check(song != NULL, "the song is read");
    if (!song) return 1;

    check(gf_features_cqt_blocks(song) == 2, "eleven seconds are two blocks");
    float* cqt = malloc(sizeof(float) * GF_CQT_COLUMNS * GF_CQT_BINS);
    gf_features_cqt(song, 0, cqt);
    int right = 0;
    for (int i = 10; i < 98; ++i) {
        right += peak(cqt + i * GF_CQT_BINS, GF_CQT_BINS) == NOTE_ROW;
    }
    check(right == 88, "the note is on its row all along");

    const int columns = gf_features_mel_columns(song);
    check(abs(columns - 550) <= 1, "fifty columns a second");
    float mel[3 * GF_MEL_BANDS];
    gf_features_mel(song, -3, 3, mel);
    int silent = 1;
    for (int i = 0; i < 3 * GF_MEL_BANDS; ++i) silent &= fabsf(mel[i]) < 1e-6f;
    check(silent, "nothing before the song");
    gf_features_mel(song, 100, 3, mel);
    check(mel[peak(mel, GF_MEL_BANDS)] > 1, "the note is there");

    // An A of 440 Hz is no bass; two octaves lower it is one.
    write_song(path, 110);
    gf_features* low = gf_features_open(&path, 1);
    gf_features_cqt(low, 0, cqt);
    float* bass = malloc(sizeof(float) * GF_CQT_COLUMNS * 12);
    gf_features_bass(cqt, bass);
    right = 0;
    for (int i = 10; i < 98; ++i) right += peak(bass + i * 12, 12) == 9;
    check(right == 88, "a low A is heard in the bass");
    gf_features_close(low);
    free(bass);

    free(cqt);
    gf_features_close(song);
    remove(path);
    printf(g_failures ? "%d FAILED\n" : "ALL PASS\n", g_failures);
    return g_failures != 0;
}
