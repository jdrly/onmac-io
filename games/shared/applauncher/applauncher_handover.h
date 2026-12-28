#ifndef APPLAUNCHER_HANDOVER_H
#define APPLAUNCHER_HANDOVER_H

#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static inline int applauncher_is_window(void)
{
    const char *launcher = getenv("APPLAUNCHER_EXECUTABLE");
    return launcher && *launcher;
}

static inline int applauncher_play_profile(char *const argv[], const char *profile)
{
    const char *current = getenv("APPLAUNCHER_EXECUTABLE");
    char *launcher = current && *current ? strdup(current) : NULL;
    int error;

    if (!current || !*current) errno = ENOENT;
    if (!launcher) return -1;
    if ((profile ? setenv("APPLAUNCHER_PROFILE", profile, 1) : unsetenv("APPLAUNCHER_PROFILE")) == 0 &&
        setenv("APPLAUNCHER_PLAY", "1", 1) == 0)
        execv(launcher, argv);
    error = errno;
    unsetenv("APPLAUNCHER_PROFILE");
    unsetenv("APPLAUNCHER_PLAY");
    free(launcher);
    errno = error;
    return -1;
}

static inline int applauncher_play(char *const argv[])
{
    return applauncher_play_profile(argv, NULL);
}

#endif
