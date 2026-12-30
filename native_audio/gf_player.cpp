// gf_player.cpp - See gf_player.h.
#include "gf_player.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

#if defined(__linux__)
#include <sys/resource.h>
#include <sys/syscall.h>
#include <unistd.h>
#endif

#include "gf_opus_track.h"
#include "signalsmith-stretch.h"

#if defined(_WIN32)
#define GF_EXPORT __declspec(dllexport)
#define fseeko _fseeki64
#else
#define GF_EXPORT __attribute__((visibility("default"), used))
#endif

namespace {

/// Frames in a block: what the worker prepares at a time.
constexpr int kBlock = 256;

/// Blocks prepared ahead: about a tenth of a second. A fader is heard after
/// as long, and a read from storage may take that long too.
constexpr int kAhead = 20;

/// Blocks in the ring: those ahead, and as many again so that a jump can be
/// prepared while the old ones are still being played.
constexpr int kRing = 64;

/// Frames over which the sound comes in, goes out or jumps, against clicks.
constexpr int kFade = 256;

/// One block of finished sound, with what goes with it on screen.
struct Block {
    float left[kBlock];
    float right[kBlock];
    /// Song position of its first frame.
    double position;
    float peaks[GF_PLAYER_MAX_TRACKS];
    /// Whether the song is over after it.
    bool isLast;
};

/// A 16-bit WAV, or a packed track (gf_opus_track.h), read a piece at a time.
class Track {
public:
    ~Track() {
        if (m_file != nullptr) fclose(m_file);
        gf_opus_close(m_packed);
    }

    /// Opens [path]. Returns whether it can be played at [rate].
    bool open(const char* path, int rate) {
        m_packed = gf_opus_open(path);
        if (m_packed != nullptr) {
            m_channels = 2;
            m_frames = gf_opus_frames(m_packed);
            return rate == GF_OPUS_RATE;
        }
        m_file = fopen(path, "rb");
        if (m_file == nullptr) return false;
        setvbuf(m_file, nullptr, _IOFBF, 1 << 16);
        return readHeader(rate);
    }

    int64_t frames() const { return m_frames; }

    /// Adds [count] frames from [from] to [left] and [right], at levels that
    /// glide to [gainL] and [gainR]. Returns the loudest sample added. Beyond
    /// either end of the file there is silence.
    float mix(int64_t from, int count, float gainL, float gainR, float* left,
              float* right) {
        const float stepL = (gainL - m_gainL) / static_cast<float>(count);
        const float stepR = (gainR - m_gainR) / static_cast<float>(count);
        const int got = read(from, count);
        float peak = 0;
        float l = m_gainL, r = m_gainR;
        for (int i = 0; i < got; ++i) {
            l += stepL;
            r += stepR;
            const int16_t* frame = &m_samples[static_cast<size_t>(i * m_channels)];
            const float a = static_cast<float>(frame[0]) / 32768.0f * l;
            const float b =
                    static_cast<float>(frame[m_channels - 1]) / 32768.0f * r;
            left[i] += a;
            right[i] += b;
            peak = std::max(peak, std::max(std::fabs(a), std::fabs(b)));
        }
        m_gainL = gainL;
        m_gainR = gainR;
        return peak;
    }

    /// Takes the levels at once: nothing is playing yet.
    void jumpTo(float gainL, float gainR) {
        m_gainL = gainL;
        m_gainR = gainR;
    }

private:
    static uint32_t u32(const unsigned char* p) {
        return static_cast<uint32_t>(p[0]) | static_cast<uint32_t>(p[1]) << 8 |
               static_cast<uint32_t>(p[2]) << 16 |
               static_cast<uint32_t>(p[3]) << 24;
    }

