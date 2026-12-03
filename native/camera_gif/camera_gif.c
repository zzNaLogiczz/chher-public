#include <gif_lib.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "gif_lzw.h"

#define CHH_EXPORT __attribute__((visibility("default"), used))

#ifndef CHH_GIF_UNSHARP_STRENGTH
#define CHH_GIF_UNSHARP_STRENGTH 24
#endif

enum {
    kYuv420,
    kBgra8888,
};

enum {
    kLongEdge = 720,
    kMaxFrames = 50,
    kBins = 64 * 64 * 64,
    kMaxColors = 255,
};

typedef struct {
    const uint8_t *bytes;
    size_t length;
    int row_stride;
    int pixel_stride;
} Plane;

typedef struct {
    unsigned count;
    unsigned sum[3];
} Bin;

typedef struct {
    int first, end, channel;
    unsigned count, score;
} Box;

typedef struct {
    Bin bins[kBins];
    int keys[kBins];
    uint8_t lookup[kBins];
} Quantizer;

typedef struct {
    int fps, long_edge, colors;
} Settings;

typedef struct {
    uint8_t *bytes;
    size_t capacity, length;
    bool overflow;
} Output;

static const Settings ladder[] = {
    {10, 720, 256},
    {8, 720, 256},
    {10, 640, 256},
    {10, 560, 256},
    {10, 480, 256},
    {10, 400, 256},
    {8, 400, 256},
    {8, 360, 256},
    {8, 320, 256},
    {8, 320, 128},
    {8, 320, 64},
};

CHH_EXPORT uint8_t *chh_gif_alloc(size_t size) {
    return malloc(size);
}

CHH_EXPORT void chh_gif_free(void *data) {
    free(data);
}

static int clamp_byte(int value) {
    if (value < 0) return 0;
    return value > 255 ? 255 : value;
}

static void yuv_to_rgb(uint8_t *pixel, int luma, int u, int v) {
    u -= 128;
    v -= 128;
    pixel[0] = clamp_byte(luma + ((359 * v + 128) >> 8));
    pixel[1] = clamp_byte(luma - ((88 * u + 183 * v + 128) >> 8));
    pixel[2] = clamp_byte(luma + ((454 * u + 128) >> 8));
}

static int min_int(int left, int right) {
    return left < right ? left : right;
}

// Pixel centers in 8-bit fixed point, clamped to the source image.
static int coordinate(int index, int source, int target) {
    int center = ((2 * index + 1) * source * 128) / target - 128;
    return center < 0 ? 0 : min_int(center, (source - 1) * 256);
}

static int sample(const Plane *plane, int width, int height, int x, int y, int channel) {
    int left = x >> 8;
    int top = y >> 8;
    int right = min_int(left + 1, width - 1);
    int bottom = min_int(top + 1, height - 1);
    const uint8_t *first = plane->bytes + (size_t)top * plane->row_stride + channel;
    const uint8_t *second = plane->bytes + (size_t)bottom * plane->row_stride + channel;
    size_t left_offset = (size_t)left * plane->pixel_stride;
    size_t right_offset = (size_t)right * plane->pixel_stride;
    int fx = x & 255;
    int fy = y & 255;
    int upper = first[left_offset] * (256 - fx) + first[right_offset] * fx;
    int lower = second[left_offset] * (256 - fx) + second[right_offset] * fx;
    return (upper * (256 - fy) + lower * fy + 32768) >> 16;
}

typedef struct {
    int first, last, first_weight, last_weight;
} FilterSpan;

// Express the box in destination units so fractional source pixels
// contribute exactly in proportion to their overlap.
static FilterSpan filter_span(int index, int source, int target) {
    if (source < target) {
        int center = coordinate(index, source, target);
        int first = center >> 8;
        int fraction = center & 255;
        return (FilterSpan){first, first + (fraction != 0), 256 - fraction, fraction};
    }
    int start = index * source;
    int end = start + source;
    int first = start / target;
    int last = (end - 1) / target;
    if (first == last) return (FilterSpan){first, last, source, 0};
    return (FilterSpan){first, last, (first + 1) * target - start, end - last * target};
}

static void filter_row(
    const uint8_t *row, int stride, const FilterSpan *spans, int width,
    int channels, int interior_weight, uint32_t *filtered
) {
    for (int x = 0; x < width; ++x) {
        FilterSpan span = spans[x];
        const uint8_t *left = row + (size_t)span.first * stride;
        for (int c = 0; c < channels; ++c) {
            unsigned sum = left[c] * span.first_weight;
            if (span.first < span.last) {
                const uint8_t *right = row + (size_t)span.last * stride;
                unsigned interior = 0;
                for (const uint8_t *at = left + stride; at < right; at += stride) {
                    interior += at[c];
                }
                sum += interior * interior_weight + right[c] * span.last_weight;
            }
            *filtered++ = sum;
        }
    }
}

