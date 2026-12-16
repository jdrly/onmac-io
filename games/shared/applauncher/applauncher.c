/* The executable of a native game's app bundle: sets the game's environment and arguments from a
 * file in the bundle and becomes the game.
 *
 * Why it is a program and not a shell script: macOS decides whether a process is a game (Game Mode)
 * by the executable it is started as. A bundle whose executable is a script starts as /bin/sh,
 * which is no part of the bundle, and macOS's game policy daemon then never takes the process for a
 * game, whatever the bundle's Info.plist says (seen 2026-11-23: ezQuake.app with LSSupportsGameMode
 * and a shell launcher was not found; the Wine loader, an executable inside a bundle with the same
 * key, is). This file is that script as an executable inside the bundle.
 *
 *     cc -O2 -o MyGame.app/Contents/MacOS/launcher applauncher.c
 *
 * with CFBundleExecutable = launcher, the game's binary beside it in Contents/MacOS, and
 * Contents/Resources/launcher.conf, one directive a line (a value is the rest of the line, so a
 * path may have spaces; lines that start with # and empty lines are skipped):
 *
 *     run ezQuake                 the game's binary in Contents/MacOS: what this process becomes
 *     env NAME=value              an environment variable, unless the caller has set it
 *     home /dir                   HOME for the game (made if it is not there). Not for the window:
 *                                 see below
 *     log /dir/file.log           the game's output is appended there, after a line with the time
 *     need /file|message          without that file: an alert with the message, and no start
 *     arg value                   an argument, always
 *     arg-unless NAME value       an argument, unless the environment has NAME
 *     args-env NAME               the words of the environment's NAME as arguments, if it is set
 *     arg-alone value             an argument when the caller gave none (a double click)
 *     arg-folder-with file|/dir|/dir…   the first of the folders that has that file (a path inside
 *                                 the folder), as an argument; none: an alert, and no start
 *
 *     before program|arg|arg…     on the way to the game (not to the window): that program is run
 *                                 to its end first. A path, or a name in Contents/MacOS; the
 *                                 words are parted by "|", so each may have spaces; no shell. It
 *                                 gets the env lines and the user's HOME (not the home line's),
 *                                 and its output goes where the log line says. Ended after ten
 *                                 seconds. Whatever becomes of it, the game starts: a program
 *                                 that is missing, fails or is ended leaves a line in the log.
 *
 * The arguments come in the file's order, then the caller's own.
 *
 * A value may take parts from the environment, so that one bundle serves whoever opens it (an
 * app that hands over where the game's folder is, or nobody):
 *
 *     ${NAME}                     the environment's NAME; unset or empty: an alert, and no start
 *     ${NAME:-otherwise}          the same, or otherwise, which may hold another ${...} or nothing
 *
 *     env QOM_GAME_DIR=${HOME}/Library/Application Support/Quakes on Mac/games/quake
 *     arg ${QOM_GAME_DIR}/nquake
 *
 * The lines are filled in in the file's order, and an env line counts for the lines below it: the
 * two lines above give the caller's folder, or else the one written there, and the game has the
 * variable too. ${HOME} is the user's on every line, also below a home line. Before the file is
 * read the launcher sets APPLAUNCHER_FOLDER, the folder it is in (Contents/MacOS). A line without
 * "${" is taken as it is.
 *
 * A window before the game (a first start that asks where the game's data is):
 *
 *     window FirstStart           a program in Contents/MacOS that shows the window
 *     gate /file                  the game starts at once only if that file exists (every gate line's)
 *
 * With a window line, this process becomes that program in place of the game when a gate file is
 * missing, when Option is held while the app opens, or when the environment has
 * APPLAUNCHER_WINDOW (what a program sets to bring the window back). The window gets the env and
 * log lines, the caller's arguments, and APPLAUNCHER_EXECUTABLE, this program's path. It does not
 * get the home line: the window is the user's program and keeps the user's HOME, and so does
 * whatever it starts (a script that fetches the game's files, an installer); the game gets its
 * own home when this program becomes the game.
 * When the player says play, the window hands back: it starts this program again with
 * APPLAUNCHER_PLAY in the environment (by exec in place; applauncher_handover.h does it), and
 * this program then becomes the game without asking the gate. The game is the same process from
 * the first moment to the last, which is what keeps macOS's game label on it. need and
 * arg-folder-with are looked at only on the way to the game, so the window comes before their
 * alerts. A file without a window line behaves as it always did.
 *
 * Something a start may leave for the next one (an update that was found, to be offered in the
 * window before the game and never over it):
 *
 *     window-if /file             the window comes when that file exists. This program removes the
 *                                 file as it goes, and gives the window its path in
 *                                 APPLAUNCHER_WINDOW_IF: it is shown once for it, whatever the
 *                                 window's program does or fails to do.
 *     daily /stamp|program arg…   on the way straight to the game, at most once in 24 hours (the
 *                                 stamp file's time): a program in Contents/MacOS is started beside
 *                                 the game, detached, at the system's background priority, with
 *                                 the user's HOME and no terminal, and ended after 15 seconds if it
 *                                 has not ended by itself. The game does not wait for it. Not on
 *                                 the way to the window or back from it.
 *
 * APPLAUNCHER_NO_DAILY in the environment leaves the daily program out, APPLAUNCHER_DAILY_NOW
 * starts it whatever the stamp says (both for measuring what it costs a game's first minute).
 *
 * Plain C and POSIX; it also builds on Linux (/proc/self/exe), where the tests of the scripts that
 * write bundles run. */
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#ifdef __APPLE__
#include <dlfcn.h>
#include <mach-o/dyld.h>
#endif

