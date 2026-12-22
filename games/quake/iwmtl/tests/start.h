#include "quakedef.h"

static quakeparms_t parms = {.basedir = ".", .memsize = 64 << 20};

static qboolean start(int argc, char **argv)
{
    parms.argc = argc;
    parms.argv = argv;
    host_parms = &parms;
    COM_InitArgv(argc, argv);
    if (SDL_Init(0) < 0)
        return false;
    Sys_Init();
    parms.membase = malloc(parms.memsize);
    if (!parms.membase)
        return false;
    Host_Init();
    return host_initialized && cls.state != ca_dedicated && !strcmp(SDL_GetCurrentVideoDriver(), getenv("SDL_VIDEODRIVER"));
}

static void finish(void)
{
    Host_Shutdown();
    SDL_Quit();
    free(parms.membase);
}
