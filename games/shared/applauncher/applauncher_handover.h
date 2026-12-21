#ifndef APPLAUNCHER_HANDOVER_H
#define APPLAUNCHER_HANDOVER_H

#include <errno.h>
#include <stdlib.h>
#include <unistd.h>

static inline int applauncher_is_window(void)
{
    const char *launcher = getenv("APPLAUNCHER_EXECUTABLE");
    return launcher && *launcher;
}

static inline int applauncher_play_profile(char *const argv[], const char *profile)
{
    const char *launcher = getenv("APPLAUNCHER_EXECUTABLE");
    int error;

    unsetenv("APPLAUNCHER_PROFILE");
    if (!launcher || !*launcher) return -1;
    if (profile && setenv("APPLAUNCHER_PROFILE", profile, 1)) return -1;
    setenv("APPLAUNCHER_PLAY", "1", 1);
    execv(launcher, argv);
    error = errno;
    unsetenv("APPLAUNCHER_PROFILE");
    errno = error;
    return -1;
}

static inline int applauncher_play(char *const argv[])
{
    return applauncher_play_profile(argv, NULL);
}

#endif