#define MAX_ARGS 256
#define MAX_LINES 256

static void fail(const char *what, const char *detail)
{
    fprintf(stderr, "launcher: %s%s%s\n", what, detail ? ": " : "", detail ? detail : "");
    exit(1);
}

/* The folder this executable is in (Contents/MacOS), symbolic links resolved, and its own path. */
static void own_folder(char *folder, size_t size, char *self, size_t self_size)
{
    char path[PATH_MAX], real[PATH_MAX], *slash;
#ifdef __APPLE__
    uint32_t length = sizeof(path);

    if (_NSGetExecutablePath(path, &length)) fail("its own path is too long", NULL);
#else
    ssize_t length = readlink("/proc/self/exe", path, sizeof(path) - 1);

    if (length < 0) fail("cannot read /proc/self/exe", strerror(errno));
    path[length] = 0;
#endif
    if (!realpath(path, real)) fail("cannot resolve its own path", path);
    if (strlen(real) >= self_size) fail("its own path is too long", real);
    strcpy(self, real);
    if (!(slash = strrchr(real, '/'))) fail("its own path has no folder", real);
    *slash = 0;
    if (strlen(real) >= size) fail("its own path is too long", real);
    strcpy(folder, real);
}

/* mkdir -p */
static void make_folders(const char *path)
{
    char copy[PATH_MAX], *p;

    if (strlen(path) >= sizeof(copy)) return;
    strcpy(copy, path);
    for (p = copy + 1; *p; p++)
        if (*p == '/')
        {
            *p = 0;
            mkdir(copy, 0755);
            *p = '/';
        }
    mkdir(copy, 0755);
}

static int has_env(const char *name)
{
    const char *value = getenv(name);
    return value && *value;
}

/* An alert on the screen, for a start from Finder, where nobody reads stderr. With
 * APPLAUNCHER_NO_ALERT in the environment the words go to stderr only. */
static void alert(const char *message)
{
    fprintf(stderr, "launcher: %s\n", message);
#ifdef __APPLE__
    if (!has_env("APPLAUNCHER_NO_ALERT")) /* (a test's start: the words on stderr are enough) */
    {
        pid_t child = fork();

        if (child == 0)
        {
            /* the message is an argument of the script, not part of its text */
            execl("/usr/bin/osascript", "osascript", "-e", "on run argv", "-e", "display alert (item 1 of argv)",
                  "-e", "end run", message, (char *)NULL);
            _exit(127);
        }
        if (child > 0) waitpid(child, NULL, 0);
    }
#endif
}

static void add_arg(char **args, int *count, const char *value)
{
    if (*count >= MAX_ARGS - 1) fail("too many arguments", NULL);
    if (!(args[(*count)++] = strdup(value))) fail("out of memory", NULL);
}

