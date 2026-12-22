#include "start.h"
#include "video.h"
#include "../gpu.h"

enum { CYCLES = 20, SETTLE = 4 };

extern cvar_t vid_desktopfullscreen;
static qboolean spaces;

static void check(qboolean condition, const char *what)
{
    if (condition)
        return;
    fprintf(stderr, "%s failed: %dx%d frames=%u presented=%u missed=%u nested=%u live=%u errors=%u\n", what,
        vid.width, vid.height, iw.frames, iw.presented, iw.missed, iw.nested, iw.live, iw.errors);
    exit(1);
}

static void run(int frames)
{
    while (frames--)
        Host_Frame(0.05);
}

static qboolean sized(void)
{
    int width, height;
    SDL_GetWindowSizeInPixels(VID_GetWindow(), &width, &height);
    return vid.width == width && vid.height == height;
}

static qboolean fullscreen(void)
{
    return (SDL_GetWindowFlags(VID_GetWindow()) & SDL_WINDOW_FULLSCREEN) != 0;
}

static void check_mode(qboolean full, const char *what)
{
    check(fullscreen() == full && sized() && !iw.errors, what);
    if (!spaces)
        return;
    Uint32 flags = SDL_GetWindowFlags(VID_GetWindow());
    check(in_space() == full && !vid_desktopfullscreen.value && !(flags & SDL_WINDOW_KEYBOARD_GRABBED), what);
    check(!full || ((flags & SDL_WINDOW_FULLSCREEN_DESKTOP) == SDL_WINDOW_FULLSCREEN_DESKTOP && fills_screen()), what);
}

static void toggle(qboolean full)
{
    VID_Toggle();
    run(SETTLE);
    check_mode(full, "fullscreen toggle");
}

static void startup(void)
{
    check_mode(true, "startup in a Space");
    unsigned presented = iw.presented;
    run(SETTLE);
    check(iw.presented > presented, "presentation in a Space");
    toggle(false);
}

static void presentation(qboolean window)
{
    unsigned live = iw.live, frames = iw.frames, presented = iw.presented, missed = iw.missed;
    set_drawable(false);
    run(SETTLE);
    set_drawable(true);
    check(iw.frames == frames + SETTLE && iw.presented == presented && iw.missed == missed + SETTLE, "missing drawable");
    missed = iw.missed;
    scr_skipupdate = true;
    run(SETTLE);
    scr_skipupdate = false;
    check(iw.presented == presented && iw.missed == missed, "skipped presentation");
    set_scale(2);
    run(SETTLE);
    set_scale(1);
    run(SETTLE);
    check((iw.presented > presented) == window, "drawable scale");
    check(sized() && iw.live == live && !iw.errors, "presentation");
}

static void nesting(void)
{
    unsigned frames = iw.frames, nested = iw.nested;
    check(IW_BeginFrame(vid.width, vid.height), "frame");
    SCR_UpdateScreen();
    Con_Printf("warning inside an open frame\n");
    IW_EndFrame(false);
    check(iw.nested == nested + 2 && iw.frames == frames + 1 && !iw.errors, "nested frame");
}

static void resize(void)
{
    unsigned live = iw.live;
    SDL_SetWindowSize(VID_GetWindow(), 900, 640);
    run(1);
    check(sized() && iw.live == live + 1, "resize in flight");
    run(SETTLE);
    check(iw.live == live && !iw.errors, "resize");
}

static void restart(void)
{
    static const struct {
        int width, height;
        const char *settings;
    } modes[] = {
        {640, 480, "vid_borderless 0"},
        {800, 600, "vid_borderless 1"},
        {960, 620, "vid_borderless 0; vid_vsync 1"},
        {720, 540, "vid_vsync 0"},
    };
    unsigned live = iw.live;
    size_t bytes[Q_COUNTOF(modes)] = {0};
    for (int cycle = 0; cycle < CYCLES; ++cycle) {
        int mode = cycle % Q_COUNTOF(modes);
        Cbuf_AddText(va("vid_width %d; vid_height %d; %s; vid_restart\n", modes[mode].width, modes[mode].height,
            modes[mode].settings));
        run(SETTLE);
        int width, height;
        SDL_GetWindowSize(VID_GetWindow(), &width, &height);
        check(width == modes[mode].width && height == modes[mode].height && sized(), "restart size");
        check(iw.live == live && !iw.errors, "restart");
        if (!bytes[mode])
            bytes[mode] = allocated();
        check(allocated() <= bytes[mode] + bytes[mode] / 20, "restart memory");
        check(check_pixels(), "restart pixels");
        run(SETTLE);
    }
    if (!spaces)
        Cvar_Set("vid_desktopfullscreen", "1");
    for (int half = 0; half < 4; ++half) {
        toggle(!(half & 1));
        check(iw.live == live, "fullscreen toggle");
    }
}

int main(int argc, char **argv)
{
    if (!start(argc, argv))
        return 1;
    qboolean window = windowed();
    spaces = COM_CheckParm("-fullscreen") != 0;
    run(SETTLE);
    for (int ring = 0; ring < IW_FRAMES; ++ring)
        check(check_pixels(), "pixels");
    run(SETTLE);
    if (spaces)
        startup();
    presentation(window);
    nesting();
    resize();
    restart();
    unsigned live = iw.live;
    finish();
    printf("%d restarts frames=%u presented=%u missed=%u nested=%u running=%u live=%u errors=%u\n", CYCLES, iw.frames,
        iw.presented, iw.missed, iw.nested, live, iw.live, iw.errors);
    return !IW_Finish() || parms.errstate;
}