static void filter_plane(
    const Plane *plane, int width, int height, int channels,
    uint8_t *output, int output_width, int output_height, int x_stride, int y_stride,
    bool reverse_channels
) {
    if (width == output_width && height == output_height) {
        for (int y = 0; y < height; ++y) {
            const uint8_t *row = plane->bytes + (size_t)y * plane->row_stride;
            uint8_t *destination = output + y * y_stride;
            for (int x = 0; x < width; ++x) {
                for (int c = 0; c < channels; ++c) {
                    int channel = reverse_channels ? channels - 1 - c : c;
                    destination[x * x_stride + channel] = row[(size_t)x * plane->pixel_stride + c];
                }
            }
        }
        return;
    }
    FilterSpan spans[kLongEdge];
    for (int x = 0; x < output_width; ++x) spans[x] = filter_span(x, width, output_width);
    unsigned x_weight = width < output_width ? 256 : width;
    unsigned y_weight = height < output_height ? 256 : height;
    uint64_t divisor = (uint64_t)x_weight * y_weight;
    // The largest rounded sum is below 2^35, so the reciprocal's quotient
    // is exact or one too small. Correct it without dividing for every pixel.
    uint64_t reciprocal = (UINT64_C(1) << 40) / divisor;
    int components = output_width * channels;
    uint32_t filtered[3 * kLongEdge];
    uint64_t sums[3 * kLongEdge];
    int last_row = -1;
    for (int y = 0; y < output_height; ++y) {
        FilterSpan span = filter_span(y, height, output_height);
        memset(sums, 0, (size_t)components * sizeof(*sums));
        for (int row = span.first; row <= span.last; ++row) {
            if (row != last_row) {
                filter_row(plane->bytes + (size_t)row * plane->row_stride,
                           plane->pixel_stride, spans, output_width, channels,
                           output_width, filtered);
                last_row = row;
            }
            unsigned weight = row == span.first ? span.first_weight :
                row == span.last ? span.last_weight : output_height;
            for (int i = 0; i < components; ++i) sums[i] += (uint64_t)filtered[i] * weight;
        }
        for (int x = 0, i = 0; x < output_width; ++x) {
            uint8_t *destination = output + y * y_stride + x * x_stride;
            for (int c = 0; c < channels; ++c) {
                int channel = reverse_channels ? channels - 1 - c : c;
                uint64_t rounded = sums[i++] + divisor / 2;
                uint64_t quotient = (rounded * reciprocal) >> 40;
                destination[channel] = quotient + (rounded - quotient * divisor >= divisor);
            }
        }
    }
}

static void convert_box(
    const Plane *planes, int width, int height, int chroma_width, int chroma_height,
    int format, int turns, int mirror, uint8_t *output, int output_width, int output_height
) {
    int x_stride = 3;
    int y_stride = 3 * output_width;
    if (mirror) {
        output += (output_width - 1) * x_stride;
        x_stride = -x_stride;
    }
    int horizontal = x_stride, vertical = y_stride;
    switch (turns) {
        case 1: output += (output_width - 1) * x_stride; horizontal = y_stride; vertical = -x_stride; break;
        case 2: output += (output_width - 1) * x_stride + (output_height - 1) * y_stride;
                horizontal = -x_stride; vertical = -y_stride; break;
        case 3: output += (output_height - 1) * y_stride; horizontal = -y_stride; vertical = x_stride; break;
    }
    int columns = turns % 2 ? output_height : output_width;
    int rows = turns % 2 ? output_width : output_height;
    if (format == kBgra8888) {
        filter_plane(planes, width, height, 3, output, columns, rows, horizontal, vertical, true);
        return;
    }
    filter_plane(planes, width, height, 1, output, columns, rows, horizontal, vertical, false);
    for (int c = 1; c < 3; ++c) {
        filter_plane(planes + c, chroma_width, chroma_height, 1, output + c,
                     columns, rows, horizontal, vertical, false);
    }
    for (int y = 0; y < rows; ++y) {
        for (int x = 0; x < columns; ++x) {
            uint8_t *pixel = output + y * vertical + x * horizontal;
            yuv_to_rgb(pixel, pixel[0], pixel[1], pixel[2]);
        }
    }
}

static bool valid_plane(const Plane *plane, int width, int height, int channels) {
    if (!plane->bytes || plane->pixel_stride < channels || plane->row_stride < channels) return false;
    uint64_t row_size = (uint64_t)(width - 1) * plane->pixel_stride + channels;
    uint64_t length = (uint64_t)(height - 1) * plane->row_stride + row_size;
    return row_size <= (unsigned)plane->row_stride && length <= plane->length;
}

