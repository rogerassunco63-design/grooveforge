#include <jni.h>
#include <fluidsynth.h>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>
#include <atomic>
#include <cstdio>
#include <mutex>
#include <string>
#include <android/log.h>
#include "gf_arranger.h"
#include "gf_fluid_fade.h"
#include "gf_sfz.h"
#include "oboe_stream_android.h"

// ── Per-instrument state ──────────────────────────────────────────────────────
//
// Each loadSoundfont() call creates one instrument: a FluidSynth synth for an
// .sf2, or a sfizz one (gf_sfz.h) for an .sfz. Neither drives audio itself; all
// are registered with the shared AAudio stream in oboe_stream_android.cpp,
// which renders each of them every block and applies the GFPA insert chain
// (WAH, reverb, delay, EQ, compressor, chorus) before handing the mixed audio
// to the device.

/// One loaded instrument: either [synth] or [sfz] is set, never both.
struct Instrument {
    std::atomic<fluid_synth_t*> synth { nullptr };
    std::atomic<gf_sfz*> sfz { nullptr };
    /// Must outlive the synth (FluidSynth documentation).
    fluid_settings_t* settings = nullptr;
    /// The soundfont's id inside its synth, for program_select.
    int soundfont = 0;
    /// Whether the slot is taken, from the start of a load to the end of an
    /// unload. Guarded by [g_slotsMtx].
    bool used = false;
};

/// The ids given to Dart are indexes here, and also slots of the audio bus,
/// where 100 and up belong to other instruments (OBOE_BUS_SLOT_THEREMIN).
/// They are used again once free: a session that changes sounds often would
/// otherwise run into those.
static constexpr int kMaxInstruments = OBOE_BUS_SLOT_THEREMIN;

/// Every instrument, by id. Index 0 is unused. An array of atomics rather than
/// a map: notes look an instrument up while another thread loads one.
static Instrument g_instruments[kMaxInstruments];

/// Guards the taking and giving back of slots. Never taken by notes.
static std::mutex g_slotsMtx;

/// Takes the lowest free id, or returns -1.
static int takeSlot() {
    std::lock_guard<std::mutex> lock(g_slotsMtx);
    for (int id = 1; id < kMaxInstruments; ++id) {
        if (g_instruments[id].used) continue;
        g_instruments[id].used = true;
        return id;
    }
    return -1;
}

/// Gives [id] back.
static void freeSlot(int id) {
    std::lock_guard<std::mutex> lock(g_slotsMtx);
    g_instruments[id].used = false;
}

/// The FluidSynth synth of [id], or null when it is another kind or gone.
static fluid_synth_t* synthOf(int id) {
    return id > 0 && id < kMaxInstruments ? g_instruments[id].synth.load()
                                          : nullptr;
}

/// The SFZ instrument of [id], or null when it is another kind or gone.
static gf_sfz* sfzOf(int id) {
    return id > 0 && id < kMaxInstruments ? g_instruments[id].sfz.load()
                                          : nullptr;
}

// ── Events, whichever engine plays them ──────────────────────────────────────

/// Voices a soundfont may play at once. With 32, a few notes of strings under
/// a pedal took them all, and each new note cut an old one short: a click.
static constexpr int kPolyphony = 256;

/// Voices from which the oldest notes fade, well before [kPolyphony], and when
/// the processor can barely follow.
static constexpr int kFadeFrom = 160;
static constexpr int kFadeFromStrained = 64;

/// Presses a key on instrument [id].
static void noteOn(int id, int channel, int key, int velocity) {
    if (gf_sfz* sfz = sfzOf(id)) {
        gf_sfz_note_on(sfz, key, velocity);
    } else if (auto* synth = synthOf(id)) {
        fluid_synth_noteon(synth, channel, key, velocity);
        gf_fluid_fade_oldest(synth, oboe_stream_is_strained()
                                            ? kFadeFromStrained
                                            : kFadeFrom);
    }
}

/// Releases a key on instrument [id].
static void noteOff(int id, int channel, int key) {
    if (gf_sfz* sfz = sfzOf(id)) gf_sfz_note_off(sfz, key);
    else if (auto* synth = synthOf(id)) fluid_synth_noteoff(synth, channel, key);
}

/// Sends a controller to instrument [id].
static void sendCc(int id, int channel, int controller, int value) {
    if (gf_sfz* sfz = sfzOf(id)) gf_sfz_cc(sfz, controller, value);
    else if (auto* synth = synthOf(id))
        fluid_synth_cc(synth, channel, controller, value);
}

