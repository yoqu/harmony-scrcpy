cmake_minimum_required(VERSION 3.5.0)
project(harmonymirror)

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})
include_directories(${NATIVERENDER_ROOT_PATH})

add_library(streamer SHARED
    napi_init.cpp
    screen_streamer.cpp
    input_injector.cpp
)

target_link_libraries(streamer PUBLIC
    libace_napi.z.so
    libhilog_ndk.z.so
    libnative_avscreen_capture.so
    libnative_media_venc.so
    libnative_media_core.so
    libnative_media_codecbase.so
    libohinput.so
    libpasteboard.so
    libudmf.so
)