    /// Walks the chunks up to the samples: some files have more than two.
    bool readHeader(int rate) {
        unsigned char head[12];
        if (fread(head, 1, 12, m_file) != 12) return false;
        if (memcmp(head, "RIFF", 4) != 0 || memcmp(head + 8, "WAVE", 4) != 0) {
            return false;
        }
        unsigned char chunk[8];
        while (fread(chunk, 1, 8, m_file) == 8) {
            const uint32_t size = u32(chunk + 4);
            if (memcmp(chunk, "data", 4) == 0) return startAtData(size);
            unsigned char fmt[16];
            uint32_t skip = size + (size & 1u);
            if (memcmp(chunk, "fmt ", 4) == 0) {
                if (size < 16 || fread(fmt, 1, 16, m_file) != 16) return false;
                const int format = fmt[0] | fmt[1] << 8;
                const int bits = fmt[14] | fmt[15] << 8;
                m_channels = fmt[2] | fmt[3] << 8;
                if (format != 1 || bits != 16) return false;
                if (m_channels < 1 || m_channels > 2) return false;
                if (static_cast<int>(u32(fmt + 4)) != rate) return false;
                skip -= 16;
            }
            if (fseeko(m_file, skip, SEEK_CUR) != 0) return false;
        }
        return false;
    }

    /// Notes where the samples are. A size of 0 is a file cut short while it
    /// was written: it plays as far as it goes.
    bool startAtData(uint32_t size) {
        if (m_channels == 0) return false;
        m_data = ftello(m_file);
        fseeko(m_file, 0, SEEK_END);
        const int64_t rest = ftello(m_file) - m_data;
        const int64_t bytes = size == 0 ? rest : std::min<int64_t>(size, rest);
        m_frames = bytes / (2 * m_channels);
        m_next = -1;
        return m_frames > 0;
    }

    /// Reads [count] frames from [from] into m_samples; returns how many
    /// there were. Moves in the file only when they do not follow the last.
    int read(int64_t from, int count) {
        if (from < 0 || from >= m_frames) return 0;
        count = static_cast<int>(std::min<int64_t>(count, m_frames - from));
        m_samples.resize(static_cast<size_t>(count * m_channels));
        if (m_packed != nullptr) {
            return gf_opus_read(m_packed, from, count, m_samples.data());
        }
        const int frameBytes = 2 * m_channels;
        if (from != m_next) fseeko(m_file, m_data + from * frameBytes, SEEK_SET);
        const int got = static_cast<int>(
                fread(m_samples.data(), static_cast<size_t>(frameBytes),
                      static_cast<size_t>(count), m_file));
        m_next = from + got;
        return got;
    }

    gf_opus_track* m_packed = nullptr;
    FILE* m_file = nullptr;
    int m_channels = 0;
    int64_t m_data = 0;
    int64_t m_frames = 0;
    int64_t m_next = -1;
    float m_gainL = 1, m_gainR = 1;
    std::vector<int16_t> m_samples;
};

/// What the control thread wants of the worker, under m_mutex.
struct Wanted {
    float gainL[GF_PLAYER_MAX_TRACKS];
    float gainR[GF_PLAYER_MAX_TRACKS];
    float speed = 1;
    float semitones = 0;
    int64_t loopStart = 0;
    int64_t loopEnd = 0;
    /// Where to go on from, or -1 to go on as it is.
    int64_t jumpTo = -1;
};

class Player {
public:
    int64_t open(const char* const* paths, int count, int rate) {
        close();
        if (count < 1 || count > GF_PLAYER_MAX_TRACKS) return -1;
        std::vector<std::unique_ptr<Track>> tracks;
        int64_t length = 0;
        for (int i = 0; i < count; ++i) {
            auto track = std::make_unique<Track>();
            if (!track->open(paths[i], rate)) return -1;
            length = std::max(length, track->frames());
            tracks.push_back(std::move(track));
        }
        m_tracks = std::move(tracks);
        m_length = length;
        m_stretch.presetDefault(2, static_cast<float>(rate));
        m_isStretching = false;
        m_wanted = Wanted();
        std::fill_n(m_wanted.gainL, GF_PLAYER_MAX_TRACKS, 1.0f);
        std::fill_n(m_wanted.gainR, GF_PLAYER_MAX_TRACKS, 1.0f);
        m_wanted.jumpTo = 0;
        m_heard.store(0);
        m_hasEnded.store(false);
        // No callback reads the ring while m_isOpen is false.
        m_read.store(0);
        m_skipTo.store(0);
        m_write.store(0);
        m_offset = 0;
        m_fadeIn = 0;
        m_runs = true;
        m_isOpen.store(true);
        m_worker = std::thread([this] { work(); });
        return length;
    }

