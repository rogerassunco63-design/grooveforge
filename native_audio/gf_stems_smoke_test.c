// gf_stems_smoke_test.c - Takes a made-up song apart and puts it back without
// the network, in its place handing each branch back what it was given: what
// comes out must be the song, without a seam where the windows meet.
//
//   gcc -O2 -Inative_audio native_audio/gf_stems_smoke_test.c
//       native_audio/gf_stems.c native_audio/gf_fft.c -lm -lpthread
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "gf_stems.h"

#define WINDOW 171990
#define FRAMES (WINDOW * 2 + 12345)

static int g_failures = 0;

static void check(int ok, const char* what) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", what);
    if (!ok) ++g_failures;
}

/// The song: two notes on the left, another two on the right.
static double sample(int i, int side) {
    const double t = (double)i / GF_STEMS_RATE;
    return side == 0 ? 0.4 * sin(1382.3 * t) + 0.2 * sin(6000 * t)
                     : 0.4 * sin(2073.4 * t) + 0.2 * sin(9000 * t);
}

static void write_song(const char* path) {
    FILE* file = fopen(path, "wb");
    const uint32_t bytes = FRAMES * 4, riff = bytes + 36, size = 16,
                   rate = GF_STEMS_RATE, speed = GF_STEMS_RATE * 4;
    const uint16_t one = 1, two = 2, four = 4, bits = 16;
    fwrite("RIFF", 1, 4, file); fwrite(&riff, 4, 1, file);
    fwrite("WAVEfmt ", 1, 8, file); fwrite(&size, 4, 1, file);
    fwrite(&one, 2, 1, file); fwrite(&two, 2, 1, file);
    fwrite(&rate, 4, 1, file); fwrite(&speed, 4, 1, file);
    fwrite(&four, 2, 1, file); fwrite(&bits, 2, 1, file);
    fwrite("data", 1, 4, file); fwrite(&bytes, 4, 1, file);
    for (int i = 0; i < FRAMES; ++i) {
        for (int side = 0; side < 2; ++side) {
            const int16_t value = (int16_t)lrint(sample(i, side) * 32767);
            fwrite(&value, 2, 1, file);
        }
    }
    fclose(file);
}

/// The largest difference between the file at [path] and the song, away from
/// its two ends, or 9 when the length is wrong.
static double largest_error(const char* path) {
    FILE* file = fopen(path, "rb");
    fseek(file, 0, SEEK_END);
    if (ftell(file) != 44 + FRAMES * 4L) {
        fclose(file);
        return 9;
    }
    fseek(file, 44, SEEK_SET);
    double worst = 0;
    int16_t frame[2];
    for (int i = 0; fread(frame, 4, 1, file) == 1; ++i) {
        if (i < 4096 || i > FRAMES - 4096) continue;
        for (int side = 0; side < 2; ++side) {
            const double error = fabs(frame[side] / 32767.0 - sample(i, side));
            if (error > worst) worst = error;
        }
    }
    fclose(file);
    return worst;
}

int main(void) {
    char names[GF_STEMS_COUNT][32];
    const char* outputs[GF_STEMS_COUNT];
    for (int i = 0; i < GF_STEMS_COUNT; ++i) {
        snprintf(names[i], sizeof(names[i]), "/tmp/gf_stem_%d.wav", i);
        outputs[i] = names[i];
    }
    write_song("/tmp/gf_stems_song.wav");
    gf_stems* stems = gf_stems_open("/tmp/gf_stems_song.wav", outputs, WINDOW);
    check(stems != NULL, "a song opens");

    const int columns = gf_stems_columns(WINDOW);
    const size_t bands = (size_t)GF_STEMS_BANDS * (size_t)columns;
    float* mix = malloc(2 * WINDOW * sizeof(float));
    float* spectrogram = malloc(4 * bands * sizeof(float));
    float* spectrograms = calloc(GF_STEMS_COUNT * 4 * bands, sizeof(float));
    float* waves = calloc(GF_STEMS_COUNT * 2 * WINDOW, sizeof(float));
    int count = 0;
    const int expected = gf_stems_windows(stems);
    while (gf_stems_next(stems, mix, spectrogram)) {
        // The first instrument through the spectrogram, the second as a wave.
        for (size_t side = 0; side < 2; ++side) {
            for (size_t i = 0; i < bands; ++i) {
                const float* z = spectrogram + (side * bands + i) * 2;
                spectrograms[side * 2 * bands + i] = z[0];
                spectrograms[(side * 2 + 1) * bands + i] = z[1];
            }
        }
        memcpy(waves + 2 * WINDOW, mix, 2 * WINDOW * sizeof(float));
        check(gf_stems_add(stems, spectrograms, waves), "a window is added");
        ++count;
    }
    gf_stems_close(stems);
    check(count == expected, "as many windows as announced");
    // Where two windows meet, the reflections beyond their ends are heard a
    // little: some 50 dB under the song.
    check(largest_error(outputs[0]) < 0.004, "a spectrogram becomes the song again");
    check(largest_error(outputs[1]) < 0.0002, "windows join without a seam");
    check(gf_stems_open("/tmp/gf_stems_none.wav", outputs, WINDOW) == NULL,
          "a missing song is refused");
    printf("%s\n", g_failures == 0 ? "PASS" : "FAIL");
    return g_failures == 0 ? 0 : 1;
}
