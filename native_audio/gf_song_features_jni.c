// gf_song_features_jni.c - gf_song_features.h for Kotlin (SongAnalyser.kt).
#include <jni.h>
#include <stdint.h>
#include <stdlib.h>

#include "gf_song_features.h"

/// The features behind [handle].
static gf_features* from(jlong handle) {
    return (gf_features*)(intptr_t)handle;
}

JNIEXPORT jlong JNICALL Java_com_grooveforge_grooveforge_SongAnalyser_open(
    JNIEnv* env, jobject self, jstring song) {
    (void)self;
    const char* path = (*env)->GetStringUTFChars(env, song, NULL);
    gf_features* features = gf_features_open(&path, 1);
    (*env)->ReleaseStringUTFChars(env, song, path);
    return (jlong)(intptr_t)features;
}

JNIEXPORT jint JNICALL Java_com_grooveforge_grooveforge_SongAnalyser_columns(
    JNIEnv* env, jobject self, jlong handle) {
    (void)env;
    (void)self;
    return gf_features_mel_columns(from(handle));
}

JNIEXPORT jint JNICALL Java_com_grooveforge_grooveforge_SongAnalyser_blocks(
    JNIEnv* env, jobject self, jlong handle) {
    (void)env;
    (void)self;
    return gf_features_cqt_blocks(from(handle));
}

/// Fills [out], a direct buffer, with columns [first] to [first] + [count].
JNIEXPORT void JNICALL Java_com_grooveforge_grooveforge_SongAnalyser_mel(
    JNIEnv* env, jobject self, jlong handle, jint first, jint count,
    jobject out) {
    (void)self;
    gf_features_mel(from(handle), first, count,
                    (*env)->GetDirectBufferAddress(env, out));
}

/// Fills [out], a direct buffer, with [block].
JNIEXPORT void JNICALL Java_com_grooveforge_grooveforge_SongAnalyser_constantQ(
    JNIEnv* env, jobject self, jlong handle, jint block, jobject out) {
    (void)self;
    gf_features_cqt(from(handle), block,
                    (*env)->GetDirectBufferAddress(env, out));
}

/// Fills [out] with the bass in [cqt], a block of constantQ; both are direct
/// buffers.
JNIEXPORT void JNICALL Java_com_grooveforge_grooveforge_SongAnalyser_bassOf(
    JNIEnv* env, jobject self, jobject cqt, jobject out) {
    (void)self;
    gf_features_bass((*env)->GetDirectBufferAddress(env, cqt),
                     (*env)->GetDirectBufferAddress(env, out));
}

JNIEXPORT void JNICALL Java_com_grooveforge_grooveforge_SongAnalyser_close(
    JNIEnv* env, jobject self, jlong handle) {
    (void)env;
    (void)self;
    gf_features_close(from(handle));
}
