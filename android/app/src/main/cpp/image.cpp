#include "image.h"

namespace {
int percentile(const uint32_t *histogram, uint32_t target) {
    uint32_t sum = 0;
    for (int i = 0; i < 256; ++i) {
        sum += histogram[i];
        if (sum >= target) return i;
    }
    return 255;
}
}

// Sample luminance for robust contrast and preserve high-contrast text.
// Apply a bounded tone curve only to flat images. Never flatten transparency.
int prepare_rgba(uint8_t *pixels, uint32_t w, uint32_t h, uint32_t stride) {
    if (!pixels || !w || !h || w > 4096 || h > 4096 || stride < w*4 || stride > 65536) return 0;
    uint32_t hist[256] = {};
    uint32_t count = 0;
    for (uint32_t y = 0; y < h; ++y) {
        const auto *p = pixels + y*stride;
        for (uint32_t x = 0; x < w; ++x, p += 4) {
            if (p[3] != 255) return 0;
            if ((x|y) & 1) continue;
            ++hist[(77*p[0] + 150*p[1] + 29*p[2]) >> 8];
            ++count;
        }
    }
    int low = percentile(hist, (count+99)/100);
    int high = percentile(hist, count-count/100);
    int range = high-low;
    if (range >= 24 && range < 140) {
        uint8_t lut[256];
        int middle = (low+high)/2;
        for (int i = 0; i < 256; ++i) {
            int delta = (i-middle)/6;
            if (delta > 12) delta = 12;
            if (delta < -12) delta = -12;
            int value = i+delta;
            lut[i] = static_cast<uint8_t>(value < 0 ? 0 : value > 255 ? 255 : value);
        }
        for (uint32_t y = 0; y < h; ++y) {
            auto *p = pixels + y*stride;
            for (uint32_t x = 0; x < w; ++x, p += 4) {
                for (int c = 0; c < 3; ++c) p[c] = lut[p[c]];
            }
        }
    }
    return range >= 140 ? 90 : 85;
}
