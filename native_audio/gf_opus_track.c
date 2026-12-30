// gf_opus_track.c - See gf_opus_track.h.
//
// The file: MAGIC, then a header, the packets one after the other, and the
// size of each as 16 bits, which gives where it begins. Numbers are
// little-endian, as on every device the app runs on.
#include "gf_opus_track.h"

#include <opus.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/// For Dart, which looks these up by name.
#define GF_EXPORT __attribute__((visibility("default"), used))

#define MAGIC "GFOT0001"

/// Frames in a packet, and most bytes one can take.
#define PACKET 960
#define MAX_BYTES 1500

/// Packets decoded before the one wanted after a jump: each fades into the
/// next.
#define RUN_UP 2

/// A WAV header as this app writes it.
#define WAV_HEADER 44

typedef struct {
    int64_t frames;
    int64_t table;     ///< Where the sizes of the packets begin.
    uint32_t packets;
    uint32_t skip;     ///< Frames that come before the song, from the codec.
} header;

struct gf_opus_track {
    FILE* file;
    OpusDecoder* decoder;
    header head;
    int64_t* starts;           ///< Where each packet begins, and the last ends.
    int64_t ready;             ///< The packet in pcm, or -1.
    int16_t pcm[PACKET * 2];
};

// ─── Writing ────────────────────────────────────────────────────────────────

/// Encodes everything left in [in] to [out], filling [sizes]. Returns whether
/// it could.
static int encode_all(OpusEncoder* encoder, FILE* in, FILE* out,
                      const header* head, uint16_t* sizes) {
    int16_t pcm[PACKET * 2];
    unsigned char bytes[MAX_BYTES];
    for (uint32_t i = 0; i < head->packets; ++i) {
        const size_t got = fread(pcm, 4, PACKET, in);
        // The song ends within a packet, or before the last: silence after it.
        memset(pcm + got * 2, 0, (PACKET - got) * 4);
        const int size = opus_encode(encoder, pcm, PACKET, bytes, MAX_BYTES);
        if (size < 0) return 0;
        if (fwrite(bytes, 1, (size_t)size, out) != (size_t)size) return 0;
        sizes[i] = (uint16_t)size;
    }
    return 1;
}

/// Writes the whole file. The header comes last: one cut short has none.
static int write_track(FILE* in, FILE* out, OpusEncoder* encoder,
                       header* head) {
    uint16_t* sizes = malloc(head->packets * sizeof(uint16_t));
    if (sizes == NULL) return 0;
    const char blank[sizeof(MAGIC) - 1 + sizeof(header)] = {0};
    int ok = fwrite(blank, sizeof(blank), 1, out) == 1 &&
             encode_all(encoder, in, out, head, sizes);
    head->table = ftell(out);
    ok = ok && fwrite(sizes, 2, head->packets, out) == head->packets &&
         fseek(out, 0, SEEK_SET) == 0 &&
         fwrite(MAGIC, sizeof(MAGIC) - 1, 1, out) == 1 &&
         fwrite(head, sizeof(header), 1, out) == 1;
    free(sizes);
    return ok;
}

GF_EXPORT int64_t gf_opus_pack(const char* wav, const char* target, int bitrate) {
    FILE* in = fopen(wav, "rb");
    if (in == NULL) return -1;
    fseek(in, 0, SEEK_END);
    header head = {0};
    head.frames = (ftell(in) - WAV_HEADER) / 4;
    int error = OPUS_OK;
    OpusEncoder* encoder =
        opus_encoder_create(GF_OPUS_RATE, 2, OPUS_APPLICATION_AUDIO, &error);
    FILE* out = fopen(target, "wb");
    int ok = 0;
    if (head.frames > 0 && error == OPUS_OK && out != NULL) {
        fseek(in, WAV_HEADER, SEEK_SET);
        opus_int32 lookahead = 0;
        opus_encoder_ctl(encoder, OPUS_GET_LOOKAHEAD(&lookahead));
        opus_encoder_ctl(encoder, OPUS_SET_BITRATE(bitrate));
        // Each packet on its own, or a jump would be heard for as long as the
        // next ones still count on those skipped.
        opus_encoder_ctl(encoder, OPUS_SET_PREDICTION_DISABLED(1));
        // Beyond this, more work changes nothing one can hear.
        opus_encoder_ctl(encoder, OPUS_SET_COMPLEXITY(6));
        opus_encoder_ctl(encoder, OPUS_SET_SIGNAL(OPUS_SIGNAL_MUSIC));
        head.skip = (uint32_t)lookahead;
        head.packets =
            (uint32_t)((head.frames + lookahead + PACKET - 1) / PACKET);
        ok = write_track(in, out, encoder, &head);
    }
    fclose(in);
    if (out != NULL) ok = fclose(out) == 0 && ok;
    if (encoder != NULL) opus_encoder_destroy(encoder);
    return ok ? head.frames : -1;
}

// ─── Reading ────────────────────────────────────────────────────────────────

