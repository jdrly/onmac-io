#include "video.h"
#include "../metal.h"
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <objc/runtime.h>

static IMP next_drawable;
static qboolean available = true;
static int scale = 1;

static id<CAMetalDrawable> vend(CAMetalLayer *layer, SEL selector)
{
    if (!available)
        return nil;
    CGSize size = layer.drawableSize;
    layer.drawableSize = CGSizeMake(vid.width * scale, vid.height * scale);
    id<CAMetalDrawable> drawable = ((id<CAMetalDrawable> (*)(id, SEL))next_drawable)(layer, selector);
    layer.drawableSize = size;
    return drawable;
}

qboolean windowed(void)
{
    metal_store_depth = true;
    if (!next_drawable)
        next_drawable = method_setImplementation(
            class_getInstanceMethod([CAMetalLayer class], @selector(nextDrawable)), (IMP)vend);
    return (SDL_GetWindowFlags(VID_GetWindow()) & SDL_WINDOW_METAL) != 0;
}

void set_drawable(qboolean value) { available = value; }
void set_scale(int value) { scale = value; }

size_t allocated(void)
{
    return windowed() ? 0 : MTLCreateSystemDefaultDevice().currentAllocatedSize;
}

qboolean check_pixels(void)
{
    static const struct {
        float x, y;
        qboolean inside;
    } points[] = {{0.5, 0.5, true}, {0.7, 0.3, true}, {0.3, 0.3, true}, {0.7, 0.7, false}, {0.01, 0.01, false}};
    size_t pixels = (size_t)vid.width * vid.height;
    byte *rgb = malloc(pixels * 3);
    float *depth = malloc(pixels * sizeof(*depth));
    qboolean ok = IW_BeginFrame(vid.width, vid.height);
    IW_EndFrame(false);
    ok = ok && IW_ReadRGB(rgb, vid.width, vid.height) && Metal_ReadDepth(depth);
    for (size_t i = 0; ok && i < Q_COUNTOF(points); ++i) {
        size_t x = points[i].x * vid.width, y = points[i].y * vid.height;
        const byte *color = &rgb[(y * vid.width + x) * 3];
        float z = depth[(vid.height - 1 - y) * vid.width + x];
        printf("pixel %zu,%zu color %d,%d,%d depth %g\n", x, y, color[0], color[1], color[2], z);
        ok = color[0] == (points[i].inside ? 255 : 0) && !color[1] && color[2] == (points[i].inside ? 0 : 255) &&
            z == (points[i].inside ? 0.5f : 0);
    }
    free(rgb);
    free(depth);
    return ok;
}
