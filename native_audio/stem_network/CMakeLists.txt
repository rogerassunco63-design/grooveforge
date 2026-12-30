# The library that splits songs into their instruments, with the engine that
# runs its network. On its own, on a computer, it builds a program to try it.
cmake_minimum_required(VERSION 3.14)
project(stem_network C CXX)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

if(NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE Release)
endif()
# The engine is some hundreds of files, the same ones at every build.
find_program(CCACHE ccache)
if(CCACHE)
    set(CMAKE_C_COMPILER_LAUNCHER ${CCACHE})
    set(CMAKE_CXX_COMPILER_LAUNCHER ${CCACHE})
endif()

# ── MNN, linked in: only this library uses it ─────────────────────────────
set(MNN_BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(MNN_SEP_BUILD OFF CACHE BOOL "" FORCE)
set(MNN_BUILD_TOOLS OFF CACHE BOOL "" FORCE)
set(MNN_USE_THREAD_POOL ON CACHE BOOL "" FORCE)
set(MNN_OPENMP OFF CACHE BOOL "" FORCE)
set(MNN_ARM82 ON CACHE BOOL "" FORCE)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
include(FetchContent)
FetchContent_Declare(mnn
    GIT_REPOSITORY https://github.com/alibaba/MNN.git
    GIT_TAG 3.6.2
    GIT_SHALLOW ON
)
FetchContent_MakeAvailable(mnn)

set(SPLIT_SOURCES gf_split.cpp ../gf_stems.c ../gf_fft.c)
if(ANDROID)
    add_library(stem_network SHARED ${SPLIT_SOURCES} gf_split_jni.cpp)
    target_link_libraries(stem_network PRIVATE android log)
    target_link_options(stem_network PRIVATE -Wl,-z,max-page-size=16384)
else()
    add_executable(stem_network ${SPLIT_SOURCES} gf_split_main.cpp)
    find_package(Threads REQUIRED)
    target_link_libraries(stem_network PRIVATE Threads::Threads m)
endif()
target_include_directories(stem_network PRIVATE
    .. ${mnn_SOURCE_DIR}/include
)
target_compile_options(stem_network PRIVATE -O2 -fno-math-errno)
# Whole: its parts announce themselves, and nothing here calls them by name.
target_link_libraries(stem_network PRIVATE
    -Wl,--whole-archive MNN -Wl,--no-whole-archive
)