static void add_words(char **args, int *count, const char *words)
{
    char *copy = strdup(words), *word, *state = NULL;

    if (!copy) fail("out of memory", NULL);
    for (word = strtok_r(copy, " \t", &state); word; word = strtok_r(NULL, " \t", &state)) add_arg(args, count, word);
    free(copy);
}

/* ${NAME} and ${NAME:-otherwise} in a line of the file, from the environment. The closing brace
 * is the one that matches: otherwise may hold a ${...} of its own. */
static void expand(const char *from, char *to, size_t size, size_t *used, const char *whole)
{
    while (*from)
    {
        if (from[0] == '$' && from[1] == '{')
        {
            const char *name = from + 2, *end = name, *otherwise = NULL, *value;
            char key[128];
            int depth = 1;

            for (; *end; end++)
            {
                if (end[0] == '$' && end[1] == '{') depth++;
                else if (*end == '}' && !--depth) break;
                else if (depth == 1 && !otherwise && end[0] == ':' && end[1] == '-') otherwise = end;
            }
            if (!*end) fail("launcher.conf has a ${ without its }", whole);
            if ((size_t)((otherwise ? otherwise : end) - name) >= sizeof(key) || (otherwise ? otherwise : end) == name)
                fail("launcher.conf has a ${} without a name it can take", whole);
            memcpy(key, name, (otherwise ? otherwise : end) - name);
            key[(otherwise ? otherwise : end) - name] = 0;
            value = getenv(key);
            if (value && *value)
            {
                size_t length = strlen(value);

                if (*used + length >= size) fail("a line of launcher.conf is too long once it is filled in", whole);
                memcpy(to + *used, value, length);
                *used += length;
            }
            else if (otherwise)
            {
                char inner[4096];

                if ((size_t)(end - otherwise - 2) >= sizeof(inner)) fail("a line of launcher.conf is too long", whole);
                memcpy(inner, otherwise + 2, end - otherwise - 2);
                inner[end - otherwise - 2] = 0;
                expand(inner, to, size, used, whole);
            }
            else
            {
                char message[256];

                snprintf(message, sizeof(message), "This app was not told where its files are (%s).", key);
                alert(message);
                exit(1);
            }
            from = end + 1;
            continue;
        }
        if (*used + 1 >= size) fail("a line of launcher.conf is too long once it is filled in", whole);
        to[(*used)++] = *from++;
    }
    to[*used] = 0;
}

/* Option is held down right now. Asked of CoreGraphics, which is loaded for this question only:
 * a bundle without a window line never loads it, and the program links nothing but libc. */
static int option_is_held(void)
{
#ifdef __APPLE__
    void *cg = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY);
    unsigned long long (*flags)(int) = cg ? (unsigned long long (*)(int))dlsym(cg, "CGEventSourceFlagsState") : NULL;

    /* kCGEventSourceStateHIDSystemState is 1, kCGEventFlagMaskAlternate 0x00080000 */
    return flags && (flags(1) & 0x00080000ull) != 0;
#else
    return 0;
#endif
}

/* The system's background priority for this process and what it becomes: little CPU, throttled
 * disk and network (what "taskpolicy -b" gives a command). */
static void to_background(void)
{
#ifdef __APPLE__
    setpriority(PRIO_DARWIN_PROCESS, 0, PRIO_DARWIN_BG);
#endif
    setpriority(PRIO_PROCESS, 0, 19);
}

