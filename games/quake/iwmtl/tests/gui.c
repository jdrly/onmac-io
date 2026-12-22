#include "start.h"
#include "gui.h"

enum { SETTLE = 8, SPAWN = 100, WARM = 8, TIMED = 40 };

extern char scr_centerstring[];
extern float scr_centertime_off;
extern int m_main_cursor, m_main_mods, m_singleplayer_cursor, m_singleplayer_showlevels, m_skill_cursor;
int Key_StringToKeynum(const char *name);
void VID_RecalcInterfaceSize(void);
static int density = 1;

static void run(int frames)
{
    while (frames--)
        Host_Frame(0.05);
}

static void scale(int value)
{
    int width, height;
    SDL_GetWindowSize(VID_GetWindow(), &width, &height);
    density = value;
    vid.width = width * density;
    vid.height = height * density;
    vid.resized = false;
    vid.recalc_refdef = true;
    VID_RecalcInterfaceSize();
}

static qboolean spawned(void)
{
    return cls.state == ca_connected && cls.signon == SIGNONS && cl.worldmodel;
}

static qboolean load(const char *name)
{
    Cbuf_AddText(va("map %s\n", name));
    run(1);
    for (int frame = 0; frame < SPAWN && !spawned(); ++frame)
        run(1);
    run(SETTLE);
    return spawned();
}

static void press(const char *name)
{
    int key = Key_StringToKeynum(name);
    if (key < 0)
        Sys_Error("unknown key: %s", name);
    Key_Event(key, true);
    Key_Event(key, false);
}

static void point(const char *step, qboolean click)
{
    int x, y;
    if (sscanf(step, "%d %d", &x, &y) != 2)
        Sys_Error("bad step: %s", step);
    SDL_PushEvent(&(SDL_Event){.motion = {.type = SDL_MOUSEMOTION, .x = x, .y = y}});
    for (int release = 0; click && release < 2; ++release)
        SDL_PushEvent(&(SDL_Event){.button = {.type = release ? SDL_MOUSEBUTTONUP : SDL_MOUSEBUTTONDOWN, .button = SDL_BUTTON_LEFT,
            .state = release ? SDL_RELEASED : SDL_PRESSED, .x = x, .y = y}});
    Sys_SendKeyEvents();
}

static void set_hud(const char *step)
{
    unsigned items;
    int stats[] = {STAT_ACTIVEWEAPON, STAT_HEALTH, STAT_ARMOR, STAT_AMMO, STAT_SHELLS, STAT_NAILS, STAT_ROCKETS, STAT_CELLS};
    int used, next;
    if (sscanf(step, "%u%n", &items, &used) != 1)
        Sys_Error("bad step: %s", step);
    cl.items = items;
    for (unsigned i = 0; i < Q_COUNTOF(stats); ++i, used += next)
        if (sscanf(step + used, "%d%n", &cl.stats[stats[i]], &next) != 1)
            Sys_Error("bad step: %s", step);
    memset(cl.item_gettime, 0, sizeof(cl.item_gettime));
    cl.stats[STAT_MONSTERS] = 3;
    cl.stats[STAT_TOTALMONSTERS] = 17;
    cl.stats[STAT_SECRETS] = 1;
    cl.stats[STAT_TOTALSECRETS] = 4;
}

static void refresh(void)
{
    host_frametime = 0;
    realtime = key_blinktime = cl.last_received_message = 10;
    cl.time = cl.oldtime = 10;
    cl.faceanimtime = 0;
    Con_ClearNotify();
    SCR_UpdateScreen();
}

static void window(void)
{
    IW_BeginFrame(vid.width, vid.height);
    Draw_Set2D();
    Draw_SetCanvas(CANVAS_MENU);
    Draw_SetClipRect(40, 20, 90, 50);
    Draw_String(100, 32, "clipped to a window");
    Draw_Fill(20, 40, 300, 100, 200, 1);
    Draw_ResetClipping();
    Draw_Fill(200, 60, 40, 20, 120, 1);
    Draw_Flush();
    IW_EndFrame(true);
}

