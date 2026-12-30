// gf_sfz — see gf_sfz.h.

#include "gf_sfz.h"

#include <sfizz.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <memory>

namespace {

/// What an event asks for.
enum class EventType : uint8_t { noteOn, noteOff, cc, bend, allOff };

/// One event on its way to the audio thread.
struct Event {
    EventType type;
    int16_t a;  ///< Key or controller.
    int16_t b;  ///< Velocity, controller value or bend.
};

/// Events waiting at most. A block lasts a few milliseconds, so this is far
/// more than any player or controller sends in one.
constexpr uint32_t kQueueSize = 1024;  // power of two: indexes wrap by masking

/// Notes that can sound together. A pedalled piano needs more than fingers.
constexpr int kVoices = 128;

constexpr int kVolumeCc = 7;
constexpr int kPanCc = 10;

/// Stands for sfizz's own volume in an event, as [kVolumeCc] means ours.
constexpr int16_t kEngineVolume = -1;

constexpr int kSustainCc = 64;
constexpr int kAllNotesOffCc = 123;
constexpr float kHalfPi = 1.57079633f;

/// How far the level moves toward its target in one block. Jumping there at
/// once would click under a moving fader.
constexpr float kLevelStep = 0.25f;

/// The number stored at [path] in the loaded instrument, or 0.
int countOf(sfizz_synth_t* synth, const char* path) {
    sfizz_value_t value;
    return sfizz_query_instrument(synth, path, &value) ? value.i : 0;
}

}  // namespace

/// The instrument, the queue that feeds it and its output level.
struct gf_sfz {
    sfizz_synth_t* synth = nullptr;
    int maxFrames = 0;

    // The queue has one reader, the audio thread, which never waits. Several
    // threads may write (the MIDI path, the plugin's executor): they take
    // turns through [writing], which the audio thread never touches.
    Event queue[kQueueSize];
    std::atomic<uint32_t> head { 0 };  ///< Next to read.
    std::atomic<uint32_t> tail { 0 };  ///< Next to write.
    std::atomic_flag writing = ATOMIC_FLAG_INIT;

    std::atomic<float> gain { 1.0f };

    // Audio thread only.
    int volume = 100;  ///< General MIDI's level for an untouched channel.
    int pan = 64;
    float levelL = 0.0f;
    float levelR = 0.0f;

    /// Queues an event for the next block. Dropped if the queue is full,
    /// which means nothing is rendering.
    void push(Event event) {
        while (writing.test_and_set(std::memory_order_acquire)) {}
        const uint32_t at = tail.load(std::memory_order_relaxed);
        if (at - head.load(std::memory_order_acquire) < kQueueSize) {
            queue[at & (kQueueSize - 1)] = event;
            tail.store(at + 1, std::memory_order_release);
        }
        writing.clear(std::memory_order_release);
    }

    /// Hands the synth everything queued since the last block.
    void applyEvents() {
        const uint32_t end = tail.load(std::memory_order_acquire);
        uint32_t at = head.load(std::memory_order_relaxed);
        for (; at != end; ++at) apply(queue[at & (kQueueSize - 1)]);
        head.store(at, std::memory_order_release);
    }

    /// Hands the synth one event.
    void apply(const Event& e) {
        switch (e.type) {
        case EventType::noteOn: sfizz_send_note_on(synth, 0, e.a, e.b); break;
        case EventType::noteOff: sfizz_send_note_off(synth, 0, e.a, 0); break;
        case EventType::bend:
            sfizz_send_pitch_wheel(synth, 0, e.b - 8192);
            break;
        case EventType::allOff:
            sfizz_send_cc(synth, 0, kSustainCc, 0);
            sfizz_all_sound_off(synth);
            break;
        case EventType::cc: applyCc(e.a, e.b); break;
        }
    }

    /// Releases every key, each note dying away as it would. sfizz itself
    /// cuts them short, which clicks.
    void releaseAll() {
        for (int key = 0; key < 128; ++key) {
            sfizz_send_note_off(synth, 0, key, 0);
        }
    }

    /// Keeps volume and pan for [applyLevel], passes on the rest.
    void applyCc(int controller, int value) {
        if (controller == kVolumeCc) {
            volume = value;
        } else if (controller == kPanCc) {
            pan = value;
        } else if (controller == kAllNotesOffCc) {
            releaseAll();
        } else if (controller == kEngineVolume) {
            sfizz_send_cc(synth, 0, kVolumeCc, value);
        } else {
            sfizz_send_cc(synth, 0, controller, value);
        }
    }