CHH_EXPORT int chh_gif_convert_frame(
    const Plane *planes, int width, int height, int format, int turns, int mirror,
    uint8_t *output, int output_width, int output_height
) {
    if (!planes || !output || width <= 0 || height <= 0 || width > 8192 || height > 8192 ||
        output_width < 1 || output_height < 1 || output_width > kLongEdge || output_height > kLongEdge ||
        turns < 0 || turns > 3) return 0;

    int chroma_width = (width + 1) / 2;
    int chroma_height = (height + 1) / 2;
    if (format == kBgra8888) {
        if (!valid_plane(planes, width, height, 4)) return 0;
    } else if (format == kYuv420) {
        if (!valid_plane(planes, width, height, 1) ||
            !valid_plane(planes + 1, chroma_width, chroma_height, 1) ||
            !valid_plane(planes + 2, chroma_width, chroma_height, 1)) return 0;
    } else {
        return 0;
    }

    int rotated_width = turns % 2 ? height : width;
    int rotated_height = turns % 2 ? width : height;
    if (rotated_width > output_width || rotated_height > output_height) {
        convert_box(planes, width, height, chroma_width, chroma_height,
                    format, turns, mirror, output, output_width, output_height);
        return 1;
    }
    int x_positions[kLongEdge];
    for (int x = 0; x < output_width; ++x) {
        int index = mirror ? output_width - 1 - x : x;
        x_positions[x] = coordinate(index, rotated_width, output_width);
    }
    for (int y = 0; y < output_height; ++y) {
        int dy = coordinate(y, rotated_height, output_height);
        for (int x = 0; x < output_width; ++x) {
            int dx = x_positions[x];
            int sx = dx, sy = dy;
            switch (turns) {
                case 1: sx = dy; sy = (height - 1) * 256 - dx; break;
                case 2: sx = (width - 1) * 256 - dx; sy = (height - 1) * 256 - dy; break;
                case 3: sx = (width - 1) * 256 - dy; sy = dx; break;
            }
            if (format == kBgra8888) {
                for (int c = 0; c < 3; ++c) {
                    output[c] = sample(planes, width, height, sx, sy, 2 - c);
                }
            } else {
                int luma = sample(planes, width, height, sx, sy, 0);
                int cx = min_int(sx / 2, (chroma_width - 1) * 256);
                int cy = min_int(sy / 2, (chroma_height - 1) * 256);
                int u = sample(planes + 1, chroma_width, chroma_height, cx, cy, 0);
                int v = sample(planes + 2, chroma_width, chroma_height, cx, cy, 0);
                yuv_to_rgb(output, luma, u, v);
            }
            output += 3;
        }
    }
    return 1;
}

// Keep 8-bit luma at capture resolution and an area-averaged chroma pair
// per 2x2 block. The edge of an odd-sized image repeats its last sample.
CHH_EXPORT int chh_gif_prepare_frame(
    const Plane *planes, int width, int height, int format, int turns, int mirror,
    uint8_t *packed, int output_width, int output_height, uint8_t *rgb
) {
    if (!packed || !chh_gif_convert_frame(planes, width, height, format, turns, mirror, rgb,
                                          output_width, output_height)) return 0;
    size_t pixels = (size_t)output_width * output_height;
    int chroma_width = (output_width + 1) / 2;
    int chroma_height = (output_height + 1) / 2;
    uint8_t *u = packed + pixels, *v = u + chroma_width * chroma_height;
    const uint8_t *pixel = rgb;
    for (size_t i = 0; i < pixels; ++i, pixel += 3) {
        packed[i] = (77 * pixel[0] + 150 * pixel[1] + 29 * pixel[2] + 128) >> 8;
    }
    for (int y = 0; y < output_height; y += 2) {
        const uint8_t *top = rgb + y * output_width * 3;
        const uint8_t *bottom = rgb + min_int(y + 1, output_height - 1) * output_width * 3;
        for (int x = 0; x < output_width; x += 2) {
            int a = x * 3, b = min_int(x + 1, output_width - 1) * 3;
            int r = top[a] + top[b] + bottom[a] + bottom[b];
            int g = top[a + 1] + top[b + 1] + bottom[a + 1] + bottom[b + 1];
            int blue = top[a + 2] + top[b + 2] + bottom[a + 2] + bottom[b + 2];
            *u++ = clamp_byte(128 + ((-43 * r - 85 * g + 128 * blue + 512) >> 10));
            *v++ = clamp_byte(128 + ((128 * r - 107 * g - 21 * blue + 512) >> 10));
        }
    }
    return 1;
}

static int component(int key, int channel) {
    return (key >> (12 - 6 * channel)) & 63;
}

static int bin_key(int r, int g, int b) {
    return ((r >> 2) << 12) | ((g >> 2) << 6) | (b >> 2);
}

static Box box_bounds(const Quantizer *quantizer, int first, int end) {
    Box box = {.first = first, .end = end};
    int lo[] = {63, 63, 63};
    int hi[] = {0, 0, 0};
    for (int i = first; i < end; ++i) {
        int key = quantizer->keys[i];
        box.count += quantizer->bins[key].count;
        for (int c = 0; c < 3; ++c) {
            int value = component(key, c);
            if (value < lo[c]) lo[c] = value;
            if (value > hi[c]) hi[c] = value;
        }
    }
    for (int c = 0; c < 3; ++c) {
        unsigned score = box.count * (hi[c] - lo[c]);
        if (score > box.score) {
            box.score = score;
            box.channel = c;
        }
    }
    return box;
}