/// Reads the table of the packets. Returns whether it is whole.
static int read_table(gf_opus_track* t) {
    const uint32_t count = t->head.packets;
    // Half a day: more is not a track of ours.
    if (count == 0 || count > 2000000) return 0;
    uint16_t* sizes = malloc(count * sizeof(uint16_t));
    t->starts = malloc((count + 1) * sizeof(int64_t));
    const int ok = sizes != NULL && t->starts != NULL &&
                   fseek(t->file, (long)t->head.table, SEEK_SET) == 0 &&
                   fread(sizes, 2, count, t->file) == count;
    if (ok) {
        t->starts[0] = (int64_t)(sizeof(MAGIC) - 1 + sizeof(header));
        for (uint32_t i = 0; i < count; ++i) {
            t->starts[i + 1] = t->starts[i] + sizes[i];
        }
    }
    free(sizes);
    return ok;
}

gf_opus_track* gf_opus_open(const char* path) {
    gf_opus_track* t = calloc(1, sizeof(gf_opus_track));
    if (t == NULL) return NULL;
    t->ready = -1;
    t->file = fopen(path, "rb");
    char magic[sizeof(MAGIC) - 1];
    int error = OPUS_OK;
    const int ok = t->file != NULL &&
                   fread(magic, sizeof(magic), 1, t->file) == 1 &&
                   memcmp(magic, MAGIC, sizeof(magic)) == 0 &&
                   fread(&t->head, sizeof(header), 1, t->file) == 1 &&
                   read_table(t);
    if (ok) t->decoder = opus_decoder_create(GF_OPUS_RATE, 2, &error);
    if (ok && t->decoder != NULL && error == OPUS_OK) return t;
    gf_opus_close(t);
    return NULL;
}

int64_t gf_opus_frames(const gf_opus_track* track) {
    return track->head.frames;
}

/// Decodes the packet [index] into pcm, given the one before was last.
static int decode(gf_opus_track* t, int64_t index) {
    unsigned char bytes[MAX_BYTES];
    const int64_t size = t->starts[index + 1] - t->starts[index];
    if (size > MAX_BYTES) return 0;
    if (fread(bytes, 1, (size_t)size, t->file) != (size_t)size) return 0;
    return opus_decode(t->decoder, bytes, (opus_int32)size, t->pcm, PACKET,
                       0) == PACKET;
}

/// Makes the packet [index] ready. Returns whether it could.
static int make_ready(gf_opus_track* t, int64_t index) {
    if (index == t->ready) return 1;
    int64_t from = t->ready + 1;
    if (t->ready < 0 || index != from) {
        from = index > RUN_UP ? index - RUN_UP : 0;
        opus_decoder_ctl(t->decoder, OPUS_RESET_STATE);
        if (fseek(t->file, (long)t->starts[from], SEEK_SET) != 0) return 0;
    }
    t->ready = -1;
    for (; from <= index; ++from) {
        if (!decode(t, from)) return 0;
    }
    t->ready = index;
    return 1;
}

int gf_opus_read(gf_opus_track* t, int64_t from, int count, int16_t* out) {
    if (from < 0) return 0;
    int done = 0;
    while (done < count && from + done < t->head.frames) {
        const int64_t at = from + done + t->head.skip;
        if (!make_ready(t, at / PACKET)) break;
        const int offset = (int)(at % PACKET);
        int piece = PACKET - offset;
        if (piece > count - done) piece = count - done;
        const int64_t left = t->head.frames - from - done;
        if (piece > left) piece = (int)left;
        memcpy(out + done * 2, t->pcm + offset * 2, (size_t)piece * 4);
        done += piece;
    }
    return done;
}

void gf_opus_close(gf_opus_track* t) {
    if (t == NULL) return;
    if (t->decoder != NULL) opus_decoder_destroy(t->decoder);
    if (t->file != NULL) fclose(t->file);
    free(t->starts);
    free(t);
}

// ─── Back to WAV ────────────────────────────────────────────────────────────

/// Writes the header of a stereo WAV of [frames].
static int write_wav_header(FILE* out, int64_t frames) {
    const uint32_t bytes = (uint32_t)(frames * 4), riff = bytes + 36, size = 16,
                   rate = GF_OPUS_RATE, speed = GF_OPUS_RATE * 4;
    const uint16_t pcm = 1, sides = 2, align = 4, bits = 16;
    unsigned char h[WAV_HEADER];
    memcpy(h, "RIFF", 4);
    memcpy(h + 4, &riff, 4);
    memcpy(h + 8, "WAVEfmt ", 8);
    memcpy(h + 16, &size, 4);
    memcpy(h + 20, &pcm, 2);
    memcpy(h + 22, &sides, 2);
    memcpy(h + 24, &rate, 4);
    memcpy(h + 28, &speed, 4);
    memcpy(h + 32, &align, 2);
    memcpy(h + 34, &bits, 2);
    memcpy(h + 36, "data", 4);
    memcpy(h + 40, &bytes, 4);
    return fwrite(h, sizeof(h), 1, out) == 1;
}

GF_EXPORT int64_t gf_opus_unpack(const char* source, const char* wav) {
    gf_opus_track* t = gf_opus_open(source);
    if (t == NULL) return -1;
    FILE* out = fopen(wav, "wb");
    int ok = out != NULL && write_wav_header(out, t->head.frames);
    int16_t pcm[PACKET * 2];
    int64_t done = 0;
    while (ok && done < t->head.frames) {
        const int got = gf_opus_read(t, done, PACKET, pcm);
        ok = got > 0 && fwrite(pcm, 4, (size_t)got, out) == (size_t)got;
        done += got;
    }
    if (out != NULL) ok = fclose(out) == 0 && ok;
    gf_opus_close(t);
    return ok ? done : -1;
}
