#ifndef APPLAUNCHER_HANDOVER_H
#define APPLAUNCHER_HANDOVER_H

#include <stdlib.h>
#include <unistd.h>

static inline int applauncher_is_window(void)
{
    const char *launcher = getenv("APPLAUNCHER_EXECUTABLE");
    return launcher && *launcher;
}

static inline int applauncher_play(char *const argv[])
{
    const char *launcher = getenv("APPLAUNCHER_EXECUTABLE");

    if (!launcher || !*launcher) return -1;
    setenv("APPLAUNCHER_PLAY", "1", 1);
    return execv(launcher, argv);
}

#endif
