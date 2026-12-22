#include "video.h"
#include "../metal.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <objc/runtime.h>
#include "SDL_syswm.h"

static IMP next_drawable;
static qboolean available = true;
static int scale = 1;
static CGSize natural;

static id<CAMetalDrawable> vend(CAMetalLayer *layer, SEL selector)
{
    if (!available)
        return nil;
    CGSize size = natural = layer.drawableSize;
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

static NSWindow *cocoa(void)
{
    SDL_SysWMinfo info;
    SDL_VERSION(&info.version);
    return SDL_GetWindowWMInfo(VID_GetWindow(), &info) ? info.info.cocoa.window : nil;
}

qboolean in_space(void)
{
    return (cocoa().styleMask & NSWindowStyleMaskFullScreen) != 0;
}

qboolean fills_screen(void)
{
    NSWindow *window = cocoa();
    NSView *content = window.contentView;
    CGSize pixels = [content convertSizeToBacking:content.bounds.size];
    return content.bounds.size.width == window.screen.frame.size.width && pixels.width == vid.width && pixels.height == vid.height &&
        CGSizeEqualToSize(natural, pixels);
}

qboolean check_pixels(void)
{
    static const struct {
        float x, y;
        qboolean inside;
    } points[] = {{0.5, 0.5, true}, {0.7, 0.3, true}, {0.3, 0.3, true}, {0.7, 0.7, false}, {0.01, 0.01, false}};
    static const glvert_t vertices[] = {
        {.pos = {0, 0.5, 0.5}, .styles = ~0u}, {.pos = {0.5, -0.5, 0.5}, .styles = ~0u},
        {.pos = {-0.5, -0.5, 0.5}, .styles = ~0u},
    };
    static const uint32_t indices[] = {0, 1, 2};
    static const byte white[] = {255, 255, 255, 255}, red[] = {128, 0, 0, 255};
    static const float identity[16] = {[0] = 1, [5] = 1, [10] = 1, [15] = 1};
    static const iw_instance instance = {.world = {[0] = 1, [5] = 1, [10] = 1}};
    static const bmodel_draw_indirect_t command = {3, 1};
    static const iw_call call = {.count = 1, .alpha = 1};
    static const gpulightbuffer_t lights;
    static const byte vis;
    const vrect_t rect = {.width = vid.width, .height = vid.height};
    uint32_t brush = IW_Buffer(IW_VERTICES, sizeof(vertices), vertices);
    uint32_t order = IW_Buffer(IW_INDICES, sizeof(indices), indices);
    uint32_t commands = IW_Buffer(IW_STORAGE, sizeof(command), &command);
    uint32_t image = IW_Texture(IW_TEXTURE, 1, 1, 1, 1), light = IW_Texture(IW_TEXTURE, 1, 1, 1, 1);
    IW_WriteTexture(image, 0, 0, white);
    IW_WriteTexture(light, 0, 0, red);
    size_t pixels = (size_t)vid.width * vid.height;
    byte *rgb = malloc(pixels * 3);
    float *depth = malloc(pixels * sizeof(*depth));
    qboolean ok = IW_BeginFrame(vid.width, vid.height);
    IW_PrepareBrushes(&(iw_brushes){
        .vertices = brush, .indices = order, .commands = commands, .lightmap = light, .vis = &vis, .vis_size = 1,
        .instances = &instance, .instance_count = 1, .calls = &call, .skins = &(iw_skin){image}, .call_count = 1,
        .lights = &lights,
    });
    IW_BeginView(&rect, identity, &lights, false);
    IW_DrawBrushes(IW_SOLID, 0, 1);
    IW_EndView();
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
    IW_Release(brush);
    IW_Release(order);
    IW_Release(commands);
    IW_Release(image);
    IW_Release(light);
    free(rgb);
    free(depth);
    return ok;
}