/// Bends instrument [id].
static void bend(int id, int channel, int value) {
    if (gf_sfz* sfz = sfzOf(id)) gf_sfz_pitch_bend(sfz, value);
    else if (auto* synth = synthOf(id))
        fluid_synth_pitch_bend(synth, channel, value);
}

/// Current output gain applied to all synths.  Persisted so that synths loaded
/// after a setGain() call start at the correct level. Defaults to
/// GrooveForge's calibrated reference (fluidSynthGain in audio_engine.dart).
static float g_gain = 1.0f;

/// Longest block an SFZ instrument is asked for at once. The bus may render
/// longer ones, which gf_sfz splits.
static constexpr int kSfzBlock = 1024;

// ── JNI entry points ──────────────────────────────────────────────────────────

/// Whether [path] names an SFZ instrument.
static bool isSfz(const std::string& path) {
    return path.size() > 4 &&
           strcasecmp(path.c_str() + path.size() - 4, ".sfz") == 0;
}

/// Renders an SFZ instrument on the audio bus. [userdata] is its gf_sfz.
static void sfzRenderFn(float* outL, float* outR, int frames, void* userdata) {
    gf_sfz_render(static_cast<gf_sfz*>(userdata), outL, outR, frames);
}

/// Loads the .sfz at [path] into slot [id] at [rate]. Returns whether it plays.
static bool loadSfz(int id, const std::string& path, double rate) {
    gf_sfz* sfz = gf_sfz_open(path.c_str(), rate, kSfzBlock);
    if (sfz == nullptr) return false;
    gf_sfz_set_gain(sfz, g_gain);
    if (!oboe_stream_add_keyboard(sfzRenderFn, sfz, id)) {
        gf_sfz_close(sfz);
        return false;
    }
    g_instruments[id].sfz.store(sfz);
    return true;
}

/// Size from which only the recordings of the presets in use are kept in
/// memory. Below it all of them are, so that changing preset is immediate.
static constexpr off_t kLargeSoundfont = 256LL * 1024 * 1024;

/// The size of the file at [path], or 0.
static off_t fileSize(const std::string& path) {
    struct stat info {};
    return stat(path.c_str(), &info) == 0 ? info.st_size : 0;
}

/// Loads the .sf2 at [path] into slot [id] at [rate], on [bank] and [program].
/// Returns whether it plays.
static bool loadSf2(int id, const std::string& path, double rate, int bank,
                    int program) {
    fluid_settings_t* s = new_fluid_settings();

    // Apply the current gain so this synth starts at the same level as any
    // already-loaded synth.
    fluid_settings_setnum(s, "synth.gain", g_gain);

    // Render at the AAudio stream's actual rate so FluidSynth never resamples
    // and the mixed bus never needs AudioFlinger to resample either.
    fluid_settings_setnum(s, "synth.sample-rate", rate);
    fluid_settings_setint(s, "synth.polyphony", kPolyphony);
    fluid_settings_setint(s, "synth.dynamic-sample-loading",
                          fileSize(path) >= kLargeSoundfont ? 1 : 0);

    // Disable FluidSynth's built-in reverb and chorus — both are applied via
    // the GFPA insert chain at the mixer level, so having them active here
    // would double-process the signal.
    fluid_settings_setint(s, "synth.reverb.active", 0);
    fluid_settings_setint(s, "synth.chorus.active", 0);

    // Create the synth (no audio driver — we drive it via fluid_synth_process).
    fluid_synth_t* synth = new_fluid_synth(s);

    // Definitively disable reverb/chorus at runtime too.  Some FluidSynth
    // builds ignore the settings-only path; the runtime call is authoritative.
    fluid_synth_reverb_on(synth, -1, 0);
    fluid_synth_chorus_on(synth, -1, 0);

    // Load the soundfont and select it on all 16 MIDI channels.
    const int sfId = fluid_synth_sfload(synth, path.c_str(), 0);
    if (sfId == FLUID_FAILED) {
        delete_fluid_synth(synth);
        delete_fluid_settings(s);
        return false;
    }
    for (int i = 0; i < 16; i++) {
        fluid_synth_program_select(synth, i, sfId, bank, program);
    }

    // Register this synth for rendering, under its id so the AAudio callback
    // can route this keyboard's audio through its own GFPA insert chain before
    // summing into the master mix.
    if (!oboe_stream_add_synth(synth, id)) {
        // The bus is full, so this synth would never be rendered: notes sent
        // to it would light the keyboard up and make no sound. Free it and
        // report failure so the Dart side falls back to a synth that plays.
        delete_fluid_synth(synth);
        delete_fluid_settings(s);
        return false;
    }
    g_instruments[id].settings = s;
    g_instruments[id].soundfont = sfId;
    g_instruments[id].synth.store(synth);
    return true;
}