static int compare_channel(const void *first, const void *second, int channel) {
    int a = *(const int *)first;
    int b = *(const int *)second;
    int order = component(a, channel) - component(b, channel);
    return order ? order : a - b;
}

static int compare_red(const void *first, const void *second) {
    return compare_channel(first, second, 0);
}

static int compare_green(const void *first, const void *second) {
    return compare_channel(first, second, 1);
}

static int compare_blue(const void *first, const void *second) {
    return compare_channel(first, second, 2);
}

static int nearest_color(const GifColorType *palette, int colors, int r, int g, int b) {
    int best = 0;
    int best_error = INT32_MAX;
    for (int i = 0; i < colors; ++i) {
        int dr = r - palette[i].Red;
        int dg = g - palette[i].Green;
        int db = b - palette[i].Blue;
        int error = 2 * dr * dr + 3 * dg * dg + db * db;
        if (error < best_error) {
            best_error = error;
            best = i;
        }
    }
    return best;
}

static void refine_palette(Quantizer *quantizer, GifColorType *palette, int colors, int occupied) {
    // Weighted Lloyd passes over occupied bins keep the work bounded by color count.
    for (int pass = 0; pass < 2; ++pass) {
        Bin clusters[kMaxColors] = {0};
        for (int i = 0; i < occupied; ++i) {
            const Bin *bin = &quantizer->bins[quantizer->keys[i]];
            unsigned r = (bin->sum[0] + bin->count / 2) / bin->count;
            unsigned g = (bin->sum[1] + bin->count / 2) / bin->count;
            unsigned b = (bin->sum[2] + bin->count / 2) / bin->count;
            Bin *cluster = &clusters[nearest_color(palette, colors, r, g, b)];
            cluster->count += bin->count;
            for (int c = 0; c < 3; ++c) cluster->sum[c] += bin->sum[c];
        }
        for (int i = 0; i < colors; ++i) {
            const Bin *cluster = &clusters[i];
            if (cluster->count) {
                palette[i] = (GifColorType){
                    (cluster->sum[0] + cluster->count / 2) / cluster->count,
                    (cluster->sum[1] + cluster->count / 2) / cluster->count,
                    (cluster->sum[2] + cluster->count / 2) / cluster->count,
                };
            }
        }
    }
}

typedef struct {
    const uint8_t *const *samples;
    int width, height, count;
    bool packed;
} Clip;

typedef struct {
    const Clip *clip;
    int width, height, frames, fps;
    uint8_t *scaled;
} StageFrames;

static const uint8_t *unpack_frame(const StageFrames *stage, const uint8_t *packed) {
    const Clip *clip = stage->clip;
    int width = stage->width, height = stage->height;
    int cw = (clip->width + 1) / 2, ch = (clip->height + 1) / 2;
    const uint8_t *u = packed + clip->width * clip->height;
    const uint8_t *v = u + cw * ch;
    uint8_t *output = stage->scaled;
    bool resize = width != clip->width || height != clip->height;
    if (resize) {
        Plane luma = {packed, (size_t)clip->width * clip->height, clip->width, 1};
        filter_plane(&luma, clip->width, clip->height, 1, output, width, height, 3, width * 3, false);
    }

#if CHH_GIF_UNSHARP_STRENGTH > 0
    const int stride = resize ? 3 : 1;
    const uint8_t *luma_row = resize ? output : packed;
    const bool sharpen = width >= 480 || height >= 480;
    // Preserve the original luma above and to the left while writing RGB in place.
    uint8_t above[kLongEdge];
#endif
    // Bilinearly sample chroma, reusing each vertically filtered source row.
    int columns[kLongEdge];
    for (int x = 0; x < width; ++x) columns[x] = coordinate(x, cw, width);
    for (int y = 0; y < height; ++y) {
        int cy = coordinate(y, ch, height);
        int top = cy >> 8, bottom = min_int(top + 1, ch - 1), fy = cy & 255;
        int upper = top * cw, lower = bottom * cw;
        int chroma_u[(kLongEdge + 1) / 2], chroma_v[(kLongEdge + 1) / 2];
        for (int x = 0; x < cw; ++x) {
            chroma_u[x] = u[upper + x] * (256 - fy) + u[lower + x] * fy;
            chroma_v[x] = v[upper + x] * (256 - fy) + v[lower + x] * fy;
        }
#if CHH_GIF_UNSHARP_STRENGTH > 0
        int previous_luma = 0;
#endif
        for (int x = 0; x < width; ++x, output += 3) {
            int cx = columns[x];
            int left = cx >> 8, right = min_int(left + 1, cw - 1), fx = cx & 255;
            int cb = (chroma_u[left] * (256 - fx) + chroma_u[right] * fx + 32768) >> 16;
            int cr = (chroma_v[left] * (256 - fx) + chroma_v[right] * fx + 32768) >> 16;
            int luma = resize ? output[0] : packed[y * width + x];
#if CHH_GIF_UNSHARP_STRENGTH > 0
            if (sharpen) {
                int original = luma;
                if (y > 0 && y + 1 < height && x > 0 && x + 1 < width) {
                    const uint8_t *at = luma_row + x * stride;
                    int detail = 4 * luma - previous_luma - above[x] - at[stride] - at[width * stride];
                    int scaled = detail * CHH_GIF_UNSHARP_STRENGTH;
                    int delta = (scaled + (scaled < 0 ? -512 : 512)) / 1024;
                    luma = clamp_byte(luma + (delta < -4 ? -4 : min_int(delta, 4)));
                }
                above[x] = original;
                previous_luma = original;
            }
#endif
            yuv_to_rgb(output, luma, cb, cr);
        }
#if CHH_GIF_UNSHARP_STRENGTH > 0
        luma_row += width * stride;
#endif
    }
    return stage->scaled;
}

