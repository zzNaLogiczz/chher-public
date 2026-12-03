#include <android/bitmap.h>
#include <jni.h>
#include <stdio.h>
#include <stdlib.h>

#include "lib/jpegli/encode.h"

namespace {

struct EncodeError {
  jpeg_error_mgr base;
  jmp_buf jump;
};

void AbortEncode(j_common_ptr codec) {
  longjmp(reinterpret_cast<EncodeError*>(codec->err)->jump, 1);
}

bool Encode(FILE* file, const uint8_t* rgba, const AndroidBitmapInfo& info,
            bool has_alpha, int quality) {
  auto* codec = static_cast<j_compress_ptr>(calloc(1, sizeof(jpeg_compress_struct)));
  if (!codec) return false;
  JSAMPLE rgb[4096 * 3];
  EncodeError error;
  codec->err = jpegli_std_error(&error.base);
  codec->err->error_exit = AbortEncode;
  if (setjmp(error.jump)) {
    jpegli_destroy_compress(codec);
    free(codec);
    return false;
  }
  jpegli_create_compress(codec);
  jpegli_stdio_dest(codec, file);
  codec->image_width = info.width;
  codec->image_height = info.height;
  codec->input_components = has_alpha ? 3 : 4;
  codec->in_color_space = has_alpha ? JCS_RGB : JCS_EXT_RGBA;
  jpegli_set_defaults(codec);
  for (int i = 0; i < 3; ++i) {
    codec->comp_info[i].h_samp_factor = 1;
    codec->comp_info[i].v_samp_factor = 1;
  }
  jpegli_enable_adaptive_quantization(codec, TRUE);
  jpegli_set_quality(codec, quality, TRUE);
  jpegli_set_progressive_level(codec, 2);
  codec->optimize_coding = TRUE;
  jpegli_start_compress(codec, TRUE);
  while (codec->next_scanline < info.height) {
    auto* pixels = rgba + static_cast<size_t>(codec->next_scanline) * info.stride;
    JSAMPROW row = const_cast<JSAMPROW>(pixels);
    if (has_alpha) {
      // BitmapFactory supplies premultiplied pixels. Composite them over white.
      for (uint32_t x = 0; x < info.width; ++x, pixels += 4) {
        const int white = 255 - pixels[3];
        for (int c = 0; c < 3; ++c) rgb[x * 3 + c] = pixels[c] + white;
      }
      row = rgb;
    }
    jpegli_write_scanlines(codec, &row, 1);
  }
  jpegli_finish_compress(codec);
  jpegli_destroy_compress(codec);
  free(codec);
  return true;
}

}  // namespace

extern "C" JNIEXPORT jboolean JNICALL
Java_com_chhreader_chh_1app_ImageBridge_encodeJpegli(
    JNIEnv* env, jobject, jobject bitmap, jboolean has_alpha, jint quality,
    jstring path) {
  AndroidBitmapInfo info{};
  if (AndroidBitmap_getInfo(env, bitmap, &info) != ANDROID_BITMAP_RESULT_SUCCESS ||
      info.format != ANDROID_BITMAP_FORMAT_RGBA_8888 || info.width == 0 ||
      info.width > 4096 || info.height == 0 || info.height > 4096) {
    return JNI_FALSE;
  }

  const char* filename = env->GetStringUTFChars(path, nullptr);
  if (!filename) return JNI_FALSE;
  FILE* file = fopen(filename, "wb");
  env->ReleaseStringUTFChars(path, filename);
  if (!file) return JNI_FALSE;

  void* pixels = nullptr;
  bool encoded = false;
  if (AndroidBitmap_lockPixels(env, bitmap, &pixels) == ANDROID_BITMAP_RESULT_SUCCESS) {
    encoded = Encode(file, static_cast<const uint8_t*>(pixels), info, has_alpha, quality);
    AndroidBitmap_unlockPixels(env, bitmap);
  }
  const bool closed = fclose(file) == 0;
  return encoded && closed ? JNI_TRUE : JNI_FALSE;
}
