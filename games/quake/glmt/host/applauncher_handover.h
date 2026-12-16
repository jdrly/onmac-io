/* The window's side of applauncher.c's hand-over: how a first-start window gives the process back
 * to the launcher, which then becomes the game.
 *
 * The launcher becomes the window's program when the game's data is not there yet (applauncher.c:
 * window, gate). The window's program is any program: AppKit, SwiftUI, plain C. When the player
 * says play, it calls applauncher_play. That is an exec in place: the process the user opened,
 * the one macOS has taken for a game, stays the same process and becomes the launcher again,
 * which becomes the game. The window's own windows end with the exec.
 *
 * Call applauncher_play at once when play is decided: do not close or hide the window first and
 * do not queue the call. An app that ends itself when its last window closes
 * (applicationShouldTerminateAfterLastWindowClosed, SwiftUI's default for a single window) can be
 * gone before a queued call runs, and then no game starts. The exec takes the window away itself.
 *
 * Swift calls it through a bridging header; nothing here needs more than libc. */
#ifndef APPLAUNCHER_HANDOVER_H
#define APPLAUNCHER_HANDOVER_H

#include <stdlib.h>
#include <unistd.h>

/* 1 when this program was started by the launcher as its window. */
static inline int applauncher_is_window(void)
{
    const char *launcher = getenv("APPLAUNCHER_EXECUTABLE");
    return launcher && *launcher;
}

/* Becomes the game, with the arguments this program was given (argv as main got it). Returns only
 * on failure, with errno set. */
static inline int applauncher_play(char *const argv[])
{
    const char *launcher = getenv("APPLAUNCHER_EXECUTABLE");

    if (!launcher || !*launcher) return -1;
    setenv("APPLAUNCHER_PLAY", "1", 1);
    return execv(launcher, argv);
}

#endif
