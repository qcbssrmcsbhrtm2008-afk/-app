cmake_minimum_required(VERSION 3.22.1)
project(offline_voice_note_whisper LANGUAGES C CXX)

add_subdirectory("${WHISPER_PLUGIN_SOURCE}" upstream)

set(upstream_source "${WHISPER_PLUGIN_SOURCE}/main.cpp")
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${upstream_source}")
file(READ "${upstream_source}" bridge_source)
set(file_decoder_anchor "        wparams.print_realtime = false;")
string(FIND "${bridge_source}" "${file_decoder_anchor}" anchor_position)
if(anchor_position EQUAL -1)
    message(FATAL_ERROR "The whisper_ggml file decoder changed. Recheck its decode settings.")
endif()
string(REPLACE "${file_decoder_anchor}"
    "        wparams.single_segment = true;\n        wparams.suppress_blank = true;\n        wparams.temperature = 0.0f;\n        wparams.temperature_inc = 0.0f;\n${file_decoder_anchor}"
    bridge_source "${bridge_source}")
set(patched_source "${CMAKE_CURRENT_BINARY_DIR}/file_decoder.cpp")
configure_file(file_decoder.cpp.in "${patched_source}" @ONLY)
set_property(TARGET whisper_flutter PROPERTY SOURCES "${patched_source}")
target_include_directories(whisper_flutter PRIVATE "${WHISPER_PLUGIN_SOURCE}")
