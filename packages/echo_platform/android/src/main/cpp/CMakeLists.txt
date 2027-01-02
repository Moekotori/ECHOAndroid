cmake_minimum_required(VERSION 3.22)
project(echo_lyricalign LANGUAGES CXX)
set(NERI "${CMAKE_CURRENT_SOURCE_DIR}/../../../../../../third_party/neri/native")
file(GLOB ALIGN_SOURCES CONFIGURE_DEPENDS "${NERI}/lyricalign/*.cpp")
add_library(echo_lyricalign SHARED
  ${ALIGN_SOURCES}
  ${NERI}/vocalsep/neri_vocalsep_fft.cpp
  ${NERI}/neri_lyricalign_jni.cpp)
target_include_directories(echo_lyricalign PRIVATE ${NERI})
target_compile_features(echo_lyricalign PRIVATE cxx_std_17)
target_compile_options(echo_lyricalign PRIVATE -O3 -fvisibility=hidden)
target_link_options(echo_lyricalign PRIVATE -Wl,-z,max-page-size=16384)
