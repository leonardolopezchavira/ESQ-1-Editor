# ESQ-1 Editor for Windows.
# Phase 1 (spike): two small test programs that check MIDI and drawing on a Windows PC.
# Builds on macOS too, which is used to test against the Fake ESQ-1.

cmake_minimum_required(VERSION 3.22)
project(ESQ1EditorWindows LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
if(MSVC)
  # One self-contained .exe each: no Visual C++ runtime to install.
  set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
endif()

include(FetchContent)

# RtMidi 6.0.0 (MIT-style licence). WinMM on Windows, CoreMIDI on macOS.
FetchContent_Declare(rtmidi
  GIT_REPOSITORY https://github.com/thestk/rtmidi.git
  GIT_TAG 1e5b49925aa60065db52de44c366d446a902547b)  # 6.0.0
set(RTMIDI_BUILD_TESTING OFF CACHE BOOL "" FORCE)
set(RTMIDI_BUILD_STATIC_LIBS ON CACHE BOOL "" FORCE)
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
FetchContent_MakeAvailable(rtmidi)

# DPF (ISC licence), the same commit sq80-remake builds with.
FetchContent_Declare(dpf
  GIT_REPOSITORY https://github.com/DISTRHO/DPF.git
  GIT_TAG 4238e1c7f0351bbe488d79f0899c540543ac7583
  GIT_SUBMODULES "dgl/src/pugl-upstream")
FetchContent_MakeAvailable(dpf)
dpf__add_dgl_opengl(TRUE FALSE FALSE)

# The Windows SDK's OpenGL headers stop at OpenGL 1.1; DGL needs the Khronos
# GL/glext.h and KHR/khrplatform.h (same fix as sq80-remake).
if(WIN32)
  set(KHRONOS_DIR "${CMAKE_BINARY_DIR}/khronos")
  foreach(entry "GL/glext.h=OpenGL" "KHR/khrplatform.h=EGL")
    string(REPLACE "=" ";" entry "${entry}")
    list(GET entry 0 header)
    list(GET entry 1 registry)
    if(NOT EXISTS "${KHRONOS_DIR}/${header}")
      file(DOWNLOAD "https://registry.khronos.org/${registry}/api/${header}"
           "${KHRONOS_DIR}/${header}" STATUS status TLS_VERIFY ON)
      list(GET status 0 code)
      if(NOT code EQUAL 0)
        file(REMOVE "${KHRONOS_DIR}/${header}")
        message(FATAL_ERROR "could not download ${header}")
      endif()
    endif()
  endforeach()
  target_include_directories(dgl-opengl BEFORE PUBLIC "${KHRONOS_DIR}")
endif()

add_executable(esq1-midi-test spike/midi_test.cpp)
target_link_libraries(esq1-midi-test PRIVATE rtmidi)

add_executable(esq1-window-test WIN32 spike/ui_test.cpp)
target_link_libraries(esq1-window-test PRIVATE dgl-opengl dgl-opengl-definitions rtmidi)
if(MSVC)
  # WIN32 subsystem with a plain main().
  target_link_options(esq1-window-test PRIVATE "/ENTRY:mainCRTStartup")
endif()
