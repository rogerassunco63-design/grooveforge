// gf_split_jni.cpp - gf_split.h for Kotlin (StemSeparator.kt).
#include <android/asset_manager_jni.h>
#include <jni.h>

#include "gf_split.h"
#include "gf_stems.h"

namespace {

/// Who to tell of the progress.
struct Listener {
    JNIEnv* env;
    jobject self;
    jmethodID onWindow;
};

/// Asks Kotlin whether to go on. An exception there stops everything too.
int report(void* context, int done, int total) {
    const auto* listener = static_cast<Listener*>(context);
    const jboolean goesOn = listener->env->CallBooleanMethod(
        listener->self, listener->onWindow, done, total);
    return goesOn && !listener->env->ExceptionCheck();
}

}  // namespace

/// Splits [song] into [outputs] with the network in the asset [model], which
/// is stored uncompressed: it is read in place. Returns a gf_split_end.
extern "C" JNIEXPORT jint JNICALL
Java_com_grooveforge_grooveforge_StemSeparator_split(
    JNIEnv* env, jobject self, jobject assets, jstring model, jstring song,
    jobjectArray outputs, jint threads) {
    const char* modelName = env->GetStringUTFChars(model, nullptr);
    AAsset* asset = AAssetManager_open(AAssetManager_fromJava(env, assets),
                                       modelName, AASSET_MODE_BUFFER);
    env->ReleaseStringUTFChars(model, modelName);
    if (asset == nullptr) return GF_SPLIT_FAILED;

    jstring names[GF_STEMS_COUNT];
    const char* paths[GF_STEMS_COUNT];
    for (int i = 0; i < GF_STEMS_COUNT; ++i) {
        names[i] = static_cast<jstring>(env->GetObjectArrayElement(outputs, i));
        paths[i] = env->GetStringUTFChars(names[i], nullptr);
    }
    const char* songPath = env->GetStringUTFChars(song, nullptr);
    Listener listener{env, self,
                      env->GetMethodID(env->GetObjectClass(self), "onWindow",
                                       "(II)Z")};
    const gf_split_end end = gf_split_song(
        AAsset_getBuffer(asset), static_cast<size_t>(AAsset_getLength64(asset)),
        songPath, paths, threads, report, &listener);
    env->ReleaseStringUTFChars(song, songPath);
    for (int i = 0; i < GF_STEMS_COUNT; ++i) {
        env->ReleaseStringUTFChars(names[i], paths[i]);
    }
    AAsset_close(asset);
    return end;
}
