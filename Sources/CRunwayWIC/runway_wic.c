#ifdef _WIN32
#define COBJMACROS
#define INITGUID
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <objbase.h>
#include <wincodec.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include "runway_wic.h"

#define RELEASE(p) do { if (p) IUnknown_Release((IUnknown *)(p)); } while (0)

static IWICImagingFactory *factory(HRESULT *com) {
    // Any thread may ask. One already in a single-threaded apartment
    // (the UI's) stays there: RPC_E_CHANGED_MODE.
    *com = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    IWICImagingFactory *f = NULL;
    if (FAILED(CoCreateInstance(&CLSID_WICImagingFactory, NULL, CLSCTX_INPROC_SERVER, &IID_IWICImagingFactory, (void **)&f))) f = NULL;
    return f;
}
static void done(IWICImagingFactory *f, HRESULT com) {
    RELEASE(f);
    if (SUCCEEDED(com)) CoUninitialize();
}

static void swap_red_blue(uint8_t *p, size_t pixels) {
    for (size_t i = 0; i < pixels; i++, p += 4) { uint8_t t = p[0]; p[0] = p[2]; p[2] = t; }
}

static int transparent(IWICImagingFactory *f, const WICPixelFormatGUID *format, const uint8_t *pixels, size_t count) {
    IWICComponentInfo *info = NULL;
    IWICPixelFormatInfo2 *pixel = NULL;
    BOOL yes = -1;
    if (SUCCEEDED(IWICImagingFactory_CreateComponentInfo(f, format, &info)) &&
        SUCCEEDED(IWICComponentInfo_QueryInterface(info, &IID_IWICPixelFormatInfo2, (void **)&pixel)) &&
        FAILED(IWICPixelFormatInfo2_SupportsTransparency(pixel, &yes))) yes = -1;
    RELEASE(pixel);
    RELEASE(info);
    // Palettes hold their transparency apart from the format.
    if (yes == 1) return 1;
    for (size_t i = 0; i < count; i++) if (pixels[i * 4 + 3] != 255) return 1;
    return 0;
}

int runway_wic_decode(const uint8_t *data, size_t size, uint8_t **rgba, int *width, int *height, int *has_alpha) {
    *rgba = NULL;
    if (!data || !size || size > UINT_MAX) return 0;
    HRESULT com;
    IWICImagingFactory *f = factory(&com);
    IWICStream *stream = NULL;
    IWICBitmapDecoder *decoder = NULL;
    IWICBitmapFrameDecode *frame = NULL;
    IWICFormatConverter *converter = NULL;
    WICPixelFormatGUID format;
    UINT w = 0, h = 0;
    if (f && SUCCEEDED(IWICImagingFactory_CreateStream(f, &stream)) &&
        SUCCEEDED(IWICStream_InitializeFromMemory(stream, (BYTE *)data, (DWORD)size)) &&
        SUCCEEDED(IWICImagingFactory_CreateDecoderFromStream(f, (IStream *)stream, NULL, WICDecodeMetadataCacheOnDemand, &decoder)) &&
        SUCCEEDED(IWICBitmapDecoder_GetFrame(decoder, 0, &frame)) &&
        SUCCEEDED(IWICBitmapFrameDecode_GetPixelFormat(frame, &format)) &&
        SUCCEEDED(IWICImagingFactory_CreateFormatConverter(f, &converter)) &&
        SUCCEEDED(IWICFormatConverter_Initialize(converter, (IWICBitmapSource *)frame, &GUID_WICPixelFormat32bppBGRA,
                                                 WICBitmapDitherTypeNone, NULL, 0, WICBitmapPaletteTypeCustom)) &&
        SUCCEEDED(IWICFormatConverter_GetSize(converter, &w, &h)) && w && h && (uint64_t)w * h * 4 <= UINT_MAX) {
        uint8_t *out = malloc((size_t)w * h * 4);
        if (out && SUCCEEDED(IWICFormatConverter_CopyPixels(converter, NULL, w * 4, w * h * 4, out))) {
            *has_alpha = transparent(f, &format, out, (size_t)w * h);
            swap_red_blue(out, (size_t)w * h);
            *rgba = out;
            *width = (int)w;
            *height = (int)h;
        } else free(out);
    }
    RELEASE(converter);
    RELEASE(frame);
    RELEASE(decoder);
    RELEASE(stream);
    done(f, com);
    return *rgba != NULL;
}

