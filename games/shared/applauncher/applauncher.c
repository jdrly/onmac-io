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
#define MAX_PROFILES 16
#define MAX_PROFILE_NAME 32

static void fail(const char *what, const char *detail)
{
    fprintf(stderr, "launcher: %s%s%s\n", what, detail ? ": " : "", detail ? detail : "");
    exit(1);
}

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

static void make_folders(const char *path)
{
    char copy[PATH_MAX], *p;

    if (!*path || strlen(path) >= sizeof(copy)) return;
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

static void alert(const char *message)
{
    fprintf(stderr, "launcher: %s\n", message);
#ifdef __APPLE__
    if (!has_env("APPLAUNCHER_NO_ALERT"))
    {
        pid_t child = fork();

        if (child == 0)
        {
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

static void add_profile(char **profiles, int *count, const char *name)
{
    size_t length = strlen(name);
    int i;

    if (!length || length > MAX_PROFILE_NAME || strspn(name, "abcdefghijklmnopqrstuvwxyz0123456789-") != length)
        fail("launcher.conf has an unsafe profile name", name);
    for (i = 0; i < *count; i++)
        if (!strcmp(profiles[i], name)) fail("launcher.conf lists a profile twice", name);
    if (*count >= MAX_PROFILES) fail("launcher.conf has too many profiles", name);
    if (!(profiles[(*count)++] = strdup(name))) fail("out of memory", NULL);
}

static int read_conf(const char *conf, char **lines, char **profiles, int *profile_count)
{
    char line[4096];
    int line_count = 0;
    FILE *file = fopen(conf, "r");

    if (!file) fail(profiles ? "no launcher.conf in the bundle's Resources" : "a profile has no file in the bundle's Resources", conf);
    while (fgets(line, sizeof(line), file))
    {
        char *end = line + strlen(line);

        while (end > line && (end[-1] == '\n' || end[-1] == '\r')) *--end = 0;
        if (!line[0] || line[0] == '#') continue;
        if (!strncmp(line, "profile ", 8))
        {
            if (!profiles) fail("a profile cannot list profiles", conf);
            add_profile(profiles, profile_count, line + 8);
            continue;
        }
        if (strstr(line, "${"))
        {
            char filled[sizeof(line)];
            size_t used = 0;

            expand(line, filled, sizeof(filled), &used, line);
            strcpy(line, filled);
        }
        if (line_count >= MAX_LINES) fail("launcher.conf has too many lines", conf);
        if (!(lines[line_count++] = strdup(line))) fail("out of memory", NULL);
        if (!strncmp(line, "env ", 4))
        {
            char *equals = strchr(line + 4, '=');

            if (!equals) fail("env wants NAME=value", line + 4);
            *equals = 0;
            setenv(line + 4, equals + 1, 0);
        }
    }
    fclose(file);
    return line_count;
}

static int option_is_held(void)
{
#ifdef __APPLE__
    void *cg = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY);
    unsigned long long (*flags)(int) = cg ? (unsigned long long (*)(int))dlsym(cg, "CGEventSourceFlagsState") : NULL;

    return flags && (flags(1) & 0x00080000ull) != 0;
#else
    return 0;
#endif
}

static void to_background(void)
{
#ifdef __APPLE__
    setpriority(PRIO_DARWIN_PROCESS, 0, PRIO_DARWIN_BG);
#endif
    setpriority(PRIO_PROCESS, 0, 19);
}

static void run_before(const char *folder, const char *spec, const char *user_home)
{
    char words[4096], program[PATH_MAX + 256], *args[32], *word, *next;
    const char *limit = getenv("APPLAUNCHER_BEFORE_SECONDS");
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
    if (access(program, X_OK)) return;

    if (!has_env("APPLAUNCHER_DAILY_NOW") && !stat(stamp, &info) && info.st_mtime <= now && now - info.st_mtime < 24 * 60 * 60)
        return;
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
        waitpid(first, NULL, 0);
        return;
    }
    setsid();
    if ((watchdog = fork()) != 0) _exit(0);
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
    char *args[MAX_ARGS], *alone[MAX_ARGS], *lines[MAX_LINES], *before[16], *profiles[MAX_PROFILES], *selected = NULL;
    int before_count = 0, profile_count = 0;
    int count = 0, alone_count = 0, own = 0, i, line_count, n, to_window = 0, gate_open = 1;

    if (has_env("APPLAUNCHER_PLAY") && getenv("APPLAUNCHER_PROFILE") && !(selected = strdup(getenv("APPLAUNCHER_PROFILE"))))
        fail("out of memory", NULL);
    unsetenv("APPLAUNCHER_PROFILE");
    own_folder(folder, sizeof(folder), self, sizeof(self));
    setenv("APPLAUNCHER_FOLDER", folder, 1);
    snprintf(conf, sizeof(conf), "%s/../Resources/launcher.conf", folder);
    line_count = read_conf(conf, lines, profiles, &profile_count);
    for (n = 0; n < line_count; n++)
    {
        const char *entry = lines[n];

        if (!strncmp(entry, "window ", 7)) snprintf(window, sizeof(window), "%s/%s", folder, entry + 7);
        else if (!strncmp(entry, "gate ", 5))
        {
            if (access(entry + 5, F_OK)) gate_open = 0;
        }
        else if (!strncmp(entry, "window-if ", 10))
        {
            if (!window_if[0] && strlen(entry + 10) < sizeof(window_if) && !access(entry + 10, F_OK)) strcpy(window_if, entry + 10);
        }
        else if (!strncmp(entry, "daily ", 6))
        {
            if (strlen(entry + 6) < sizeof(daily)) strcpy(daily, entry + 6);
        }
        else if (profile_count && strncmp(entry, "env ", 4) && strncmp(entry, "log ", 4))
            fail("launcher.conf lists profiles, so this line belongs in one", entry);
    }
    if (getenv("HOME") && strlen(getenv("HOME")) < sizeof(user_home)) strcpy(user_home, getenv("HOME"));
    unsetenv("APPLAUNCHER_WINDOW_IF");
    if (window[0] && !has_env("APPLAUNCHER_PLAY"))
    {
        to_window = !gate_open || has_env("APPLAUNCHER_WINDOW") || window_if[0] || option_is_held();
        if (window_if[0])
        {
            setenv("APPLAUNCHER_WINDOW_IF", window_if, 1);
            unlink(window_if);
        }
    }
    else daily[0] = 0;
    if (to_window) daily[0] = 0;
    else if (profile_count)
    {
        i = 0;
        while (selected && i < profile_count && strcmp(profiles[i], selected)) i++;
        if (i == profile_count) fail("the handover names a profile launcher.conf does not list", NULL);
        snprintf(conf, sizeof(conf), "%s/../Resources/launcher-%s.conf", folder, profiles[i]);
        line_count = read_conf(conf, lines, NULL, NULL);
    }
    unsetenv("APPLAUNCHER_PLAY");
    unsetenv("APPLAUNCHER_WINDOW");

    binary[0] = 0;
    args[count++] = NULL;
    for (n = 0; n < line_count; n++)
    {
        char *value, *end;

        strcpy(line, lines[n]);
        end = line + strlen(line);
        if ((value = strchr(line, ' '))) *value++ = 0;
        else value = end;

        if (!strcmp(line, "window") || !strcmp(line, "gate") || !strcmp(line, "window-if") || !strcmp(line, "daily"))
        {
            if (profile_count && !to_window) fail("a profile cannot have this line", line);
            continue;
        }
        if (to_window && strcmp(line, "env") && strcmp(line, "log")) continue;

        if (!strcmp(line, "run")) snprintf(binary, sizeof(binary), "%s/%s", folder, value);
        else if (!strcmp(line, "env")) continue;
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
    else unsetenv("APPLAUNCHER_EXECUTABLE");
    if (!binary[0]) fail("launcher.conf names no binary (run)", conf);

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