    void close() {
        const bool wasPlaying = m_plays.exchange(false);
        if (!m_worker.joinable()) return;
        // Time for the audio thread to fade out.
        if (wasPlaying) std::this_thread::sleep_for(std::chrono::milliseconds(15));
        m_isOpen.store(false);
        {
            std::lock_guard<std::mutex> lock(m_mutex);
            m_runs = false;
        }
        m_wake.notify_all();
        m_worker.join();
        // Lets a block that started before m_isOpen changed finish.
        while (m_isRendering.load()) {
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
        }
        m_tracks.clear();
        m_length = 0;
    }

    void play() {
        if (!m_isOpen.load()) return;
        if (m_hasEnded.load()) seek(0);
        m_plays.store(true);
    }

    void pause() { m_plays.store(false); }

    void seek(int64_t frame) {
        if (!m_isOpen.load()) return;
        frame = std::min(std::max<int64_t>(frame, 0), m_length);
        m_hasEnded.store(false);
        // Shown at once, and kept until the block that carries it is heard.
        m_isMoving.store(true);
        m_heard.store(static_cast<double>(frame));
        change([&](Wanted& wanted) { wanted.jumpTo = frame; });
    }

    void setTrack(int track, float left, float right) {
        if (track < 0 || track >= GF_PLAYER_MAX_TRACKS) return;
        change([&](Wanted& wanted) {
            wanted.gainL[track] = left;
            wanted.gainR[track] = right;
        });
    }

    void setStretch(float speed, float semitones) {
        change([&](Wanted& wanted) {
            wanted.speed = std::min(std::max(speed, 0.25f), 2.0f);
            wanted.semitones = std::min(std::max(semitones, -12.0f), 12.0f);
        });
    }

    void setLoop(int64_t start, int64_t end) {
        change([&](Wanted& wanted) {
            wanted.loopStart = std::max<int64_t>(start, 0);
            wanted.loopEnd = end;
        });
    }

    bool isPlaying() const { return m_plays.load(); }
    bool hasEnded() const { return m_hasEnded.load(); }
    int64_t position() const { return static_cast<int64_t>(m_heard.load()); }
    void setVolume(float gain) { m_volume.store(gain); }

    float takePeak(int track) {
        if (track < 0 || track >= GF_PLAYER_MAX_TRACKS) return 0;
        return m_peaks[track].exchange(0);
    }

    void render(float* left, float* right, int frames) {
        memset(left, 0, sizeof(float) * static_cast<size_t>(frames));
        memset(right, 0, sizeof(float) * static_cast<size_t>(frames));
        m_isRendering.store(true);
        if (m_isOpen.load()) renderSong(left, right, frames);
        m_isRendering.store(false);
    }

private:
    // ── Control thread ───────────────────────────────────────────────────────

    template <class Change>
    void change(Change&& apply) {
        {
            std::lock_guard<std::mutex> lock(m_mutex);
            apply(m_wanted);
        }
        m_wake.notify_all();
    }

    // ── Worker thread ────────────────────────────────────────────────────────

    void work() {
        hurry();
        Wanted now;
        std::unique_lock<std::mutex> lock(m_mutex);
        while (m_runs) {
            const int64_t target = restartFrom(now);
            const bool isFull = m_write.load() - pendingFrom() >= kAhead;
            if (target < 0 && (isFull || m_isOver)) {
                // The audio thread takes no lock, so it cannot wake this one:
                // a look now and then costs nothing.
                now = m_wanted;
                m_wake.wait_for(lock, std::chrono::milliseconds(10));
                continue;
            }
            now = m_wanted;
            m_wanted.jumpTo = -1;
            lock.unlock();
            if (target >= 0) restart(now, target);
            prepare(now);
            lock.lock();
        }
    }

