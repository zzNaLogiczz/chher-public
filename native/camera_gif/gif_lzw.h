#ifndef CHH_CAMERA_GIF_LZW_H
#define CHH_CAMERA_GIF_LZW_H

#include <gif_lib.h>
#include <stdint.h>
#include <string.h>

enum {
    kLzwDictionarySize = 8192,
    kLzwCodeCount = 4096,
};

typedef struct {
    GifFileType *gif;
    uint32_t dictionary[kLzwDictionarySize];
    uint32_t pending;
    unsigned pending_bits, min_bits, clear, next, width;
    int prefix;
    bool ok;
    uint8_t block[256];
} GifLzw;

static void gif_lzw_byte(GifLzw *lzw, uint8_t byte) {
    unsigned size = lzw->block[0] + 1;
    lzw->block[size] = byte;
    lzw->block[0] = size;
    if (size == 255) {
        lzw->ok = lzw->ok && EGifPutCodeNext(lzw->gif, lzw->block) == GIF_OK;
        lzw->block[0] = 0;
    }
}

static void gif_lzw_code(GifLzw *lzw, unsigned code) {
    lzw->pending |= (uint32_t)code << lzw->pending_bits;
    lzw->pending_bits += lzw->width;
    while (lzw->pending_bits >= 8) {
        gif_lzw_byte(lzw, lzw->pending);
        lzw->pending >>= 8;
        lzw->pending_bits -= 8;
    }
    // The decoder adds each entry one emitted code after the encoder.
    if (lzw->width < 12 && lzw->next == (1u << lzw->width)) ++lzw->width;
}

static void gif_lzw_clear(GifLzw *lzw) {
    gif_lzw_code(lzw, lzw->clear);
    memset(lzw->dictionary, 0, sizeof(lzw->dictionary));
    lzw->next = lzw->clear + 2;
    lzw->width = lzw->min_bits + 1;
}

static void gif_lzw_begin(GifLzw *lzw, GifFileType *gif) {
    lzw->gif = gif;
    lzw->pending = lzw->pending_bits = lzw->next = lzw->block[0] = 0;
    // EGifPutImageDesc has already written this minimum code size.
    lzw->min_bits = gif->SColorMap->BitsPerPixel < 2 ? 2 : gif->SColorMap->BitsPerPixel;
    lzw->clear = 1u << lzw->min_bits;
    lzw->width = lzw->min_bits + 1;
    lzw->prefix = -1;
    lzw->ok = true;
    gif_lzw_clear(lzw);
}

static uint32_t *gif_lzw_slot(GifLzw *lzw, uint32_t key) {
    unsigned slot = (key * UINT32_C(2654435761)) >> (32 - 13);
    while (lzw->dictionary[slot] && (lzw->dictionary[slot] >> 12) != key) {
        slot = (slot + 1) & (kLzwDictionarySize - 1);
    }
    return &lzw->dictionary[slot];
}

static void gif_lzw_pixel(GifLzw *lzw, uint8_t pixel, int equivalent) {
    if (lzw->prefix < 0) {
        lzw->prefix = pixel;
        return;
    }
    uint32_t stem = (uint32_t)lzw->prefix << 8;
    uint32_t key = stem | pixel;
    uint32_t *slot = gif_lzw_slot(lzw, key);
    uint32_t match = *slot;
    // Overdrawing an unchanged pixel can extend the phrase with identical playback.
    if (!match && equivalent >= 0) match = *gif_lzw_slot(lzw, stem | (unsigned)equivalent);
    if (match) {
        lzw->prefix = match & (kLzwCodeCount - 1);
        return;
    }
    gif_lzw_code(lzw, lzw->prefix);
    lzw->prefix = pixel;
    if (lzw->next < kLzwCodeCount) {
        *slot = (key << 12) | lzw->next++;
    } else {
        gif_lzw_clear(lzw);
    }
}

static bool gif_lzw_finish(GifLzw *lzw) {
    gif_lzw_code(lzw, lzw->prefix);
    gif_lzw_code(lzw, lzw->clear + 1);
    if (lzw->pending_bits) gif_lzw_byte(lzw, lzw->pending);
    if (lzw->block[0]) lzw->ok = lzw->ok && EGifPutCodeNext(lzw->gif, lzw->block) == GIF_OK;
    return lzw->ok && EGifPutCodeNext(lzw->gif, NULL) == GIF_OK;
}

#endif
