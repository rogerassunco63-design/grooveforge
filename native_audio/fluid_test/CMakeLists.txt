# Builds gf_fluid_fade_smoke_test on a computer. Apart from the other native
# tests, as it alone needs FluidSynth's sources: a submodule.
#
#   cmake -S native_audio/fluid_test -B build/fluid_test -DCMAKE_BUILD_TYPE=Release
#   cmake --build build/fluid_test --target gf_fluid_fade_smoke_test
cmake_minimum_required(VERSION 3.22)
project(gf_fluid_test CXX C)

set(REPO "${CMAKE_CURRENT_SOURCE_DIR}/../..")
set(osal cpp11 CACHE STRING "" FORCE)
set(BUILD_SHARED_LIBS ON CACHE BOOL "" FORCE)
set(enable-floats ON CACHE BOOL "" FORCE)
# The synth alone, as on Android.
foreach(option libinstpatch libsndfile openmp alsa jack oss pulseaudio pipewire
        sdl3 midishare aufile dbus ladspa network ipv6 readline)
    set(enable-${option} OFF CACHE BOOL "" FORCE)
endforeach()
add_subdirectory("${REPO}/packages/flutter_midi_pro/android/src/main/cpp/fluidsynth-src"
                 fluidsynth EXCLUDE_FROM_ALL)
set(FADE "${REPO}/native_audio/gf_fluid_fade.c")
target_sources(libfluidsynth-OBJ PRIVATE "${FADE}")
# FluidSynth's own files are held to C90.
set_source_files_properties("${FADE}" TARGET_DIRECTORY libfluidsynth-OBJ
                            PROPERTIES COMPILE_OPTIONS "-std=gnu99;-Wno-declaration-after-statement")

add_executable(gf_fluid_fade_smoke_test ../gf_fluid_fade_smoke_test.c)
target_include_directories(gf_fluid_fade_smoke_test PRIVATE
    .. ${FluidSynth_SOURCE_DIR}/include ${FluidSynth_BINARY_DIR}/include)
target_link_libraries(gf_fluid_fade_smoke_test PRIVATE libfluidsynth m)

add_executable(gf_imported_sf2_smoke_test ../gf_imported_sf2_smoke_test.c)
target_include_directories(gf_imported_sf2_smoke_test PRIVATE
    ${FluidSynth_SOURCE_DIR}/include ${FluidSynth_BINARY_DIR}/include)
target_link_libraries(gf_imported_sf2_smoke_test PRIVATE libfluidsynth m)

add_executable(gf_band_smoke_test
    ../gf_band_smoke_test.c ../gf_band.c ../gf_arranger.c)
target_include_directories(gf_band_smoke_test PRIVATE
    ${FluidSynth_SOURCE_DIR}/include ${FluidSynth_BINARY_DIR}/include)
target_link_libraries(gf_band_smoke_test PRIVATE libfluidsynth m)