static const uint8_t *stage_sample(const StageFrames *stage, int frame) {
    const Clip *clip = stage->clip;
    int at = min_int((frame * 10 + stage->fps / 2) / stage->fps, clip->count - 1);
    return clip->samples[at];
}

static const uint8_t *stage_frame(const StageFrames *stage, int frame) {
    const Clip *clip = stage->clip;
    const uint8_t *rgb = stage_sample(stage, frame);
    if (clip->packed) return unpack_frame(stage, rgb);
    if (clip->width == stage->width && clip->height == stage->height) return rgb;

    Plane plane = {.bytes = rgb, .row_stride = clip->width * 3, .pixel_stride = 3};
    filter_plane(&plane, clip->width, clip->height, 3, stage->scaled, stage->width, stage->height,
                 3, stage->width * 3, false);
    return stage->scaled;
}

static int collect_bins(Quantizer *quantizer, const StageFrames *stage) {
    size_t pixels = (size_t)stage->width * stage->height;
    StageFrames timeline = *stage;
    int frames = stage->frames;
    if (stage->clip->packed) {
        // Distribute palette samples over the capture timeline so equal-size
        // rungs can share the histogram across frame rates and color counts.
        timeline.frames = stage->clip->count;
        timeline.fps = 10;
        frames = min_int(timeline.frames, 8);
    } else if (stage->width > 400 || stage->height > 400) {
        // Keep RGB sums in 32 bits with the larger unpacked test input.
        frames = min_int(frames, 20);
    }
    memset(quantizer->bins, 0, sizeof(quantizer->bins));
    for (int frame = 0; frame < frames; ++frame) {
        int at = frame * (timeline.frames - 1) / (frames > 1 ? frames - 1 : 1);
        const uint8_t *rgb = stage_frame(&timeline, at);
        for (size_t i = 0; i < pixels; ++i, rgb += 3) {
            Bin *bin = &quantizer->bins[bin_key(rgb[0], rgb[1], rgb[2])];
            ++bin->count;
            for (int c = 0; c < 3; ++c) bin->sum[c] += rgb[c];
        }
    }

    int occupied = 0;
    for (int i = 0; i < kBins; ++i) {
        if (quantizer->bins[i].count) quantizer->keys[occupied++] = i;
    }
    return occupied;
}

static int build_palette(
    Quantizer *quantizer, int occupied, GifColorType *palette, int limit
) {
    Box boxes[kMaxColors] = {box_bounds(quantizer, 0, occupied)};
    int colors = 1;
    int (*const compare[])(const void *, const void *) = {compare_red, compare_green, compare_blue};
    while (colors < limit) {
        int best = 0;
        for (int i = 1; i < colors; ++i) {
            if (boxes[i].score > boxes[best].score) best = i;
        }
        Box box = boxes[best];
        if (!box.score) break;
        qsort(quantizer->keys + box.first, box.end - box.first, sizeof(int), compare[box.channel]);
        unsigned count = 0;
        int split = box.first;
        do {
            count += quantizer->bins[quantizer->keys[split++]].count;
        } while (split < box.end - 1 && count * 2 < box.count);
        boxes[best] = box_bounds(quantizer, box.first, split);
        boxes[colors++] = box_bounds(quantizer, split, box.end);
    }

    for (int i = 0; i < colors; ++i) {
        Box box = boxes[i];
        unsigned sum[] = {0, 0, 0};
        for (int j = box.first; j < box.end; ++j) {
            const Bin *bin = &quantizer->bins[quantizer->keys[j]];
            for (int c = 0; c < 3; ++c) sum[c] += bin->sum[c];
        }
        palette[i] = (GifColorType){
            (sum[0] + box.count / 2) / box.count,
            (sum[1] + box.count / 2) / box.count,
            (sum[2] + box.count / 2) / box.count,
        };
    }
    refine_palette(quantizer, palette, colors, occupied);
    return colors;
}

