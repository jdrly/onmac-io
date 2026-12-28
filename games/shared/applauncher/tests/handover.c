#include "../applauncher_handover.h"
#include "../applauncher_session.h"
#include <assert.h>

static void show(FILE *to, char **argv)
{
    static const char *names[] = {"HOME", "COMMON", "ENGINE", "ONLY_ONE", "ONLY_TWO", "APPLAUNCHER_PLAY",
                                  "APPLAUNCHER_PROFILE", "APPLAUNCHER_WINDOW", "APPLAUNCHER_WINDOW_IF"};
    const char *name = strrchr(argv[0], '/');

    fprintf(to, "start=%s\n", name ? name + 1 : argv[0]);
    for (int i = 1; argv[i]; i++) fprintf(to, "arg=<%s>\n", argv[i]);
    for (size_t i = 0; i < sizeof(names) / sizeof(*names); i++)
        if (getenv(names[i])) fprintf(to, "%s=%s\n", names[i], getenv(names[i]));
}

int main(int argc, char **argv)
{
    const char *pick = getenv("PICK"), *session = getenv("SESSION");
    FILE *record = fopen(getenv("RECORD"), "a");

    assert(argc > 0 && record);
    show(record, argv);
    fclose(record);
    show(stdout, argv);
    fflush(stdout);
    if (strcmp(strrchr(argv[0], '/'), "/window")) return getenv("APPLAUNCHER_EXECUTABLE") ? 4 : 0;
    if (getenv("STAY")) return 0;
    assert(applauncher_is_window());
    if (getenv("STALE")) assert(!setenv("APPLAUNCHER_PROFILE", getenv("STALE"), 1));
    if (session)
    {
        applauncher_session game = {0};

        assert(!applauncher_start(&game, session, argv));
        while (applauncher_poll(&game)) usleep(10000);
        return game.status;
    }
    if (getenv("LOST"))
    {
        char launcher[PATH_MAX];

        strcpy(launcher, getenv("APPLAUNCHER_EXECUTABLE"));
        assert(!setenv("APPLAUNCHER_EXECUTABLE", "/missing/launcher", 1));
        assert(applauncher_play_profile(argv, pick) == -1 && errno == ENOENT);
        assert(!getenv("APPLAUNCHER_PROFILE") && !getenv("APPLAUNCHER_PLAY"));
        assert(!unsetenv("APPLAUNCHER_EXECUTABLE"));
        errno = 0;
        assert(applauncher_play(argv) == -1 && errno == ENOENT);
        assert(!setenv("APPLAUNCHER_EXECUTABLE", launcher, 1));
        pick = NULL;
    }
    if (pick) applauncher_play_profile(argv, pick);
    else applauncher_play(argv);
    return 3;
}