int runway_wic_encode(const uint8_t *rgba, int width, int height, int has_alpha, runway_wic_format format, double quality,
                      uint8_t **data, size_t *size) {
    *data = NULL;
    if (!rgba || width <= 0 || height <= 0 || (uint64_t)width * height * 4 > UINT_MAX) return 0;
    const GUID *container = format == RUNWAY_WIC_JPEG ? &GUID_ContainerFormatJpeg : format == RUNWAY_WIC_TIFF ? &GUID_ContainerFormatTiff
                          : format == RUNWAY_WIC_BMP ? &GUID_ContainerFormatBmp : &GUID_ContainerFormatPng;
    size_t pixels = (size_t)width * height;
    uint8_t *bgra = malloc(pixels * 4);
    if (!bgra) return 0;
    memcpy(bgra, rgba, pixels * 4);
    swap_red_blue(bgra, pixels);
    HRESULT com;
    IWICImagingFactory *f = factory(&com);
    IStream *stream = NULL;
    IWICBitmap *bitmap = NULL;
    IWICBitmapEncoder *encoder = NULL;
    IWICBitmapFrameEncode *frame = NULL;
    IPropertyBag2 *options = NULL;
    IWICFormatConverter *converter = NULL;
    if (f && SUCCEEDED(CreateStreamOnHGlobal(NULL, TRUE, &stream)) &&
        SUCCEEDED(IWICImagingFactory_CreateBitmapFromMemory(f, width, height, &GUID_WICPixelFormat32bppBGRA, width * 4, (UINT)(pixels * 4), bgra, &bitmap)) &&
        SUCCEEDED(IWICImagingFactory_CreateEncoder(f, container, NULL, &encoder)) &&
        SUCCEEDED(IWICBitmapEncoder_Initialize(encoder, stream, WICBitmapEncoderNoCache)) &&
        SUCCEEDED(IWICBitmapEncoder_CreateNewFrame(encoder, &frame, &options))) {
        if (format == RUNWAY_WIC_JPEG && options) {
            PROPBAG2 name = {0};
            name.pstrName = L"ImageQuality";
            VARIANT value = {0};
            value.vt = VT_R4;
            value.fltVal = (float)(quality < 0 ? 0 : quality > 1 ? 1 : quality);
            IPropertyBag2_Write(options, 1, &name, &value);
        }
        // The encoder answers with the nearest format it can store.
        WICPixelFormatGUID stored = has_alpha && format != RUNWAY_WIC_JPEG ? GUID_WICPixelFormat32bppBGRA : GUID_WICPixelFormat24bppBGR;
        STATSTG stat;
        HGLOBAL memory;
        if (SUCCEEDED(IWICBitmapFrameEncode_Initialize(frame, options)) &&
            SUCCEEDED(IWICBitmapFrameEncode_SetSize(frame, width, height)) &&
            SUCCEEDED(IWICBitmapFrameEncode_SetPixelFormat(frame, &stored)) &&
            SUCCEEDED(IWICImagingFactory_CreateFormatConverter(f, &converter)) &&
            SUCCEEDED(IWICFormatConverter_Initialize(converter, (IWICBitmapSource *)bitmap, &stored, WICBitmapDitherTypeNone, NULL, 0, WICBitmapPaletteTypeCustom)) &&
            SUCCEEDED(IWICBitmapFrameEncode_WriteSource(frame, (IWICBitmapSource *)converter, NULL)) &&
            SUCCEEDED(IWICBitmapFrameEncode_Commit(frame)) && SUCCEEDED(IWICBitmapEncoder_Commit(encoder)) &&
            SUCCEEDED(IStream_Stat(stream, &stat, STATFLAG_NONAME)) && SUCCEEDED(GetHGlobalFromStream(stream, &memory))) {
            const void *bytes = GlobalLock(memory);
            uint8_t *out = bytes ? malloc((size_t)stat.cbSize.QuadPart) : NULL;
            if (out) {
                memcpy(out, bytes, (size_t)stat.cbSize.QuadPart);
                *data = out;
                *size = (size_t)stat.cbSize.QuadPart;
            }
            if (bytes) GlobalUnlock(memory);
        }
    }
    RELEASE(converter);
    RELEASE(options);
    RELEASE(frame);
    RELEASE(encoder);
    RELEASE(bitmap);
    RELEASE(stream);
    done(f, com);
    free(bgra);
    return *data != NULL;
}

void runway_wic_free(uint8_t *memory) { free(memory); }
#else
typedef int runway_wic_unused;
#endif