static int lookup_color(Quantizer *quantizer, const GifColorType *palette, int colors, int key) {
    if (quantizer->lookup[key] == 255) {
        const Bin *bin = &quantizer->bins[key];
        int center[3];
        for (int c = 0; c < 3; ++c) {
            center[c] = bin->count ? (bin->sum[c] + bin->count / 2) / bin->count :
                component(key, c) * 4 + 2;
        }
        quantizer->lookup[key] = nearest_color(palette, colors, center[0], center[1], center[2]);
    }
    return quantizer->lookup[key];
}

static int write_gif(GifFileType *gif, const GifByteType *bytes, int count) {
    Output *output = gif->UserData;
    if (output->overflow || (size_t)count > output->capacity - output->length) {
        output->overflow = true;
        return 0;
    }
    memcpy(output->bytes + output->length, bytes, count);
    output->length += count;
    return count;
}

static bool write_header(GifFileType *gif, ColorMapObject *map, int width, int height) {
    const uint8_t loop[] = {1, 0, 0};
    EGifSetGifVersion(gif, true);
    return EGifPutScreenDesc(gif, width, height, map->BitsPerPixel, 0, map) == GIF_OK &&
        EGifPutExtensionLeader(gif, APPLICATION_EXT_FUNC_CODE) == GIF_OK &&
        EGifPutExtensionBlock(gif, 11, "NETSCAPE2.0") == GIF_OK &&
        EGifPutExtensionBlock(gif, sizeof(loop), loop) == GIF_OK &&
        EGifPutExtensionTrailer(gif) == GIF_OK;
}

static bool write_frame(
    GifFileType *gif, GifLzw *lzw, Quantizer *quantizer, const GifColorType *palette, int colors,
    const uint8_t *rgb, uint8_t *previous, uint8_t *indices,
    int width, int height, bool delta, int transparent, int delay_cs, bool soften_edges
) {
    int left = delta ? width : 0;
    int top = delta ? height : 0;
    int right = delta ? -1 : width - 1;
    int bottom = delta ? -1 : height - 1;

    // Restart serpentine Floyd–Steinberg at the same origin for every frame.
    int errors[2][kLongEdge + 2][3] = {0};
    for (int y = 0; y < height; ++y) {
        int (*current)[3] = errors[y % 2], (*next)[3] = errors[1 - y % 2];
        memset(next, 0, sizeof(errors[0]));
        int step = y % 2 ? -1 : 1;
        for (int x = step > 0 ? 0 : width - 1; x >= 0 && x < width; x += step) {
            int position = x + 1;
            const uint8_t *pixel = rgb + 3 * x;
            bool half_strength = false;
            if (soften_edges) {
                const uint8_t *left_rgb = x ? pixel - 3 : pixel;
                const uint8_t *above = y ? pixel - 3 * width : pixel;
                int contrast = 0;
                for (int c = 0; c < 3; ++c) {
                    contrast += abs(pixel[c] - left_rgb[c]) + abs(pixel[c] - above[c]);
                }
                half_strength = contrast >= 12;
            }
            int adjusted[3];
            for (int c = 0; c < 3; ++c) {
                int error = current[position][c];
                adjusted[c] = clamp_byte(pixel[c] + (half_strength ? error / 32 : error / 16));
            }
            int key = bin_key(adjusted[0], adjusted[1], adjusted[2]);
            uint8_t index = lookup_color(quantizer, palette, colors, key);
            const GifColorType color = palette[index];
            int error[] = {adjusted[0] - color.Red, adjusted[1] - color.Green, adjusted[2] - color.Blue};
            for (int c = 0; c < 3; ++c) {
                current[position + step][c] += 7 * error[c];
                next[position - step][c] += 3 * error[c];
                next[position][c] += 5 * error[c];
                next[position + step][c] += error[c];
            }
            int at = y * width + x;
            if (delta && previous[at] == index) {
                indices[at] = transparent;
            } else {
                indices[at] = index;
                previous[at] = index;
                left = min_int(left, x);
                right = right < x ? x : right;
                top = min_int(top, y);
                bottom = y;
            }
        }
        rgb += 3 * width;
    }
    // An unchanged frame still has its own delay.
    if (right < left) left = top = right = bottom = 0;

    GraphicsControlBlock control = {
        DISPOSE_DO_NOT, false, delay_cs, delta ? transparent : NO_TRANSPARENT_COLOR,
    };
    uint8_t extension[4];
    EGifGCBToExtension(&control, extension);
    int columns = right - left + 1;
    Output *output = gif->UserData;
    if (EGifPutExtension(gif, GRAPHICS_EXT_FUNC_CODE, sizeof(extension), extension) != GIF_OK ||
        EGifPutImageDesc(gif, left, top, columns, bottom - top + 1, false, NULL) != GIF_OK ||
        output->overflow) return false;

    gif_lzw_begin(lzw, gif);
    for (int y = top; y <= bottom && lzw->ok; ++y) {
        size_t at = (size_t)y * width + left;
        for (int x = left; x <= right && lzw->ok; ++x, ++at) {
            uint8_t pixel = indices[at];
            gif_lzw_pixel(lzw, pixel, pixel == transparent ? previous[at] : -1);
        }
    }
    return lzw->ok && gif_lzw_finish(lzw);
}

