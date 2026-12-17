#include "../applauncher_session.h"
#include <assert.h>

static void wait_for_game(applauncher_session *session)
{
    while (!applauncher_playing(session)) {
        assert(applauncher_poll(session));
        usleep(10000);
    }
}

static int finish(applauncher_session *session)
{
    while (applauncher_poll(session)) usleep(10000);
    assert(!applauncher_playing(session));
    assert(applauncher_end(session) == ESRCH);
    return session->status;
}

int main(int argc, char **argv)
{
    alarm(15);
    assert(argc == 2);
    applauncher_session session = {0};
    char *args[] = {"window", "30", NULL};
    assert(applauncher_start(&session, getenv("APPLAUNCHER_EXECUTABLE"), args) == EINVAL);
    assert(applauncher_start(&session, argv[1], args) == 0);
    assert(!getenv("APPLAUNCHER_PLAY"));
    assert(applauncher_start(&session, argv[1], args) == EBUSY);
    wait_for_game(&session);
    assert(applauncher_end(&session) == 0);
    assert(finish(&session) == 128 + SIGTERM);

    assert(!applauncher_start(&session, argv[1], args));
    wait_for_game(&session);
    assert(!kill(session.child, SIGKILL));
    assert(finish(&session) == 128 + SIGKILL);

    args[1] = "0";
    assert(!applauncher_start(&session, argv[1], args));
    assert(finish(&session) == 0);
    args[1] = "invalid";
    assert(!applauncher_start(&session, argv[1], args));
    assert(finish(&session) == 1);

    args[1] = "1";
    assert(!applauncher_start(&session, "/bin/sh", args));
    assert(applauncher_end(&session) == ESRCH);
    assert(finish(&session) == 0);
    assert(!setenv("APPLAUNCHER_EXECUTABLE", "/missing/launcher", 1));
    assert(applauncher_start(&session, argv[1], args) == ENOENT);
    assert(!session.child);
    puts("Session ownership, competing launch, exit and signal checks passed");
}
