// gf_player_smoke_test.cpp - Plays made-up songs and listens to them: that
// tracks stay together to the sample, that a jump lands where asked, and that
// tempo and pitch change one without the other.
//
// Built from native_audio/gf_player*.cpp, with native_audio and
// native_audio/third_party/signalsmith on the include path.
#include <chrono>
#include <cmath>
#include <cstdio>
#include <functional>
#include <string>
#include <thread>
#include <vector>

#include "gf_opus_track.h"
#include "gf_player.h"

namespace {

constexpr int kRate = 48000;
constexpr int kBurst = 96;
int g_failures = 0;

void check(bool ok, const char* what) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", what);
    if (!ok) ++g_failures;
}

/// Writes [frames] of [sample] as a stereo WAV and returns its path.
std::string writeSong(const char* name, int frames,
                      const std::function<double(int)>& sample) {
    const std::string path = std::string("/tmp/gf_player_") + name + ".wav";
    FILE* file = fopen(path.c_str(), "wb");
    const uint32_t bytes = static_cast<uint32_t>(frames) * 4;
    const uint32_t riff = bytes + 36, sixteen = 16, rate = kRate,
                   perSecond = kRate * 4;
    const uint16_t pcm = 1, channels = 2, align = 4, bits = 16;
    fwrite("RIFF", 1, 4, file); fwrite(&riff, 4, 1, file);
    fwrite("WAVEfmt ", 1, 8, file); fwrite(&sixteen, 4, 1, file);
    fwrite(&pcm, 2, 1, file); fwrite(&channels, 2, 1, file);
    fwrite(&rate, 4, 1, file); fwrite(&perSecond, 4, 1, file);
    fwrite(&align, 2, 1, file); fwrite(&bits, 2, 1, file);
    fwrite("data", 1, 4, file); fwrite(&bytes, 4, 1, file);
    for (int i = 0; i < frames; ++i) {
        const int16_t value = static_cast<int16_t>(lrint(sample(i) * 32767));
        const int16_t frame[2] = {value, value};
        fwrite(frame, 2, 2, file);
    }
    fclose(file);
    return path;
}

/// Opens [paths] as one song.
int64_t open(const std::vector<std::string>& paths) {
    std::vector<const char*> names;
    for (const auto& path : paths) names.push_back(path.c_str());
    return gf_player_open(names.data(), static_cast<int>(names.size()), kRate);
}

/// Lets the worker catch up: the test renders faster than real time.
void settle() { std::this_thread::sleep_for(std::chrono::milliseconds(30)); }

/// Listens to [frames] of the left side.
std::vector<float> listen(int frames) {
    std::vector<float> heard;
    float left[kBurst], right[kBurst];
    while (static_cast<int>(heard.size()) < frames) {
        if (heard.size() / kBurst % 20 == 0) settle();
        gf_player_render(left, right, kBurst, nullptr);
        heard.insert(heard.end(), left, left + kBurst);
    }
    return heard;
}

float loudest(const std::vector<float>& sound, size_t from = 0) {
    float peak = 0;
    for (size_t i = from; i < sound.size(); ++i) {
        peak = std::fmax(peak, std::fabs(sound[i]));
    }
    return peak;
}

/// The pitch of a plain tone, from how often it crosses zero.
double pitchOf(const std::vector<float>& sound, size_t from) {
    int crossings = 0;
    for (size_t i = from + 1; i < sound.size(); ++i) {
        if (sound[i - 1] < 0 && sound[i] >= 0) ++crossings;
    }
    return crossings * static_cast<double>(kRate) /
           static_cast<double>(sound.size() - from);
}

double tone(int i, double hz) {
    return 0.5 * std::sin(2 * M_PI * hz * i / kRate);
}

/// Something with beats and several notes, like music.
double music(int i) {
    const double beat = std::exp(-(i % 24000) / 3000.0);
    return beat * (tone(i, 220) + tone(i, 277.18) + tone(i, 1318.5)) * 0.6;
}

/// The song tells where it is: a slow ramp, one step per frame.
double ramp(int i) { return (i % 30000) / 32767.0; }

void testPlayback() {
    const int length = 3 * 30000;
    check(open({writeSong("ramp", length, ramp)}) == length, "length is known");
    settle();
    check(loudest(listen(960)) == 0, "silent until played");
    gf_player_play();
    const auto heard = listen(9600);
    bool exact = true;
    for (size_t i = 300; i < heard.size(); ++i) {
        exact &= std::fabs(heard[i] * 32768 - static_cast<float>(i)) < 0.01f;
    }
    check(exact, "plays the file as it is, sample for sample");

    gf_player_seek(50000);
    check(gf_player_position() == 50000, "a jump shows at once");
    settle();
    const auto after = listen(4800);
    // 50000 is 20000 into the second ramp.
    check(std::fabs(after[1000] * 32768 - 21000) < 0.01f,
          "a jump lands on the exact frame");
    check(std::llabs(gf_player_position() - 54800) < 600,
          "the position follows");

    gf_player_pause();
    listen(960);
    const int64_t paused = gf_player_position();
    check(loudest(listen(960)) == 0 && !gf_player_is_playing(), "pauses");
    gf_player_play();
    listen(960);
    check(gf_player_position() >= paused &&
                  gf_player_position() < paused + 1500,
          "resumes from the same place");

    gf_player_seek(length - 5000);
    settle();
    listen(9600);
    check(gf_player_has_ended() && !gf_player_is_playing() &&
                  gf_player_position() == length,
          "stops at the end");
    gf_player_play();
    settle();
    listen(2400);
    check(gf_player_position() < 3000 && gf_player_is_playing(),
          "played again, it starts over");
}