static int frame_end_cs(int frame, int fps, int full_count, int total_cs) {
    return frame == full_count ? total_cs : (frame * 100 + fps / 2) / fps;
}

enum { kProbeFrames = 5 };

static unsigned sample_motion(const StageFrames *stage, int frame) {
    const uint8_t *before = stage_sample(stage, frame - 1);
    const uint8_t *after = stage_sample(stage, frame);
    if (before == after) return 0;
    int pixels = stage->clip->width * stage->clip->height;
    unsigned motion = 0;
    for (int at = 0; at < pixels; at += 97) motion += abs(after[at] - before[at]) >= 2;
    return motion;
}

static bool likely_over_budget(
    const StageFrames *stage, const size_t *prefix, size_t written, size_t capacity
) {
    // Extrapolate only costly transitions that recur across the clip.
    // Cheap/quiet frames contribute zero, and the estimate needs 25% headroom.
    size_t cheapest = capacity;
    unsigned least_motion = UINT32_MAX;
    int comparable = 0;
    for (int frame = 1; frame < kProbeFrames; ++frame) {
        if (prefix[frame] < capacity / stage->frames) continue;
        unsigned motion = sample_motion(stage, frame);
        if (!motion) continue;
        if (motion < least_motion) least_motion = motion;
        if (prefix[frame] < cheapest) cheapest = prefix[frame];
        ++comparable;
    }
    if (comparable < 3) return false;
    for (int frame = kProbeFrames; frame < stage->frames; ++frame) {
        if (sample_motion(stage, frame) * 3 >= least_motion * 2) written += cheapest;
    }
    return written > capacity + capacity / 4;
}

static int encode_stage(
    Quantizer *quantizer, const StageFrames *stage, uint8_t *previous, uint8_t *indices, GifLzw *lzw,
    const GifColorType *palette, int colors, int total_cs, Settings settings, bool allow_trim,
    Output *output, int32_t *duration_cs
) {
    int width = stage->width, height = stage->height, frames = stage->frames;
    int transparent = settings.colors - 1;

    ColorMapObject *map = GifMakeMapObject(settings.colors, palette);
    int error;
    GifFileType *gif = map ? EGifOpen(output, write_gif, &error) : NULL;
    if (!gif) {
        GifFreeMapObject(map);
        return -1;
    }
    // Reserve the trailer byte before writing any frames.
    --output->capacity;
    bool ok = write_header(gif, map, width, height) && !output->overflow;
    GifFreeMapObject(map);
    int elapsed = 0;
    bool estimated_overflow = false;
    size_t prefix[kProbeFrames];
    bool probe = stage->clip->packed && !allow_trim && stage->clip->count >= 20;
    for (int frame = 0; ok && frame < frames; ++frame) {
        size_t previous_length = output->length;
        int end = frame_end_cs(frame + 1, settings.fps, frames, total_cs);
        ok = write_frame(gif, lzw, quantizer, palette, colors, stage_frame(stage, frame), previous, indices,
                         width, height, frame > 0, transparent, end - elapsed,
                         width > 400 || height > 400);
        if (output->overflow) {
            output->length = previous_length;
            break;
        }
        elapsed = end;
        if (probe && frame < kProbeFrames) {
            prefix[frame] = output->length - previous_length;
            if (frame == kProbeFrames - 1 &&
                likely_over_budget(stage, prefix, output->length, output->capacity)) {
                estimated_overflow = true;
                break;
            }
        }
    }
    bool overflow = output->overflow;
    output->overflow = false;
    ++output->capacity;
    if (EGifCloseFile(gif, &error) != GIF_OK || (!ok && !overflow)) return -1;
    if (!elapsed || estimated_overflow || (overflow && !allow_trim)) return 0;
    *duration_cs = elapsed;
    return (int)output->length;
}