static qboolean shoot(const char *name, void (*draw)(void))
{
    size_t size = (size_t)vid.width * vid.height * 3;
    byte *rgb = malloc(size);
    double now = realtime;
    draw();
    qboolean ok = rgb && IW_ReadRGB(rgb, vid.width, vid.height);
    if (ok)
        COM_WriteFile(name, rgb, size);
    realtime = now;
    free(rgb);
    return ok;
}

static void bench(FILE *json)
{
    double now = realtime;
    unsigned writes = iw.writes, built = iw.pipelines + iw.samplers;
    fprintf(json, "\"times\":[");
    for (int frame = 0; frame < WARM + TIMED; ++frame) {
        Uint64 start = SDL_GetPerformanceCounter();
        refresh();
        double cpu = (SDL_GetPerformanceCounter() - start) * 1000.0 / SDL_GetPerformanceFrequency();
        if (frame >= WARM)
            fprintf(json, "%s[%.6f,%.6f]", frame > WARM ? "," : "", cpu, gpu_time() * 1000);
    }
    realtime = now;
    fprintf(json, "],\"rewritten\":%u,\"rebuilt\":%u,", iw.writes - writes, iw.pipelines + iw.samplers - built);
}

static const char *bound(const char *name)
{
    const char *command = keybindings[Key_StringToKeynum(name)];
    return command ? command : "";
}

static void report(FILE *json)
{
    fprintf(json, "\"errors\":%u,\"live\":%u,\"writes\":%u,\"built\":%u,\"batches\":%u,\"quads\":%u,\"clips\":%u,\"streamed\":%zu,"
        "\"size\":[%d,%d],\"state\":%d,\"main\":%d,\"mods\":%d,\"single\":%d,\"levels\":%d,\"skill\":%d,\"chosen\":%g,\"map\":\"%s\","
        "\"custom\":%d,\"font\":%g,\"centered\":%d,\"binds\":[\"%s\",\"%s\",\"%s\"]", iw.errors, iw.live, iw.writes, iw.pipelines + iw.samplers, iw.batches, iw.quads, iw.clips, iw.streamed, vid.width,
        vid.height, key_dest == key_menu ? (int)m_state : 0, m_main_cursor, m_main_mods, m_singleplayer_cursor, m_singleplayer_showlevels,
        m_skill_cursor, skill.value, spawned() ? cl.mapname : "", custom_conchars, scr_usekfont.value,
        *scr_centerstring && scr_centertime_off > 0, bound("x"), bound("y"), bound("z"));
}

int main(int argc, char **argv)
{
    char step[256];
    if (!start(argc, argv))
        return 1;
    FILE *script = fopen("script.txt", "r"), *json = fopen("report.json", "w");
    if (!script || !json)
        return 1;
    prepare();
    run(SETTLE);
    qboolean ok = true;
    for (int count = 0; ok && fgets(step, sizeof(step), script); ++count) {
        step[strcspn(step, "\n")] = 0;
        fprintf(json, "%s{", count ? ",\n" : "[");
        if (!strncmp(step, "map ", 4))
            ok = load(step + 4);
        else if (!strncmp(step, "scale ", 6))
            scale(atoi(step + 6));
        else if (!strncmp(step, "key ", 4))
            press(step + 4);
        else if (!strncmp(step, "mouse ", 6))
            point(step + 6, false);
        else if (!strncmp(step, "click ", 6))
            point(step + 6, true);
        else if (!strncmp(step, "hud ", 4))
            set_hud(step + 4);
        else if (!strncmp(step, "center ", 7))
            SCR_CenterPrint(LOC_GetString(step + 7));
        else if (!strncmp(step, "shot ", 5))
            ok = shoot(step + 5, refresh);
        else if (!strncmp(step, "window ", 7))
            ok = shoot(step + 7, window);
        else if (!strcmp(step, "bench"))
            bench(json);
        else if (!strncmp(step, "wait ", 5))
            run(atoi(step + 5));
        else {
            Cbuf_AddText(va("%s\n", step));
            run(SETTLE);
        }
        report(json);
        if (!strncmp(step, "shot ", 5) || !strncmp(step, "window ", 7))
            report_draws(json);
        fprintf(json, "}");
    }
    fprintf(json, "]\n");
    fclose(json);
    fclose(script);
    finish();
    printf("gui steps finished live=%u errors=%u\n", iw.live, iw.errors);
    return !ok || !IW_Finish() || parms.errstate;
}
