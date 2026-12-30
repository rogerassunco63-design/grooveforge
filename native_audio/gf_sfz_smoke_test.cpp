// Plays a small SFZ instrument written here, at the pace of real time, and
// measures what comes out: notes that outlast the part kept in memory, release,
// pedal, volume, pan, bend, paths written on Windows, and files that cannot play.

#include "gf_sfz.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <string>
#include <thread>
#include <vector>

namespace fs = std::filesystem;

static constexpr int kRate = 48000;
static constexpr int kBlock = 192;  // 4 ms, a phone's burst
static int g_failures = 0;

/// Reports [name], and remembers a failure for the exit code.
static void check(bool ok, const char* name) {
    std::printf("%s %s\n", ok ? "ok  " : "FAIL", name);
    if (!ok) ++g_failures;
}

/// Writes [seconds] of a stereo sine at [hz] as a 16-bit WAV.
static void writeSine(const fs::path& path, double hz, int seconds) {
    const uint32_t frames = kRate * seconds, bytes = frames * 4;
    std::ofstream out(path, std::ios::binary);
    auto u32 = [&](uint32_t v) { out.write(reinterpret_cast<char*>(&v), 4); };
    auto u16 = [&](uint16_t v) { out.write(reinterpret_cast<char*>(&v), 2); };
    out << "RIFF"; u32(36 + bytes); out << "WAVEfmt "; u32(16);
    u16(1); u16(2); u32(kRate); u32(kRate * 4); u16(4); u16(16);
    out << "data"; u32(bytes);
    for (uint32_t i = 0; i < frames; ++i) {
        const auto s = static_cast<int16_t>(
            16000 * std::sin(2 * M_PI * hz * i / kRate));
        u16(static_cast<uint16_t>(s)); u16(static_cast<uint16_t>(s));
    }
}

/// What a stretch of audio measured.
struct Measure { double left, right, quietest; int crossings; };

/// Renders [seconds] at the pace of real time, so that reading from storage has
/// the time it has on a phone and no more.
static Measure play(gf_sfz* sfz, double seconds) {
    std::vector<float> l(kBlock), r(kBlock);
    double sumL = 0, sumR = 0, quietest = 1e9;
    int crossings = 0, blocks = static_cast<int>(seconds * kRate / kBlock);
    float last = 0;
    auto next = std::chrono::steady_clock::now();
    for (int b = 0; b < blocks; ++b) {
        gf_sfz_render(sfz, l.data(), r.data(), kBlock);
        double block = 0;
        for (int i = 0; i < kBlock; ++i) {
            block += l[i] * l[i];
            sumR += r[i] * r[i];
            if (last < 0 && l[i] >= 0) ++crossings;
            last = l[i];
        }
        sumL += block;
        quietest = std::min(quietest, std::sqrt(block / kBlock));
        next += std::chrono::microseconds(1000000LL * kBlock / kRate);
        std::this_thread::sleep_until(next);
    }
    const double n = static_cast<double>(blocks) * kBlock;
    return { std::sqrt(sumL / n), std::sqrt(sumR / n), quietest, crossings };
}