/// Takes instrument [id] off the bus and frees it. No-op when it is gone.
static void unload(int id) {
    if (gf_sfz* sfz = sfzOf(id)) {
        g_instruments[id].sfz.store(nullptr);
        // Blocks until any callback still rendering it is over.
        oboe_stream_remove_source(id);
        gf_sfz_close(sfz);
        freeSlot(id);
    } else if (fluid_synth_t* synth = synthOf(id)) {
        g_instruments[id].synth.store(nullptr);
        oboe_stream_remove_synth(synth);
        delete_fluid_synth(synth);
        delete_fluid_settings(g_instruments[id].settings);
        g_instruments[id].settings = nullptr;
        freeSlot(id);
    }
}

extern "C" JNIEXPORT int JNICALL
Java_com_melihhakanpektas_flutter_1midi_1pro_FlutterMidiProPlugin_loadSoundfont(
        JNIEnv* env, jclass /*clazz*/, jstring path, jint bank, jint program)
{
    const int id = takeSlot();
    if (id == -1) return -1;

    // Start the shared AAudio stream BEFORE creating the synth.
    //
    // The stream is what decides the real render rate: 48000 is a request, and
    // a device whose native rate is 44100 will hand back 44100 instead. Opening
    // first lets us build the synth at exactly the granted rate, so nothing in
    // the chain resamples. Subsequent loads are no-ops (oboe_stream_start
    // returns early once the stream exists) and simply re-read the same rate.
    oboe_stream_start(48000);
    const double streamRate = static_cast<double>(oboe_stream_get_sample_rate());

    const char* chars = env->GetStringUTFChars(path, nullptr);
    const std::string file(chars);
    env->ReleaseStringUTFChars(path, chars);

    const bool plays = isSfz(file) ? loadSfz(id, file, streamRate)
                                   : loadSf2(id, file, streamRate, bank, program);
    if (plays) return id;
    __android_log_print(ANDROID_LOG_ERROR, "FlutterMidiPro",
                        "loadSoundfont: could not play %s", file.c_str());
    freeSlot(id);
    return -1;
}

extern "C" JNIEXPORT void JNICALL
Java_com_melihhakanpektas_flutter_1midi_1pro_FlutterMidiProPlugin_selectInstrument(
        JNIEnv* /*env*/, jclass /*clazz*/, jint sfId, jint channel, jint bank, jint program)
{
    // An .sfz file is a single sound: there is nothing to select.
    fluid_synth_t* synth = synthOf(sfId);
    if (synth == nullptr) return;
    fluid_synth_program_select(synth, channel, g_instruments[sfId].soundfont,
                               bank, program);
}

extern "C" JNIEXPORT void JNICALL
Java_com_melihhakanpektas_flutter_1midi_1pro_FlutterMidiProPlugin_playNote(
        JNIEnv* /*env*/, jclass /*clazz*/, jint channel, jint key, jint velocity, jint sfId)
{
    noteOn(sfId, channel, key, velocity);
}

extern "C" JNIEXPORT void JNICALL
Java_com_melihhakanpektas_flutter_1midi_1pro_FlutterMidiProPlugin_stopNote(
        JNIEnv* /*env*/, jclass /*clazz*/, jint channel, jint key, jint sfId)
{
    noteOff(sfId, channel, key);
}

extern "C" JNIEXPORT void JNICALL
Java_com_melihhakanpektas_flutter_1midi_1pro_FlutterMidiProPlugin_stopAllNotes(
        JNIEnv* /*env*/, jclass /*clazz*/, jint sfId)
{
    if (gf_sfz* sfz = sfzOf(sfId)) gf_sfz_all_off(sfz);
    fluid_synth_t* synth = synthOf(sfId);
    if (synth == nullptr) return;

    // Release sustain and send All Sound Off on every MIDI channel.
    for (int ch = 0; ch < 16; ++ch) {
        fluid_synth_cc(synth, ch, 64, 0);          // Sustain off
        fluid_synth_all_sounds_off(synth, ch);     // Instant cut
    }
}