    /// Where to start over from, given what is wanted now and what [now] was
    /// being done, or -1 when what is prepared still stands.
    int64_t restartFrom(const Wanted& now) const {
        if (m_wanted.jumpTo >= 0) return m_wanted.jumpTo;
        const int64_t heard = static_cast<int64_t>(m_heard.load());
        if (m_wanted.speed != now.speed || m_wanted.semitones != now.semitones) {
            return heard;
        }
        const bool sameLoop = m_wanted.loopStart == now.loopStart &&
                              m_wanted.loopEnd == now.loopEnd;
        if (sameLoop) return -1;
        // The end of a loop is often set as it is heard, when what follows is
        // already prepared: going on would miss the first turn.
        if (isLooping(m_wanted) && m_feed > m_wanted.loopEnd) {
            return heard + kBlock >= m_wanted.loopEnd ? m_wanted.loopStart : heard;
        }
        // And one that is removed may already have gone round.
        return m_feed < heard ? heard : -1;
    }

    /// First block that will still be heard: those before a jump will not.
    int64_t pendingFrom() const {
        return std::max(m_read.load(), m_skipTo.load());
    }

    /// Goes ahead of ordinary threads: a late block is a hole in the song.
    static void hurry() {
#if defined(__linux__)
        setpriority(PRIO_PROCESS, static_cast<id_t>(syscall(SYS_gettid)), -16);
#endif
    }

    /// Goes on from [frame], and has the audio thread drop what was prepared.
    void restart(const Wanted& now, int64_t frame) {
        m_next = static_cast<double>(frame);
        m_feed = frame;
        m_debt = 0;
        m_isOver = false;
        for (size_t i = 0; i < m_tracks.size(); ++i) {
            m_tracks[i]->jumpTo(now.gainL[i], now.gainR[i]);
        }
        m_isStretching = now.speed != 1 || now.semitones != 0;
        if (m_isStretching) {
            m_stretch.setTransposeSemitones(now.semitones,
                                            8000.0f / 48000.0f);
            // Hears what comes next, so that its output starts right there.
            const int ahead = m_stretch.outputSeekLength(now.speed);
            float peaks[GF_PLAYER_MAX_TRACKS];
            feed(now, ahead, peaks);
            float* input[2] = {m_left.data(), m_right.data()};
            m_stretch.outputSeek(input, ahead);
        }
        m_skipTo.store(m_write.load());
        m_isMoving.store(false);
    }

    /// Mixes the next [count] frames of the song into m_left and m_right,
    /// going round the loop.
    void feed(const Wanted& now, int count, float* peaks) {
        m_left.assign(static_cast<size_t>(count), 0);
        m_right.assign(static_cast<size_t>(count), 0);
        std::fill_n(peaks, GF_PLAYER_MAX_TRACKS, 0.0f);
        int done = 0;
        while (done < count) {
            int piece = count - done;
            const bool loops = isLooping(now) && m_feed < now.loopEnd;
            if (loops) {
                piece = static_cast<int>(
                        std::min<int64_t>(piece, now.loopEnd - m_feed));
            }
            for (size_t i = 0; i < m_tracks.size(); ++i) {
                peaks[i] = std::max(
                        peaks[i],
                        m_tracks[i]->mix(m_feed, piece, now.gainL[i],
                                         now.gainR[i], &m_left[done],
                                         &m_right[done]));
            }
            m_feed += piece;
            done += piece;
            if (loops && m_feed >= now.loopEnd) m_feed = now.loopStart;
        }
    }

    static bool isLooping(const Wanted& now) {
        // A loop shorter than a block would only buzz.
        return now.loopEnd - now.loopStart > kBlock;
    }

