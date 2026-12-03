cmake_minimum_required(VERSION 3.22.1)
project(chh_image LANGUAGES C CXX)

if(NOT ANDROID_ABI MATCHES "^(arm64-v8a|armeabi-v7a|x86_64)$")
    return()
endif()

set(CMAKE_CXX_STANDARD 17)
file(REAL_PATH "${CMAKE_CURRENT_SOURCE_DIR}/../../../../.." repository)
set(vendor "${repository}/third_party")
set(giflib "${vendor}/giflib")
add_library(chh_camera_gif SHARED
    "${repository}/native/camera_gif/camera_gif.c"
    "${giflib}/egif_lib.c"
    "${giflib}/gifalloc.c"
    "${giflib}/gif_hash.c"
    "${giflib}/openbsd-reallocarray.c"
)
target_include_directories(chh_camera_gif PRIVATE "${giflib}")
target_compile_options(chh_camera_gif PRIVATE
    -O3
    -fvisibility=hidden
    "-ffile-prefix-map=${repository}=."
    "-ffile-prefix-map=${CMAKE_CURRENT_BINARY_DIR}=."
    -fdebug-compilation-dir=.)

set(codec "${vendor}/jpegli/lib/jpegli")
set(hwy "${vendor}/highway/hwy")
set(headers "${vendor}/libjpeg-turbo")
set(JPEG_LIB_VERSION 80)
set(BITS_IN_JSAMPLE 8)
set(MEM_SRCDST_SUPPORTED 1)
configure_file("${headers}/jconfig.h.in" jconfig.h)

add_library(chh_jpegli SHARED
    jpegli_jni.cc
    ${codec}/adaptive_quantization.cc
    ${codec}/bit_writer.cc
    ${codec}/bitstream.cc
    ${codec}/color_transform.cc
    ${codec}/common.cc
    ${codec}/destination_manager.cc
    ${codec}/downsample.cc
    ${codec}/encode.cc
    ${codec}/encode_finish.cc
    ${codec}/encode_streaming.cc
    ${codec}/entropy_coding.cc
    ${codec}/error.cc
    ${codec}/huffman.cc
    ${codec}/input.cc
    ${codec}/memory_manager.cc
    ${codec}/quant.cc
    ${codec}/simd.cc
    ${hwy}/abort.cc
    ${hwy}/aligned_allocator.cc
    ${hwy}/per_target.cc
    ${hwy}/targets.cc
)
target_include_directories(chh_jpegli PRIVATE
    "${vendor}/jpegli" "${vendor}/highway" "${headers}" "${CMAKE_CURRENT_BINARY_DIR}")
target_compile_options(chh_jpegli PRIVATE
    -fvisibility=hidden -fvisibility-inlines-hidden
    "-ffile-prefix-map=${repository}=."
    "-ffile-prefix-map=${CMAKE_CURRENT_BINARY_DIR}=."
    -fdebug-compilation-dir=.)
target_link_options(chh_jpegli PRIVATE -Wl,--exclude-libs,ALL)
target_link_libraries(chh_jpegli PRIVATE jnigraphics)