static int encode_frames(
    const uint8_t *const *samples, int width, int height, int frames, uint8_t *bytes, int capacity,
    int32_t *duration_cs, bool packed
) {
    if (!samples || width <= 0 || height <= 0 || width > kLongEdge || height > kLongEdge ||
        frames <= 0 || frames > kMaxFrames || !bytes || capacity <= 0 || !duration_cs) return -1;

    for (int i = 0; i < frames; ++i) {
        if (!samples[i]) return -1;
    }
    Clip clip = {samples, width, height, frames, packed};
    int source_long_edge = width > height ? width : height;
    size_t source_pixels = (size_t)width * height;
    Quantizer *quantizer = malloc(sizeof(*quantizer));
    uint8_t *previous = malloc(source_pixels);
    uint8_t *indices = malloc(source_pixels);
    GifLzw *lzw = malloc(sizeof(*lzw));
    // Reuse a single scratch frame for the histogram and encoding passes.
    uint8_t *scaled = NULL;
    int length = -1;
    if (quantizer && previous && indices && lzw) {
        int stages = sizeof(ladder) / sizeof(ladder[0]);
        int last_width = 0, last_height = 0, last_fps = 0, occupied = 0;
        int last_colors = 0, colors = 0;
        GifColorType palette[kMaxColors + 1];
        for (int stage = 0; stage < stages; ++stage) {
            Settings settings = ladder[stage];
            // Earlier capture formats keep the same fallback ordering.
            if (settings.long_edge == kLongEdge && source_long_edge <= 640) continue;
            // A source smaller than several rungs only needs one such attempt.
            if (stage > 0 && settings.fps == ladder[stage - 1].fps &&
                settings.colors == ladder[stage - 1].colors &&
                source_long_edge <= settings.long_edge) continue;
            int edge = min_int(settings.long_edge, source_long_edge);
            int output_width = (width * edge + source_long_edge / 2) / source_long_edge;
            int output_height = (height * edge + source_long_edge / 2) / source_long_edge;
            if (output_width == 0) output_width = 1;
            if (output_height == 0) output_height = 1;
            int output_frames = (frames * settings.fps + 9) / 10;
            if ((packed || output_width != width || output_height != height) && !scaled) {
                // Later stages can only reduce the frame dimensions.
                scaled = malloc((size_t)output_width * output_height * 3);
                if (!scaled) {
                    length = -1;
                    break;
                }
            }
            StageFrames stage_frames = {
                &clip, output_width, output_height, output_frames, settings.fps, scaled,
            };
            bool new_histogram = output_width != last_width || output_height != last_height ||
                (!packed && settings.fps != last_fps);
            if (new_histogram) {
                occupied = collect_bins(quantizer, &stage_frames);
                last_width = output_width;
                last_height = output_height;
                last_fps = settings.fps;
            }
            // On packed clips a frame-rate-only fallback keeps the same palette.
            if (new_histogram || settings.colors != last_colors) {
                memset(palette, 0, sizeof(palette));
                colors = build_palette(quantizer, occupied, palette, settings.colors - 1);
                memset(quantizer->lookup, 255, sizeof(quantizer->lookup));
                last_colors = settings.colors;
            }
            Output output = {.bytes = bytes, .capacity = (size_t)capacity};
            length = encode_stage(quantizer, &stage_frames, previous, indices, lzw, palette, colors,
                                  frames * 10, settings, stage == stages - 1, &output, duration_cs);
            if (length != 0) break;
        }
    }
    free(scaled);
    free(lzw);
    free(indices);
    free(previous);
    free(quantizer);
    return length;
}

CHH_EXPORT int chh_gif_encode_frames(
    const uint8_t *const *samples, int width, int height, int frames, uint8_t *bytes, int capacity,
    int32_t *duration_cs
) {
    return encode_frames(samples, width, height, frames, bytes, capacity, duration_cs, false);
}

CHH_EXPORT int chh_gif_encode_prepared_frames(
    const uint8_t *const *samples, int width, int height, int frames, uint8_t *bytes, int capacity,
    int32_t *duration_cs
) {
    return encode_frames(samples, width, height, frames, bytes, capacity, duration_cs, true);
}

CHH_EXPORT int chh_gif_encode(
    const uint8_t *source, int width, int height, int frames, uint8_t *bytes, int capacity,
    int32_t *duration_cs
) {
    if (!source || width <= 0 || height <= 0 || width > kLongEdge || height > kLongEdge ||
        frames <= 0 || frames > kMaxFrames) return -1;
    const uint8_t *samples[kMaxFrames];
    size_t frame_bytes = (size_t)width * height * 3;
    for (int i = 0; i < frames; ++i) samples[i] = source + frame_bytes * i;
    return chh_gif_encode_frames(samples, width, height, frames, bytes, capacity, duration_cs);
}

CHH_EXPORT int chh_gif_encode_prepared(
    const uint8_t *source, int width, int height, int frames, uint8_t *bytes, int capacity,
    int32_t *duration_cs
) {
    if (!source || width <= 0 || height <= 0 || width > kLongEdge || height > kLongEdge ||
        frames <= 0 || frames > kMaxFrames) return -1;
    const uint8_t *samples[kMaxFrames];
    size_t frame_bytes = (size_t)width * height + 2 * ((width + 1) / 2) * ((height + 1) / 2);
    for (int i = 0; i < frames; ++i) samples[i] = source + frame_bytes * i;
    return chh_gif_encode_prepared_frames(samples, width, height, frames, bytes, capacity, duration_cs);
}
