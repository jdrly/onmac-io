#include "video.h"
#include "../null.h"

static int scale = 1;

void SDL_GetWindowSizeInPixels(SDL_Window *window, int *width, int *height)
{
    SDL_GetWindowSize(window, width, height);
    *width *= scale;
    *height *= scale;
}

qboolean windowed(void) { return true; }
void set_drawable(qboolean available) { null_drawable = available; }
size_t allocated(void) { return 0; }
qboolean in_space(void) { return false; }
qboolean fills_screen(void) { return false; }

void set_scale(int value)
{
    SDL_Event event = {.window = {.type = SDL_WINDOWEVENT, .event = SDL_WINDOWEVENT_SIZE_CHANGED}};
    int width, height;
    scale = value;
    SDL_PushEvent(&event);
    Host_Frame(0.05);
    SDL_GetWindowSize(VID_GetWindow(), &width, &height);
    if (vid.width != width * scale || vid.height != height * scale)
        ++iw.errors;
}

static void warn(void)
{
    null_draw = NULL;
    Con_Printf("mid-frame warning\n");
}

static void fail(void)
{
    null_draw = NULL;
    Draw_Fill(0, 0, 8, 8, 0, 1);
    Host_Error("mid-frame");
}

qboolean check_pixels(void)
{
    unsigned frames = iw.frames, presented = iw.presented, nested = iw.nested;
    null_draw = warn;
    Host_Frame(0.05);
    if (iw.nested != nested + 1 || iw.frames != frames + 1 || iw.presented != presented + 1)
        return false;
    null_draw = fail;
    Host_Frame(0.05);
    return !iw.in_frame && iw.nested == nested + 2 && iw.frames == frames + 2 && iw.presented == presented + 1;
}