    /// Applies gain, volume and pan, gliding from the last block's level.
    void applyLevel(float* outL, float* outR, int frames) {
        // Volume follows a square, as in FluidSynth, and pan keeps the same
        // loudness from side to side, with the middle left untouched.
        const float v = static_cast<float>(volume) / 127.0f;
        const float level = gain.load(std::memory_order_relaxed) * v * v;
        const float angle =
            std::clamp((pan - 1) / 126.0f, 0.0f, 1.0f) * kHalfPi;
        const float toL = level * std::cos(angle) * 1.41421356f;
        const float toR = level * std::sin(angle) * 1.41421356f;
        const float endL = levelL + (toL - levelL) * kLevelStep;
        const float endR = levelR + (toR - levelR) * kLevelStep;
        const float stepL = (endL - levelL) / static_cast<float>(frames);
        const float stepR = (endR - levelR) / static_cast<float>(frames);
        for (int i = 0; i < frames; ++i) {
            levelL += stepL;
            levelR += stepR;
            outL[i] *= levelL;
            outR[i] *= levelR;
        }
    }
};

extern "C" gf_sfz* gf_sfz_open(const char* path, double sampleRate,
                               int maxFrames) {
    auto sfz = std::make_unique<gf_sfz>();
    sfz->synth = sfizz_create_synth();
    if (sfz->synth == nullptr) return nullptr;
    sfz->maxFrames = maxFrames;
    sfizz_set_sample_rate(sfz->synth, static_cast<float>(sampleRate));
    sfizz_set_samples_per_block(sfz->synth, maxFrames);
    sfizz_set_num_voices(sfz->synth, kVoices);

    const bool loaded = sfizz_load_file(sfz->synth, path);
    const bool sounds = countOf(sfz->synth, "/num_samples") > 0 ||
                        // Made of plain waves only: no recording to miss.
                        (countOf(sfz->synth, "/num_regions") > 0 &&
                         countOf(sfz->synth, "/num_missing_files") == 0);
    if (!loaded || !sounds) {
        sfizz_free(sfz->synth);
        return nullptr;
    }
    // sfizz has its own channel volume, at 100 of 127 by default. The one kept
    // here replaces it: applied twice, it would make every instrument faint.
    sfz->push({ EventType::cc, kEngineVolume, 127 });
    return sfz.release();
}

extern "C" void gf_sfz_close(gf_sfz* sfz) {
    if (sfz == nullptr) return;
    sfizz_free(sfz->synth);
    delete sfz;
}

extern "C" void gf_sfz_note_on(gf_sfz* sfz, int key, int velocity) {
    if (velocity <= 0) {
        gf_sfz_note_off(sfz, key);
        return;
    }
    sfz->push({ EventType::noteOn, static_cast<int16_t>(key),
                static_cast<int16_t>(velocity) });
}

extern "C" void gf_sfz_note_off(gf_sfz* sfz, int key) {
    sfz->push({ EventType::noteOff, static_cast<int16_t>(key), 0 });
}

extern "C" void gf_sfz_cc(gf_sfz* sfz, int controller, int value) {
    sfz->push({ EventType::cc, static_cast<int16_t>(controller),
                static_cast<int16_t>(value) });
}

extern "C" void gf_sfz_pitch_bend(gf_sfz* sfz, int value) {
    sfz->push({ EventType::bend, 0, static_cast<int16_t>(value) });
}

extern "C" void gf_sfz_all_off(gf_sfz* sfz) {
    sfz->push({ EventType::allOff, 0, 0 });
}

extern "C" void gf_sfz_set_gain(gf_sfz* sfz, float gain) {
    sfz->gain.store(gain, std::memory_order_relaxed);
}

extern "C" void gf_sfz_render(gf_sfz* sfz, float* outL, float* outR,
                              int frames) {
    if (frames <= 0) return;
    sfz->applyEvents();
    // sfizz takes blocks up to the size it was promised.
    for (int done = 0; done < frames;) {
        const int count = std::min(frames - done, sfz->maxFrames);
        float* channels[2] = { outL + done, outR + done };
        sfizz_render_block(sfz->synth, channels, 2, count);
        done += count;
    }
    sfz->applyLevel(outL, outR, frames);
}

extern "C" int gf_sfz_active_voices(gf_sfz* sfz) {
    return sfizz_get_num_active_voices(sfz->synth);
}