/* before: "program|arg|arg…", run to its end (ten seconds at most). Never stops the start. */
static void run_before(const char *folder, const char *spec, const char *user_home)
{
    char words[4096], program[PATH_MAX + 256], *args[32], *word, *next;
    const char *limit = getenv("APPLAUNCHER_BEFORE_SECONDS"); /* (a test's: a shorter limit) */
    int count = 0, status = 0, i, steps = (limit && atoi(limit) > 0 && atoi(limit) < 10 ? atoi(limit) : 10) * 20;
    pid_t child, done = 0;

    if (strlen(spec) >= sizeof(words)) return;
    strcpy(words, spec);
    for (word = words; word && count < 31; word = next)
    {
        if ((next = strchr(word, '|'))) *next++ = 0;
        args[count++] = word;
    }
    args[count] = NULL;
    if (!count || !args[0][0]) return;
    if (args[0][0] == '/') snprintf(program, sizeof(program), "%s", args[0]);
    else snprintf(program, sizeof(program), "%s/%s", folder, args[0]);
    if (access(program, X_OK))
    {
        fprintf(stderr, "launcher: before: no such program, left out: %s\n", program);
        return;
    }
    fflush(NULL);
    if ((child = fork()) < 0) return;
    if (child == 0)
    {
        if (user_home && *user_home) setenv("HOME", user_home, 1);
        args[0] = program;
        execv(program, args);
        _exit(127);
    }
    for (i = 0; i < steps && !done; i++)
    {
        done = waitpid(child, &status, WNOHANG);
        if (!done) usleep(50000);
    }
    if (!done)
    {
        kill(child, SIGKILL);
        waitpid(child, NULL, 0);
        fprintf(stderr, "launcher: before: took too long and was ended: %s\n", program);
    }
    else if (done > 0 && (!WIFEXITED(status) || WEXITSTATUS(status)))
        fprintf(stderr, "launcher: before: %s ended with %d\n", program, WIFEXITED(status) ? WEXITSTATUS(status) : -1);
}

/* daily: "stamp|program arg…". Returns at once; what it started is nobody's child. */
static void start_daily(const char *folder, const char *spec, const char *user_home)
{
    char stamp[PATH_MAX], dir[PATH_MAX], program[PATH_MAX + 256], words[4096], *args[32], *word, *state = NULL, *slash;
    const char *bar = strchr(spec, '|'), *limit = getenv("APPLAUNCHER_DAILY_SECONDS");
    int count = 0, fd, tenths = (limit && atoi(limit) > 0 && atoi(limit) < 15 ? atoi(limit) : 15) * 10, i;
    struct stat info;
    time_t now = time(NULL);
    pid_t first, watchdog, child;

    if (has_env("APPLAUNCHER_NO_DAILY")) return;
    if (!bar || bar == spec || (size_t)(bar - spec) >= sizeof(stamp) || strlen(bar + 1) >= sizeof(words))
        fail("daily wants stamp|program", spec);
    memcpy(stamp, spec, bar - spec);
    stamp[bar - spec] = 0;
    strcpy(words, bar + 1);
    for (word = strtok_r(words, " \t", &state); word && count < 31; word = strtok_r(NULL, " \t", &state)) args[count++] = word;
    args[count] = NULL;
    if (!count) fail("daily names no program", spec);
    snprintf(program, sizeof(program), "%s/%s", folder, args[0]);
    if (access(program, X_OK)) return; /* (a bundle without that program: nothing to start) */

    if (!has_env("APPLAUNCHER_DAILY_NOW") && !stat(stamp, &info) && info.st_mtime <= now && now - info.st_mtime < 24 * 60 * 60)
        return;
    /* The stamp first, and nothing without it: a program that hangs or dies is not tried again at
     * the next start, and a stamp that cannot be written does not mean "at every start". */
    strcpy(dir, stamp);
    if ((slash = strrchr(dir, '/')))
    {
        *slash = 0;
        make_folders(dir);
    }
    if ((fd = open(stamp, O_WRONLY | O_CREAT, 0644)) < 0) return;
    close(fd);
    if (utimes(stamp, NULL)) return;

    if ((first = fork()) < 0) return;
    if (first > 0)
    {
        waitpid(first, NULL, 0); /* (it ends at once: what it started belongs to nobody) */
        return;
    }
    setsid();
    if ((watchdog = fork()) != 0) _exit(0);
    /* (nothing of the game's: not its log, not a pipe somebody reads the game's output from) */
    if ((fd = open("/dev/null", O_RDWR)) >= 0)
    {
        dup2(fd, STDIN_FILENO);
        dup2(fd, STDOUT_FILENO);
        dup2(fd, STDERR_FILENO);
        if (fd > STDERR_FILENO) close(fd);
    }
    signal(SIGCHLD, SIG_DFL);
    to_background();
    if ((child = fork()) == 0)
    {
        if (user_home && *user_home) setenv("HOME", user_home, 1);
        to_background();
        args[0] = program;
        execv(program, args);
        _exit(127);
    }
    if (child > 0)
    {
        for (i = 0; i < tenths; i++)
        {
            if (waitpid(child, NULL, WNOHANG) != 0) _exit(0);
            usleep(100000);
        }
        kill(child, SIGKILL);
        waitpid(child, NULL, 0);
    }
    _exit(0);
}

