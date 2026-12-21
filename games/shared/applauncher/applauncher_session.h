#ifndef APPLAUNCHER_SESSION_H
#define APPLAUNCHER_SESSION_H

#include <errno.h>
#include <limits.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
#ifdef __APPLE__
#include <crt_externs.h>
#include <libproc.h>
#else
extern char **environ;
#endif

typedef struct {
    pid_t child;
    int status;
    char game[PATH_MAX];
} applauncher_session;

static inline int applauncher_start(applauncher_session *session, const char *game, char *const argv[])
{
    const char *launcher = getenv("APPLAUNCHER_EXECUTABLE");
#ifdef __APPLE__
    char **environment = *_NSGetEnviron();
#else
    char **environment = environ;
#endif
    char executable[PATH_MAX];
    if (!session || !game || !argv || !argv[0]) return EINVAL;
    if (session->child) return EBUSY;
    if (!launcher || *launcher != '/' || *game != '/') return EINVAL;
    if (!realpath(launcher, executable) || !realpath(game, session->game)) return errno;
    if (!strcmp(session->game, executable)) return EINVAL;

    size_t count = 0;
    while (environment[count]) count++;
    char **copy = calloc(count + 2, sizeof(*copy));
    if (!copy) return ENOMEM;
    size_t next = 0;
    for (size_t i = 0; i < count; ++i)
        if (strncmp(environment[i], "APPLAUNCHER_PLAY=", sizeof("APPLAUNCHER_PLAY=") - 1) &&
            strncmp(environment[i], "APPLAUNCHER_PROFILE=", sizeof("APPLAUNCHER_PROFILE=") - 1))
            copy[next++] = environment[i];
    copy[next] = "APPLAUNCHER_PLAY=1";
    pid_t child;
    int error = posix_spawn(&child, executable, NULL, NULL, argv, copy);
    free(copy);
    if (!error) session->child = child;
    return error;
}

static inline int applauncher_poll(applauncher_session *session)
{
    if (!session->child) return 0;
    pid_t result;
    do {
        result = waitpid(session->child, &session->status, WNOHANG);
    } while (result < 0 && errno == EINTR);
    if (!result) return 1;
    session->child = 0;
    if (result < 0) session->status = -1;
    else if (WIFSIGNALED(session->status)) session->status = 128 + WTERMSIG(session->status);
    else session->status = WEXITSTATUS(session->status);
    return 0;
}

static inline pid_t applauncher_playing(applauncher_session *session)
{
    if (!session->child) return 0;
#ifdef __APPLE__
    char path[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(session->child, path, sizeof(path)) <= 0) return 0;
#else
    char link[64], path[PATH_MAX];
    snprintf(link, sizeof(link), "/proc/%d/exe", session->child);
    ssize_t length = readlink(link, path, sizeof(path) - 1);
    if (length < 0) return 0;
    path[length] = 0;
#endif
    return !strcmp(path, session->game) ? session->child : 0;
}

static inline int applauncher_end(applauncher_session *session)
{
    pid_t game = applauncher_playing(session);
    if (!game) return ESRCH;
    return kill(game, SIGTERM) ? errno : 0;
}

#endif
