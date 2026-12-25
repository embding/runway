// Image files on Windows through the Windows Imaging Component: whatever
// codecs the system has (PNG, JPEG, GIF, TIFF, BMP, ICO; WebP, HEIF and AVIF
// where installed). Pixels are RGBA8, not premultiplied, rows packed.
#pragma once
#ifdef _WIN32
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// The first frame's pixels, for runway_wic_free. Returns 0 if it can't be read.
int runway_wic_decode(const uint8_t *data, size_t size, uint8_t **rgba, int *width, int *height, int *has_alpha);

typedef enum { RUNWAY_WIC_PNG, RUNWAY_WIC_JPEG, RUNWAY_WIC_TIFF, RUNWAY_WIC_BMP } runway_wic_format;
/// The encoded file, for runway_wic_free. `quality` (0…1) is JPEG's.
int runway_wic_encode(const uint8_t *rgba, int width, int height, int has_alpha, runway_wic_format format, double quality,
                      uint8_t **data, size_t *size);
void runway_wic_free(uint8_t *memory);

#ifdef __cplusplus
}
#endif
#endif