int main() {
    const fs::path dir = fs::temp_directory_path() / "gf_sfz_smoke_test";
    fs::remove_all(dir);
    fs::create_directories(dir / "Samples");
    // 500 Hz: a whole number of cycles per block, so each has the same level.
    writeSine(dir / "Samples" / "Tone A.wav", 500, 6);
    std::ofstream(dir / "piano.sfz")
        << "<control> default_path=samples\\\n"
        << "<group> ampeg_release=0.05 amp_veltrack=0 bend_up=1200\n"
        << "<region> sample=tone a.WAV lokey=0 hikey=127 pitch_keycenter=60\n";
    std::ofstream(dir / "lost.sfz") << "<region> sample=nothing.wav\n";

    check(gf_sfz_open((dir / "absent.sfz").c_str(), kRate, 4096) == nullptr,
          "a file that is not there is refused");
    check(gf_sfz_open((dir / "lost.sfz").c_str(), kRate, 4096) == nullptr,
          "an instrument without its recordings is refused");

    gf_sfz* sfz = gf_sfz_open((dir / "piano.sfz").c_str(), kRate, 4096);
    check(sfz != nullptr, "a Windows path in another case is found");
    if (sfz == nullptr) return 1;

    gf_sfz_note_on(sfz, 60, 100);
    play(sfz, 0.2);
    // Only the first 170 ms are in memory: the rest comes from storage.
    Measure held = play(sfz, 4.0);
    std::printf("     level %.3f, quietest block %.3f\n", held.left, held.quietest);
    check(held.left > 0.1 && held.quietest > held.left * 0.9,
          "a held note has no gap");
    check(std::abs(held.crossings - 2000) < 5, "it plays in tune");

    gf_sfz_note_off(sfz, 60);
    play(sfz, 0.4);
    check(play(sfz, 0.1).left < 1e-4, "it stops when released");

    gf_sfz_cc(sfz, 64, 127);
    gf_sfz_note_on(sfz, 60, 100);
    play(sfz, 0.1);
    gf_sfz_note_off(sfz, 60);
    play(sfz, 0.3);
    check(play(sfz, 0.1).left > 0.1, "the pedal holds it");
    gf_sfz_cc(sfz, 64, 0);
    play(sfz, 0.4);
    check(play(sfz, 0.1).left < 1e-4, "and lets it go");

    gf_sfz_note_on(sfz, 60, 100);
    play(sfz, 0.1);
    gf_sfz_cc(sfz, 123, 0);
    play(sfz, 0.4);
    check(play(sfz, 0.1).left < 1e-4, "all notes off releases a held key");

    gf_sfz_note_on(sfz, 60, 100);
    gf_sfz_cc(sfz, 7, 50);
    play(sfz, 0.3);
    const double ratio = play(sfz, 0.1).left / held.left;
    check(std::abs(ratio - 0.25) < 0.02, "half the volume is a quarter as loud");
    gf_sfz_cc(sfz, 7, 100);
    gf_sfz_cc(sfz, 10, 0);
    play(sfz, 0.3);
    Measure left = play(sfz, 0.1);
    check(left.left > 0.1 && left.right < 1e-3, "pan sends it to one side");
    gf_sfz_cc(sfz, 10, 64);
    gf_sfz_pitch_bend(sfz, 16383);
    play(sfz, 0.3);
    check(std::abs(play(sfz, 1.0).crossings - 1000) < 5, "the wheel bends it");
    gf_sfz_pitch_bend(sfz, 8192);
    gf_sfz_all_off(sfz);
    play(sfz, 0.1);
    check(play(sfz, 0.1).left < 1e-4, "everything stops at once");

    // Two threads send while the audio runs, as a controller and a button do.
    std::atomic<bool> done { false };
    auto hammer = [&](int base) {
        for (int i = 0; !done; ++i) {
            gf_sfz_note_on(sfz, base + i % 12, 90);
            std::this_thread::sleep_for(std::chrono::milliseconds(3));
            gf_sfz_note_off(sfz, base + i % 12);
        }
    };
    std::thread a(hammer, 40), b(hammer, 70);
    play(sfz, 2.0);
    done = true;
    a.join();
    b.join();
    play(sfz, 0.5);
    check(gf_sfz_active_voices(sfz) == 0, "no note is left hanging");

    // The cost of a full piano: every voice busy.
    for (int k = 30; k < 94; ++k) gf_sfz_note_on(sfz, k, 90);
    play(sfz, 0.1);
    std::vector<float> l(kBlock), r(kBlock);
    const auto start = std::chrono::steady_clock::now();
    for (int i = 0; i < 250; ++i) gf_sfz_render(sfz, l.data(), r.data(), kBlock);
    const double ms = std::chrono::duration<double, std::milli>(
        std::chrono::steady_clock::now() - start).count();
    std::printf("     %d voices take %.1f%% of one core\n",
                gf_sfz_active_voices(sfz), ms / 10.0);
    check(ms < 500, "64 notes cost less than half of real time");

    gf_sfz_close(sfz);
    fs::remove_all(dir);
    return g_failures == 0 ? 0 : 1;
}