extern "C" JNIEXPORT void JNICALL
Java_com_melihhakanpektas_flutter_1midi_1pro_FlutterMidiProPlugin_controlChange(
        JNIEnv* /*env*/, jclass /*clazz*/, jint sfId, jint channel, jint controller, jint value)
{
    sendCc(sfId, channel, controller, value);
}

extern "C" JNIEXPORT void JNICALL
Java_com_melihhakanpektas_flutter_1midi_1pro_FlutterMidiProPlugin_pitchBend(
        JNIEnv* /*env*/, jclass /*clazz*/, jint sfId, jint channel, jint value)
{
    bend(sfId, channel, value);
}

extern "C" JNIEXPORT void JNICALL
Java_com_melihhakanpektas_flutter_1midi_1pro_FlutterMidiProPlugin_unloadSoundfont(
        JNIEnv* /*env*/, jclass /*clazz*/, jint sfId)
{
    unload(sfId);
}

extern "C" JNIEXPORT void JNICALL
Java_com_melihhakanpektas_flutter_1midi_1pro_FlutterMidiProPlugin_setGain(
        JNIEnv* /*env*/, jclass /*clazz*/, jdouble gain)
{
    // Persist so future soundfont loads also start at this gain level.
    g_gain = static_cast<float>(gain);

    // Apply gain to every loaded instrument, live. The app sends 0.0-2.0;
    // 1.0 is the calibrated reference.
    for (int id = 1; id < kMaxInstruments; ++id) {
        if (gf_sfz* sfz = sfzOf(id)) gf_sfz_set_gain(sfz, g_gain);
        if (auto* synth = synthOf(id)) fluid_synth_set_gain(synth, g_gain);
    }
}

extern "C" JNIEXPORT void JNICALL
Java_com_melihhakanpektas_flutter_1midi_1pro_FlutterMidiProPlugin_setOutputDevice(
        JNIEnv* /*env*/, jclass /*clazz*/, jint deviceId)
{
    oboe_stream_set_output_device(static_cast<int>(deviceId));
}

/// Releases the shared AAudio output stream without touching the synths.
///
/// Called when the Flutter engine detaches, which is the last point this
/// process reliably gets before it is killed — swiping the app off the recents
/// list lands here.
///
/// Letting the process die with the stream still open is not free. The
/// platform then tears the route down on our behalf, and creating the audio
/// patch for a low-latency (MMAP) playback thread is exactly what trips this
/// vendor's sound-dose lock-order assertion:
///
///     Abort message: 'pre_lock: invalid mutex order
///                     (previous) 18 MelReporter_Mutex> (new) 13 ThreadBase_Mutex'
///       MelReporter::onCreateAudioPatch
///         -> MelReporter::startMelComputationForActivePatch_l
///            -> MmapPlaybackThread::startMelComputation_l
///
/// audioserver aborts, and the *next* launch opens into a restarting audio
/// server: the stream is disconnected within half a second, the fast path is
/// denied on the strike rule, and the session runs at mixer latency. The lag
/// the user then reports is a consequence of how the previous run ended.
///
/// Closing the stream ourselves, while we are still alive, makes the teardown
/// an ordinary close instead of a route change over a live MMAP endpoint.
/// This cannot help a `force-stop`, which SIGKILLs without callbacks — but
/// that is not how anyone leaves an app mid-set.
extern "C" JNIEXPORT void JNICALL
Java_com_melihhakanpektas_flutter_1midi_1pro_FlutterMidiProPlugin_stopOutputStream(
        JNIEnv* /*env*/, jclass /*clazz*/)
{
    oboe_stream_stop();
}

extern "C" JNIEXPORT void JNICALL
Java_com_melihhakanpektas_flutter_1midi_1pro_FlutterMidiProPlugin_dispose(
        JNIEnv* /*env*/, jclass /*clazz*/)
{
    // Stop the shared AAudio stream first so no callbacks fire while we
    // free the synths it was rendering.
    oboe_stream_stop();

    for (int id = 1; id < kMaxInstruments; ++id) unload(id);
}