    /// Prepares one more block.
    void prepare(const Wanted& now) {
        const int64_t index = m_write.load();
        // Never over one the audio thread may still be playing.
        if (index - m_read.load() >= kRing) {
            std::this_thread::sleep_for(std::chrono::milliseconds(2));
            return;
        }
        Block& block = m_ring[index % kRing];
        block.position = m_next;
        if (m_isStretching) {
            // Whole frames only: the remainder is owed to the next block.
            m_debt += static_cast<double>(now.speed) * kBlock;
            const int count = static_cast<int>(m_debt);
            m_debt -= count;
            feed(now, count, block.peaks);
            float* input[2] = {m_left.data(), m_right.data()};
            float* output[2] = {block.left, block.right};
            m_stretch.process(input, count, output, kBlock);
        } else {
            feed(now, kBlock, block.peaks);
            memcpy(block.left, m_left.data(), sizeof(block.left));
            memcpy(block.right, m_right.data(), sizeof(block.right));
        }
        const bool wasInLoop = isLooping(now) && m_next < now.loopEnd;
        m_next += static_cast<double>(now.speed) * kBlock;
        if (wasInLoop && m_next >= now.loopEnd) {
            m_next -= static_cast<double>(now.loopEnd - now.loopStart);
        }
        m_isOver = m_next >= static_cast<double>(m_length);
        block.isLast = m_isOver;
        m_write.store(index + 1);
    }

    // ── Audio thread ─────────────────────────────────────────────────────────

    /// Adds the song to silence, fading at either end of a pause or a jump.
    void renderSong(float* left, float* right, int frames) {
        const float volume = m_volume.load();
        const float step = (volume - m_lastVolume) / static_cast<float>(frames);
        const bool plays = m_plays.load();
        const int64_t skipTo = m_skipTo.load();
        const bool jumps = m_read.load() < skipTo;
        // The old sound goes out while the new one comes in.
        if ((jumps || !plays) && m_isSounding) {
            fadeOut(left, right, std::min(frames, kFade));
        }
        if (jumps) {
            m_read.store(skipTo);
            m_offset = 0;
            m_fadeIn = 0;
        }
        if (!plays) {
            m_isSounding = false;
            m_fadeIn = 0;
        } else {
            copy(left, right, frames);
        }
        float gain = m_lastVolume;
        for (int i = 0; i < frames; ++i) {
            gain += step;
            left[i] *= gain;
            right[i] *= gain;
        }
        m_lastVolume = volume;
    }

    /// Adds the next [count] frames dying away, without moving on.
    void fadeOut(float* left, float* right, int count) {
        int64_t read = m_read.load();
        int offset = m_offset;
        const float from = static_cast<float>(m_fadeIn) / kFade;
        for (int i = 0; i < count && read < m_write.load(); ++i) {
            const Block& block = m_ring[read % kRing];
            const float gain =
                    from * (1.0f - static_cast<float>(i + 1) / count);
            left[i] += block.left[offset] * gain;
            right[i] += block.right[offset] * gain;
            if (++offset == kBlock) {
                offset = 0;
                ++read;
            }
        }
    }

    /// Adds the song itself and moves on.
    void copy(float* left, float* right, int frames) {
        for (int i = 0; i < frames; ++i) {
            const int64_t read = m_read.load(std::memory_order_relaxed);
            if (read >= m_write.load(std::memory_order_acquire)) {
                // The worker is late, or still on its way to a new place.
                m_isSounding = false;
                m_fadeIn = 0;
                return;
            }
            const Block& block = m_ring[read % kRing];
            if (m_offset == 0) show(block);
            if (m_fadeIn < kFade) ++m_fadeIn;
            const float gain = static_cast<float>(m_fadeIn) / kFade;
            left[i] += block.left[m_offset] * gain;
            right[i] += block.right[m_offset] * gain;
            m_isSounding = true;
            if (++m_offset < kBlock) continue;
            m_offset = 0;
            const bool isLast = block.isLast;
            m_read.store(read + 1, std::memory_order_release);
            if (isLast) {
                m_heard.store(static_cast<double>(m_length));
                m_hasEnded.store(true);
                m_plays.store(false);
                m_isSounding = false;
                m_fadeIn = 0;
                return;
            }
        }
    }