int main(int argc, char **argv)
{
    char folder[PATH_MAX], self[PATH_MAX], conf[PATH_MAX + 64], binary[PATH_MAX + 256], line[4096], log_path[PATH_MAX] = "";
    char window[PATH_MAX + 256] = "", window_if[PATH_MAX] = "", daily[4096] = "", user_home[PATH_MAX] = "";
    char *args[MAX_ARGS], *alone[MAX_ARGS], *lines[MAX_LINES], *before[16];
    int before_count = 0;
    int count = 0, alone_count = 0, own = 0, i, line_count = 0, n, to_window = 0, gate_open = 1;
    FILE *file;

    own_folder(folder, sizeof(folder), self, sizeof(self));
    setenv("APPLAUNCHER_FOLDER", folder, 1);
    snprintf(conf, sizeof(conf), "%s/../Resources/launcher.conf", folder);
    if (!(file = fopen(conf, "r"))) fail("no launcher.conf in the bundle's Resources", conf);

    /* The window or the game: decided before any other line is acted on. */
    while (fgets(line, sizeof(line), file))
    {
        char *end = line + strlen(line);

        while (end > line && (end[-1] == '\n' || end[-1] == '\r')) *--end = 0;
        if (!line[0] || line[0] == '#') continue;
        if (strstr(line, "${"))
        {
            char filled[sizeof(line)];
            size_t used = 0;

            expand(line, filled, sizeof(filled), &used, line);
            strcpy(line, filled);
        }
        if (line_count >= MAX_LINES) fail("launcher.conf has too many lines", conf);
        if (!(lines[line_count++] = strdup(line))) fail("out of memory", NULL);
        /* an env line counts for the ${...} of the lines below it (and it is for the window and
         * for the game alike, so nothing is lost by setting it here) */
        if (!strncmp(line, "env ", 4))
        {
            char *equals = strchr(line + 4, '=');

            if (!equals) fail("env wants NAME=value", line + 4);
            *equals = 0;
            setenv(line + 4, equals + 1, 0);
            continue;
        }
        if (!strncmp(line, "window ", 7)) snprintf(window, sizeof(window), "%s/%s", folder, line + 7);
        else if (!strncmp(line, "gate ", 5) && access(line + 5, F_OK)) gate_open = 0;
        else if (!strncmp(line, "window-if ", 10) && !window_if[0] && strlen(line + 10) < sizeof(window_if) && !access(line + 10, F_OK))
            strcpy(window_if, line + 10);
        else if (!strncmp(line, "daily ", 6) && strlen(line + 6) < sizeof(daily)) strcpy(daily, line + 6);
    }
    fclose(file);
    if (getenv("HOME") && strlen(getenv("HOME")) < sizeof(user_home)) strcpy(user_home, getenv("HOME"));
    unsetenv("APPLAUNCHER_WINDOW_IF");
    if (window[0] && !has_env("APPLAUNCHER_PLAY"))
    {
        to_window = !gate_open || has_env("APPLAUNCHER_WINDOW") || window_if[0] || option_is_held();
        if (window_if[0])
        {
            /* shown once for it: the file goes now, not when the window's program gets round to it */
            setenv("APPLAUNCHER_WINDOW_IF", window_if, 1);
            unlink(window_if);
        }
    }
    else daily[0] = 0; /* (back from the window, or no window at all: nothing beside the game) */
    if (to_window) daily[0] = 0;
    unsetenv("APPLAUNCHER_PLAY");
    unsetenv("APPLAUNCHER_WINDOW");

    binary[0] = 0;
    args[count++] = NULL; /* the binary's path, once it is known */
    for (n = 0; n < line_count; n++)
    {
        char *value, *end;

        strcpy(line, lines[n]);
        end = line + strlen(line);
        if ((value = strchr(line, ' '))) *value++ = 0;
        else value = end;

        if (!strcmp(line, "window") || !strcmp(line, "gate") || !strcmp(line, "window-if") || !strcmp(line, "daily")) continue;
        /* on the way to the window, only what the window shares with the game */
        if (to_window && strcmp(line, "env") && strcmp(line, "log")) continue;

        if (!strcmp(line, "run")) snprintf(binary, sizeof(binary), "%s/%s", folder, value);
        else if (!strcmp(line, "env")) continue; /* set when the file was read */
        else if (!strcmp(line, "home"))
        {
            make_folders(value);
            setenv("HOME", value, 1);
        }
        else if (!strcmp(line, "log"))
        {
            if (strlen(value) < sizeof(log_path)) strcpy(log_path, value);
        }
        else if (!strcmp(line, "need"))
        {
            char *message = strchr(value, '|');

            if (message) *message++ = 0;
            if (access(value, R_OK))
            {
                alert(message && *message ? message : value);
                return 1;
            }
        }
        else if (!strcmp(line, "before"))
        {
            if (before_count < 16 && !(before[before_count++] = strdup(value))) fail("out of memory", NULL);
        }
        else if (!strcmp(line, "arg")) add_arg(args, &count, value);
        else if (!strcmp(line, "arg-unless"))
        {
            char *rest = strchr(value, ' ');

            if (!rest) fail("arg-unless wants NAME and a value", value);
            *rest++ = 0;
            if (!has_env(value)) add_arg(args, &count, rest);
        }
        else if (!strcmp(line, "args-env"))
        {
            if (has_env(value)) add_words(args, &count, getenv(value));
        }
        else if (!strcmp(line, "arg-alone")) add_arg(alone, &alone_count, value);
        else if (!strcmp(line, "arg-folder-with"))
        {
            char *dir = strchr(value, '|'), *next, probe[PATH_MAX * 2];
            int found = 0;

            if (!dir) fail("arg-folder-with wants file|folder|folder", value);
            for (*dir++ = 0; dir && !found; dir = next)
            {
                if ((next = strchr(dir, '|'))) *next++ = 0;
                snprintf(probe, sizeof(probe), "%s/%s", dir, value);
                if (*dir && !access(probe, R_OK))
                {
                    add_arg(args, &count, dir);
                    found = 1;
                }
            }
            if (!found)
            {
                snprintf(probe, sizeof(probe), "None of the game's folders has %s.", value);
                alert(probe);
                return 1;
            }
        }
        else fail("launcher.conf has a line it does not know", line);
    }
    if (to_window)
    {
        strcpy(binary, window);
        setenv("APPLAUNCHER_EXECUTABLE", self, 1);
    }
    if (!binary[0]) fail("launcher.conf names no binary (run)", conf);

    /* the caller's own arguments (an old Finder's process serial number is none) */
    for (i = 1; i < argc; i++)
        if (strncmp(argv[i], "-psn_", 5))
        {
            add_arg(args, &count, argv[i]);
            own++;
        }
    if (!own && !to_window)
        for (i = 0; i < alone_count; i++) add_arg(args, &count, alone[i]);
    args[0] = binary;
    args[count] = NULL;

    if (log_path[0])
    {
        char folder_of_log[PATH_MAX], stamp[64], *slash;
        time_t now = time(NULL);
        int fd;

        strcpy(folder_of_log, log_path);
        if ((slash = strrchr(folder_of_log, '/')))
        {
            *slash = 0;
            make_folders(folder_of_log);
        }
        if ((fd = open(log_path, O_WRONLY | O_CREAT | O_APPEND, 0644)) >= 0)
        {
            strftime(stamp, sizeof(stamp), "%Y-%m-%d %H:%M:%S", localtime(&now));
            dprintf(fd, "=== %s %s", stamp, binary);
            for (i = 1; i < count; i++) dprintf(fd, " %s", args[i]);
            dprintf(fd, "\n");
            dup2(fd, STDOUT_FILENO);
            dup2(fd, STDERR_FILENO);
            if (fd > STDERR_FILENO) close(fd);
        }
    }

    if (!to_window)
        for (i = 0; i < before_count; i++) run_before(folder, before[i], user_home);
    if (daily[0]) start_daily(folder, daily, user_home);
    fflush(NULL);
    execv(binary, args);
    fail(to_window ? "cannot start the window's program" : "cannot start the game's binary", binary);
    return 1;
}