// ── Direct FFI entry points (latency hot path) ───────────────────────────────
//
// These symbols are plain `extern "C"` — NOT JNI wrappers — so Dart can reach
// them directly via `DynamicLibrary.lookupFunction` without going through the
// Flutter method channel → Kotlin audioExecutor → JNI chain that the
// `Java_com_melihhakanpektas_*` entry points above use.
//
// The method-channel path adds ~1–3ms of serialisation per call (three
// round-trips for a single note-on: pitch bend reset, CC reset, note-on),
// which turns a 3-note chord into a 9–27ms staggered burst on Android. These
// FFI exports let the hot-path MIDI events bypass that entirely and get the
// same ~0.3ms latency we already have on Linux through libaudio_input.so.
//
// Lifecycle (load / unload / soundfont select) still goes through the
// method-channel JNI entry points, which keeps flutter_midi_pro as the single
// owner of every instrument's lifetime; these only look one up and send it an
// event.
//
// Thread safety: these functions are called from the Dart isolate thread,
// while the instruments render on the AAudio audio thread. FluidSynth is
// documented as thread-safe between note events and process calls (the voice
// list is guarded internally), and gf_sfz queues its events. An instrument
// being unloaded is taken out of g_instruments first, then off the bus, which
// waits for the audio thread, and only then freed.
//
// All functions are no-ops when `sfId` names no instrument.

extern "C" __attribute__((visibility("default")))
void gf_native_note_on(int sfId, int channel, int key, int velocity) {
    noteOn(sfId, channel, key, velocity);
}

extern "C" __attribute__((visibility("default")))
void gf_native_note_off(int sfId, int channel, int key) {
    noteOff(sfId, channel, key);
}

extern "C" __attribute__((visibility("default")))
void gf_native_cc(int sfId, int channel, int controller, int value) {
    sendCc(sfId, channel, controller, value);
}

extern "C" __attribute__((visibility("default")))
void gf_native_pitch_bend(int sfId, int channel, int value) {
    bend(sfId, channel, value);
}

// ── Microtonal tuning (MIDI Tuning Standard) ─────────────────────────────────
//
// Android counterpart of `keyboard_set_key_tuning` in native_audio/
// keyboard_synth.c — see the comment block there for what a tuning table is
// and why the Xen module needs one instead of pitch bend.  The only
// difference on this side is that the synth is looked up by soundfont id
// rather than by keyboard slot, matching the note dispatch above.

extern "C" __attribute__((visibility("default")))
void gf_native_set_key_tuning(int sfId, int channel, const double* cents_offsets) {
    if (channel < 0 || channel >= 16 || cents_offsets == nullptr) return;
    // Soundfonts only: an SFZ instrument stays in equal temperament.
    fluid_synth_t* synth = synthOf(sfId);
    if (synth == nullptr) return;

    // Deviations from equal temperament → absolute cents, as the MIDI Tuning
    // Standard expects.
    double pitch[128];
    for (int k = 0; k < 128; ++k) {
        pitch[k] = static_cast<double>(k) * 100.0 + cents_offsets[k];
    }

    char name[32];
    snprintf(name, sizeof(name), "GF Xen ch%d", channel);

    // Bank 0, one tuning program per channel — sixteen independent scales.
    fluid_synth_activate_key_tuning(synth, 0, channel, name, pitch, 1);
    fluid_synth_activate_tuning(synth, channel, 0, channel, 1);
}

extern "C" __attribute__((visibility("default")))
void gf_native_clear_tuning(int sfId, int channel) {
    if (channel < 0 || channel >= 16) return;
    // Soundfonts only: an SFZ instrument stays in equal temperament.
    fluid_synth_t* synth = synthOf(sfId);
    if (synth == nullptr) return;
    fluid_synth_deactivate_tuning(synth, channel, 1);
}

// ── Arranger ─────────────────────────────────────────────────────────────────
//
// native_audio/gf_arranger.c, played by the audio bus on the instruments
// above. Called from the Dart isolate, except for the two callbacks.

/// The arranger, made on first use and kept: the audio thread reads it.
static gf_arranger* g_arranger = nullptr;

/// Presses or releases a key for the arranger. Audio thread.
static void arrangerNote(int id, int channel, int key, int velocity) {
    if (velocity > 0) noteOn(id, channel, key, velocity);
    else noteOff(id, channel, key);
}

/// Plays the arranger's next block. Audio thread.
static void arrangerBlock(int frames, int sampleRate) {
    gf_arranger_process(g_arranger, frames, sampleRate);
}

#define GF_EXPORT extern "C" __attribute__((visibility("default")))

/// Puts the arranger on the bus. Returns 0 when there is no memory for it.
GF_EXPORT int gf_native_arranger_open() {
    if (g_arranger == nullptr) g_arranger = gf_arranger_new(arrangerNote);
    if (g_arranger == nullptr) return 0;
    oboe_stream_set_sequencer(arrangerBlock);
    return 1;
}

/// The arranger that the gf_arranger_* functions take.
GF_EXPORT gf_arranger* gf_native_arranger() { return g_arranger; }
