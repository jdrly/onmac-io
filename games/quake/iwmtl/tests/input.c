#include "start.h"
#include "input.h"

enum { SETTLE = 8, SPAWN = 100, TAKEOVER = 8 };

extern cvar_t scr_fov;
static float yaw, pitch;

static void check(qboolean condition, const char *what)
{
    if (condition)
        return;
    fprintf(stderr, "%s failed: yaw %g pitch %g\n", what, yaw, pitch);
    exit(1);
}

static void look(void)
{
    float from[2] = {cl.viewangles[YAW], cl.viewangles[PITCH]};
    Host_Frame(0.05);
    yaw += remainderf(cl.viewangles[YAW] - from[0], 360);
    pitch += cl.viewangles[PITCH] - from[1];
}

static void drag(int right, int down)
{
    SDL_PushEvent(&(SDL_Event){.motion = {.type = SDL_MOUSEMOTION, .xrel = right, .yrel = down}});
}

static void focus(Uint8 event)
{
    SDL_PushEvent(&(SDL_Event){.window = {.type = SDL_WINDOWEVENT, .event = event}});
}

static void escape(void)
{
    for (int release = 0; release < 2; ++release)
        SDL_PushEvent(&(SDL_Event){.key = {.type = release ? SDL_KEYUP : SDL_KEYDOWN, .state = release ? SDL_RELEASED : SDL_PRESSED,
            .keysym = {.scancode = SDL_SCANCODE_ESCAPE, .sym = SDLK_ESCAPE}}});
}

static void turned(float right, float up, const char *what)
{
    float scale = sensitivity.value * tanf(DEG2RAD(r_refdef.basefov) / 2) / tanf(DEG2RAD(scr_fov.value) / 2);
    check(fabsf(yaw + right * m_yaw.value * scale) < 0.001f && fabsf(pitch + up * m_pitch.value * scale) < 0.001f, what);
    yaw = pitch = 0;
}

static void trackpad(void)
{
    drag(10, -10);
    look();
    turned(10, 10, "trackpad without a mouse");
}

static void mouse(void)
{
    plug();
    check(listening(), "connected mouse");
    for (int step = 0; step < 10; ++step) {
        slide(0.25f, 0.125f);
        slide(0.0625f, 0);
        look();
    }
    turned(3.125f, 1.25f, "fractions");
    slide(0, -40);
    look();
    turned(0, -40, "looking down");
    for (int step = 0; step < 3 * TAKEOVER; ++step) {
        drag(5, 5);
        if (step % 3)
            slide(4, -4);
        look();
    }
    turned(4 * 2 * TAKEOVER, -4 * 2 * TAKEOVER, "one source for a moving mouse");
}

static void idle(void)
{
    for (int step = 1; step < TAKEOVER; ++step) {
        drag(3, 0);
        look();
    }
    turned(0, 0, "late events of a mouse");
    for (int step = 0; step < 4; ++step) {
        drag(3, 0);
        look();
    }
    turned(12, 0, "trackpad beside an idle mouse");
    drag(3, 0);
    slide(7, 0);
    look();
    turned(7, 0, "back to the mouse");
    drag(3, 0);
    look();
    turned(0, 0, "mouse kept");
}

static void zoom(void)
{
    Cbuf_AddText("zoom_speed 0; +zoom\n");
    for (int frame = 0; frame < SETTLE; ++frame)
        look();
    check(r_refdef.basefov < scr_fov.value / 2, "zoom");
    slide(16, 16);
    look();
    turned(16, 16, "zoomed view");
    Cbuf_AddText("-zoom\n");
    for (int frame = 0; frame < SETTLE; ++frame)
        look();
}

static void menu(void)
{
    slide(50, 50);
    escape();
    look();
    check(key_dest == key_menu, "opened menu");
    slide(50, 50);
    look();
    slide(50, 50);
    escape();
    look();
    check(key_dest == key_game, "closed menu");
    turned(0, 0, "motion around the menu");
    slide(2, 2);
    look();
    turned(2, 2, "after the menu");
}

static void background(void)
{
    slide(50, 50);
    focus(SDL_WINDOWEVENT_FOCUS_LOST);
    look();
    slide(50, 50);
    drag(50, 50);
    look();
    slide(50, 50);
    drag(50, 50);
    focus(SDL_WINDOWEVENT_FOCUS_GAINED);
    look();
    turned(0, 0, "motion in the background");
    slide(2, 2);
    look();
    turned(2, 2, "after the background");
}

static void restart(void)
{
    Cbuf_AddText("vid_width 700; vid_restart\n");
    slide(50, 50);
    look();
    turned(0, 0, "motion during a restart");
    slide(2, 2);
    look();
    turned(2, 2, "after a restart");
}

static void hotplug(void)
{
    slide(50, 50);
    unplug();
    check(!listening(), "removed mouse");
    look();
    turned(0, 0, "motion of a removed mouse");
    trackpad();
    drag(50, 50);
    plug();
    slide(6, 6);
    look();
    turned(6, 6, "reconnected mouse");
}

int main(int argc, char **argv)
{
    if (!start(argc, argv))
        return 1;
    Cbuf_AddText("map start\n");
    for (int frame = 0; frame < SPAWN && !(cls.signon == SIGNONS && cl.worldmodel); ++frame)
        Host_Frame(0.05);
    check(cls.signon == SIGNONS, "map");
    key_dest = key_game;
    IN_Activate();
    unplug();
    for (int frame = 0; frame < SETTLE; ++frame)
        Host_Frame(0.05);
    trackpad();
    mouse();
    idle();
    zoom();
    menu();
    background();
    restart();
    hotplug();
    finish();
    check(stopped(), "stopped mouse");
    printf("mouse input passed\n");
    return parms.errstate;
}