    /// Tells the screen about the block now starting.
    void show(const Block& block) {
        // Not over a place asked for since: its block is yet to come.
        if (!m_isMoving.load() && m_read.load() >= m_skipTo.load()) {
            m_heard.store(block.position);
        }
        for (int i = 0; i < GF_PLAYER_MAX_TRACKS; ++i) {
            if (block.peaks[i] > m_peaks[i].load(std::memory_order_relaxed)) {
                m_peaks[i].store(block.peaks[i], std::memory_order_relaxed);
            }
        }
    }

    // The song. Set while no worker runs.
    std::vector<std::unique_ptr<Track>> m_tracks;
    int64_t m_length = 0;

    std::thread m_worker;
    std::mutex m_mutex;
    std::condition_variable m_wake;
    bool m_runs = false;
    Wanted m_wanted;

    // The worker's own.
    signalsmith::stretch::SignalsmithStretch<float> m_stretch;
    bool m_isStretching = false;
    bool m_isOver = false;
    double m_next = 0;    ///< Song position of the next block to prepare.
    int64_t m_feed = 0;   ///< Next frame to read, ahead of m_next if stretching.
    double m_debt = 0;    ///< Fraction of a frame owed to the stretcher.
    std::vector<float> m_left, m_right;

    // Between the two: blocks counted from the start, never going back.
    Block m_ring[kRing] = {};
    std::atomic<int64_t> m_write{0};
    std::atomic<int64_t> m_read{0};
    std::atomic<int64_t> m_skipTo{0};

    std::atomic<bool> m_isOpen{false};
    std::atomic<bool> m_isRendering{false};
    std::atomic<bool> m_plays{false};
    std::atomic<bool> m_isMoving{false};
    std::atomic<bool> m_hasEnded{false};
    std::atomic<double> m_heard{0};
    std::atomic<float> m_volume{1};
    std::atomic<float> m_peaks[GF_PLAYER_MAX_TRACKS] = {};

    // The audio thread's own.
    int m_offset = 0;
    int m_fadeIn = 0;
    bool m_isSounding = false;
    float m_lastVolume = 1;
};

/// The one player. Never destroyed: the audio thread may outlive main().
Player& player() {
    static Player* instance = new Player();
    return *instance;
}

}  // namespace

extern "C" {

GF_EXPORT int64_t gf_player_open(const char* const* paths, int count,
                                 int sample_rate) {
    return player().open(paths, count, sample_rate);
}
GF_EXPORT void gf_player_close(void) { player().close(); }
GF_EXPORT void gf_player_play(void) { player().play(); }
GF_EXPORT void gf_player_pause(void) { player().pause(); }
GF_EXPORT void gf_player_seek(int64_t frame) { player().seek(frame); }
GF_EXPORT int gf_player_is_playing(void) { return player().isPlaying(); }
GF_EXPORT int gf_player_has_ended(void) { return player().hasEnded(); }
GF_EXPORT int64_t gf_player_position(void) { return player().position(); }
GF_EXPORT void gf_player_set_volume(float gain) { player().setVolume(gain); }
GF_EXPORT void gf_player_set_track(int track, float left, float right) {
    player().setTrack(track, left, right);
}
GF_EXPORT float gf_player_take_peak(int track) {
    return player().takePeak(track);
}
GF_EXPORT void gf_player_set_stretch(float speed, float semitones) {
    player().setStretch(speed, semitones);
}
GF_EXPORT void gf_player_set_loop(int64_t start, int64_t end) {
    player().setLoop(start, end);
}
GF_EXPORT void gf_player_render(float* left, float* right, int frames,
                                void* /*unused*/) {
    player().render(left, right, frames);
}

}  // extern "C"
