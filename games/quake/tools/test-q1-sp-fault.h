#define _DARWIN_C_SOURCE
#define _GNU_SOURCE

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

static inline long fault(const char *name)
{
    const char *value = getenv(name);
    return value ? atol(value) : 0;
}

static inline int fault_fsync(int fd)
{
    static long calls;
    if (++calls == fault("FAULT_AT")) {
        pid_t child = fork();
        if (!child)
            execl("/bin/sh", "sh", "-c", getenv("FAULT_RUN"), NULL);
        while (waitpid(child, NULL, 0) < 0 && errno == EINTR)
            continue;
    }
    return fsync(fd);
}

static inline ssize_t fault_write(int fd, const void *data, size_t size)
{
    static long written;
    long room = fault("FAULT_DISK");
    if (room && written + (long)size > room) {
        errno = ENOSPC;
        return -1;
    }
    written += (long)size;
    return write(fd, data, size);
}

static inline int fault_rename(const char *from, const char *to)
{
    const char *when = getenv("FAULT_RENAME");
    if (when && !strcmp(when, "before"))
        raise(SIGKILL);
    int result = rename(from, to);
    if (when)
        raise(SIGKILL);
    return result;
}

#ifdef __APPLE__
#include <sys/clonefile.h>
static inline int fault_clone(int from, int dir, const char *to, uint32_t flags)
{
    if (fault("FAULT_COPY") || fault("FAULT_DISK")) {
        errno = ENOTSUP;
        return -1;
    }
    return fclonefileat(from, dir, to, flags);
}
#define fclonefileat fault_clone
#endif

#define fsync fault_fsync
#define write fault_write
#define rename fault_rename
