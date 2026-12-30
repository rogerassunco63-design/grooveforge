// gf_split_main.cpp - Splits a song on a computer, to listen to and measure:
//
//   gf_split network.mnn song.wav folder [threads]
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <iterator>
#include <string>
#include <vector>

#include "gf_split.h"
#include "gf_stems.h"

static int report(void*, int done, int total) {
    fprintf(stderr, "%d of %d\n", done, total);
    return 1;
}

int main(int count, char** values) {
    if (count < 4) return 2;
    std::ifstream file(values[1], std::ios::binary);
    const std::vector<char> model((std::istreambuf_iterator<char>(file)),
                                  std::istreambuf_iterator<char>());
    // The network's own order, as in gf_stems.h.
    const char* instruments[GF_STEMS_COUNT] = {"drums",  "bass",   "other",
                                               "vocals", "guitar", "piano"};
    std::vector<std::string> names;
    for (const char* name : instruments) {
        names.push_back(std::string(values[3]) + "/" + name + ".wav");
    }
    const char* outputs[GF_STEMS_COUNT];
    for (int i = 0; i < GF_STEMS_COUNT; ++i) outputs[i] = names[i].c_str();

    const auto start = std::chrono::steady_clock::now();
    const gf_split_end end =
        gf_split_song(model.data(), model.size(), values[2], outputs,
                      count > 4 ? atoi(values[4]) : 4, report, nullptr);
    const std::chrono::duration<double> time =
        std::chrono::steady_clock::now() - start;
    printf("%s in %.1f s\n", end == GF_SPLIT_DONE ? "done" : "FAILED",
           time.count());
    return end != GF_SPLIT_DONE;
}