/// Two tracks that cancel out: any drift between them would be heard.
void testTogether() {
    const int length = 10 * kRate;
    open({writeSong("a", length, music),
          writeSong("b", length, [](int i) { return -music(i); })});
    gf_player_play();
    settle();
    float worst = loudest(listen(kRate));
    gf_player_seek(123457);
    settle();
    worst = std::fmax(worst, loudest(listen(kRate)));
    gf_player_set_loop(200000, 211111);
    gf_player_seek(199000);
    settle();
    worst = std::fmax(worst, loudest(listen(kRate)));
    check(worst < 1e-4f, "tracks stay together through jumps and loops");
    gf_player_set_stretch(0.8f, 3);
    settle();
    worst = loudest(listen(kRate));
    check(worst < 1e-3f, "and with another tempo and key");
    gf_player_set_stretch(1, 0);
    gf_player_set_loop(0, 0);

    gf_player_take_peak(0);
    gf_player_set_track(1, 0, 0);
    settle();
    const auto alone = listen(kRate);
    check(loudest(alone, 12000) > 0.2f, "one of them muted, the other is heard");
    check(gf_player_take_peak(0) > 0.2f && gf_player_take_peak(0) == 0,
          "its meter moves");
}

void testLoop() {
    open({writeSong("ramp", 3 * 30000, ramp)});
    gf_player_set_loop(1000, 6000);
    gf_player_play();
    settle();
    const auto heard = listen(24000);
    bool exact = true;
    for (size_t i = 300; i < heard.size(); ++i) {
        const int at = i < 6000 ? static_cast<int>(i)
                                : 1000 + static_cast<int>(i - 6000) % 5000;
        exact &= std::fabs(heard[i] * 32768 - static_cast<float>(at)) < 0.01f;
    }
    check(exact, "a loop goes round without a gap");
    const int64_t at = gf_player_position();
    check(at >= 1000 && at < 6000, "and the position stays inside");

    // Set from the stage: the end of the loop is where the song is now.
    gf_player_set_loop(0, 0);
    gf_player_seek(10000);
    settle();
    listen(9600);
    gf_player_set_loop(12000, gf_player_position());
    settle();
    listen(480);
    const int64_t back = gf_player_position();
    check(back >= 12000 && back < 13500, "a loop closed now turns at once");
}

void testStretch() {
    open({writeSong("tone", 20 * kRate, [](int i) { return tone(i, 440); })});
    gf_player_set_stretch(0.5f, 0);
    gf_player_play();
    settle();
    auto heard = listen(2 * kRate);
    check(std::fabs(pitchOf(heard, 24000) - 440) < 4, "half speed, same pitch");
    check(std::llabs(gf_player_position() - kRate) < 1500, "at half the speed");
    gf_player_set_stretch(1, 12);
    settle();
    heard = listen(2 * kRate);
    check(std::fabs(pitchOf(heard, 24000) - 880) < 8, "an octave up");
    check(std::llabs(gf_player_position() - 3 * kRate) < 3000,
          "at the same speed");

    // Where the song is when stretched: silence, then a tone at one second.
    open({writeSong("late", 4 * kRate,
                    [](int i) { return i < kRate ? 0 : tone(i, 440); })});
    gf_player_set_stretch(0.5f, 0);
    gf_player_play();
    settle();
    heard = listen(3 * kRate);
    size_t start = 0;
    while (start < heard.size() && std::fabs(heard[start]) < 0.1f) ++start;
    check(std::fabs(static_cast<double>(start) - 2 * kRate) < 0.05 * kRate,
          "slowed down, a note comes when the position says");
}

/// The same song packed, against itself upside down.
void testPacked() {
    const int length = 10 * kRate + 123;
    const auto upsideDown =
            writeSong("b", length, [](int i) { return -music(i); });
    const std::string packed = "/tmp/gf_player_a.gfo";
    check(gf_opus_pack(writeSong("a", length, music).c_str(), packed.c_str(),
                       128000) == length,
          "a track is packed whole");
    FILE* file = fopen(packed.c_str(), "rb");
    fseek(file, 0, SEEK_END);
    check(ftell(file) < length * 4 / 8, "into less than an eighth");
    fclose(file);

    check(open({packed, upsideDown}) == length, "and plays beside others");
    gf_player_play();
    settle();
    listen(kRate);
    // Late by a single frame, what is left of the two would be louder.
    check(loudest(listen(kRate)) < 0.12f, "at the same place");
    gf_player_seek(234567);
    settle();
    check(loudest(listen(kRate)) < 0.12f, "after a jump too");

    const std::string back = "/tmp/gf_player_back.wav";
    check(gf_opus_unpack(packed.c_str(), back.c_str()) == length,
          "and is unpacked again");
    check(open({back}) == length, "into a file like the first");
    check(gf_opus_unpack(upsideDown.c_str(), back.c_str()) == -1,
          "what is not packed is refused");
}

void testRefusals() {
    check(open({"/tmp/gf_player_nothing.wav"}) == -1, "a missing file is refused");
    FILE* junk = fopen("/tmp/gf_player_junk.wav", "wb");
    fputs("not a song at all, only some words", junk);
    fclose(junk);
    check(open({"/tmp/gf_player_junk.wav"}) == -1, "so is another kind of file");
    gf_player_play();
    check(loudest(listen(960)) == 0, "and nothing plays");
}

}  // namespace

int main() {
    testPlayback();
    testTogether();
    testLoop();
    testStretch();
    testPacked();
    testRefusals();
    gf_player_close();
    printf("%s\n", g_failures == 0 ? "PASS" : "FAIL");
    return g_failures == 0 ? 0 : 1;
}
