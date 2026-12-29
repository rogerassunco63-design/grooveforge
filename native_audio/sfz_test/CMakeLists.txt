# Builds gf_sfz_smoke_test on a computer. Apart from the other native tests, as
# it alone needs sfizz: a submodule, with dependencies fetched while configuring.
#
#   cmake -S native_audio/sfz_test -B build/sfz_test -DCMAKE_BUILD_TYPE=Release
#   cmake --build build/sfz_test --target gf_sfz_smoke_test
cmake_minimum_required(VERSION 3.22)
project(gf_sfz_test CXX C)

set(REPO "${CMAKE_CURRENT_SOURCE_DIR}/../..")
set(ENABLE_LTO OFF CACHE BOOL "" FORCE)
add_subdirectory("${REPO}/packages/flutter_midi_pro/android/src/main/cpp/sfizz-src"
                 sfizz EXCLUDE_FROM_ALL)

add_executable(gf_sfz_smoke_test
    ../gf_sfz_smoke_test.cpp
    ../gf_sfz.cpp)
target_include_directories(gf_sfz_smoke_test PRIVATE ..)
target_link_libraries(gf_sfz_smoke_test PRIVATE sfizz::static)
