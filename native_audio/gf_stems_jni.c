// gf_stems_jni.c - gf_stems.h for Kotlin (StemSeparator.kt).
//
// The windows are tens of megabytes: they stay in native memory, which the
// network reads and writes through direct buffers, instead of filling the
// small heap Android gives an app.
#include <jni.h>
#include <stdint.h>
#include <stdlib.h>

#include "gf_stems.h"

/// A song being split, with the four blocks of samples the network works on.
typedef struct {
    gf_stems* stems;
    float* blocks[4];
    int64_t sizes[4];   ///< In floats.
} job;

static void free_job(job* j) {
    gf_stems_close(j->stems);
    for (int i = 0; i < 4; ++i) free(j->blocks[i]);
    free(j);
}

/// Sets the size of every block for a [window], and takes the memory. Returns
/// 0 when there is not enough.
static int take_blocks(job* j, int window) {
    const int64_t bands = (int64_t)GF_STEMS_BANDS * gf_stems_columns(window);
    j->sizes[0] = 2 * (int64_t)window;
    j->sizes[1] = 2 * bands * 2;
    j->sizes[2] = GF_STEMS_COUNT * 4 * bands;
    j->sizes[3] = GF_STEMS_COUNT * 2 * (int64_t)window;
    for (int i = 0; i < 4; ++i) {
        j->blocks[i] = malloc((size_t)j->sizes[i] * sizeof(float));
        if (j->blocks[i] == NULL) return 0;
    }
    return 1;
}

JNIEXPORT jlong JNICALL Java_com_grooveforge_grooveforge_StemSeparator_open(
    JNIEnv* env, jobject self, jstring song, jobjectArray outputs,
    jint window) {
    (void)self;
    job* j = calloc(1, sizeof(job));
    if (j == NULL) return 0;
    jstring names[GF_STEMS_COUNT];
    const char* paths[GF_STEMS_COUNT];
    for (int i = 0; i < GF_STEMS_COUNT; ++i) {
        names[i] = (jstring)(*env)->GetObjectArrayElement(env, outputs, i);
        paths[i] = (*env)->GetStringUTFChars(env, names[i], NULL);
    }
    const char* path = (*env)->GetStringUTFChars(env, song, NULL);
    j->stems = gf_stems_open(path, paths, window);
    (*env)->ReleaseStringUTFChars(env, song, path);
    for (int i = 0; i < GF_STEMS_COUNT; ++i) {
        (*env)->ReleaseStringUTFChars(env, names[i], paths[i]);
    }
    if (j->stems != NULL && take_blocks(j, window)) return (jlong)(intptr_t)j;
    free_job(j);
    return 0;
}

/// Block [index]: the wave and spectrogram going in, then those coming out.
JNIEXPORT jobject JNICALL Java_com_grooveforge_grooveforge_StemSeparator_block(
    JNIEnv* env, jobject self, jlong handle, jint index) {
    (void)self;
    job* j = (job*)(intptr_t)handle;
    return (*env)->NewDirectByteBuffer(
        env, j->blocks[index], j->sizes[index] * (jlong)sizeof(float));
}

JNIEXPORT jint JNICALL Java_com_grooveforge_grooveforge_StemSeparator_windows(
    JNIEnv* env, jobject self, jlong handle) {
    (void)env;
    (void)self;
    return gf_stems_windows(((job*)(intptr_t)handle)->stems);
}

JNIEXPORT jboolean JNICALL Java_com_grooveforge_grooveforge_StemSeparator_next(
    JNIEnv* env, jobject self, jlong handle) {
    (void)env;
    (void)self;
    job* j = (job*)(intptr_t)handle;
    return gf_stems_next(j->stems, j->blocks[0], j->blocks[1]) != 0;
}

JNIEXPORT jboolean JNICALL Java_com_grooveforge_grooveforge_StemSeparator_add(
    JNIEnv* env, jobject self, jlong handle) {
    (void)env;
    (void)self;
    job* j = (job*)(intptr_t)handle;
    return gf_stems_add(j->stems, j->blocks[2], j->blocks[3]) != 0;
}

JNIEXPORT void JNICALL Java_com_grooveforge_grooveforge_StemSeparator_close(
    JNIEnv* env, jobject self, jlong handle) {
    (void)env;
    (void)self;
    free_job((job*)(intptr_t)handle);
}
