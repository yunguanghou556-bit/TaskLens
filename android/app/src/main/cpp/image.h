#pragma once
#include <stdint.h>

// Returns a suggested JPEG quality, or 0 if the original must be retained.
extern "C" int prepare_rgba(uint8_t *pixels, uint32_t width, uint32_t height, uint32_t stride);
