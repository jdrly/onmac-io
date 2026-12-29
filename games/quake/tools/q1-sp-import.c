#include "q1-sp.h"

#include <ctype.h>
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>

#ifdef __APPLE__
#include <sys/clonefile.h>
#define MODIFIED(st) ((st)->st_mtimespec)
#define exchange(a, b) renameatx_np(AT_FDCWD, a, AT_FDCWD, b, RENAME_SWAP)
#else
#define MODIFIED(st) ((st)->st_mtim)
#define exchange(a, b) renameat2(AT_FDCWD, a, AT_FDCWD, b, RENAME_EXCHANGE)
#endif

enum { CHUNK = 4 << 20, REPORT = 8 << 20, DEEPEST = 16 };

typedef struct {
    File *file;
    const char *dir;
    int source;
    bool linked;
} Step;

static Step *steps;
static size_t step_count;
static uint64_t done, shown, total;
static int lock_fd;
static volatile sig_atomic_t stopped;

static void stop(int signal)
{
    stopped = signal;
}

static void check_stop(void)
{
    if (!stopped)
        return;
    remove_tree(stage);
    _exit(128 + stopped);
}

static void begin(const char *path)
{
    struct sigaction action = {.sa_handler = stop};
    sigaction(SIGINT, &action, NULL);
    sigaction(SIGTERM, &action, NULL);
    sigaction(SIGHUP, &action, NULL);
    signal(SIGPIPE, SIG_IGN);
    remove_tree(path);
    make_dir(path);
    stage = path;
}

static void report(uint64_t bytes)
{
    char line[48];
    done += bytes;
    if (bytes && done < total && done - shown < REPORT)
        return;
    shown = done;
    int length = snprintf(line, sizeof line, "%020llu %020llu\n", (unsigned long long)done, (unsigned long long)total);
    if (pwrite(lock_fd, line, (size_t)length, 0) != length && errno != ENOSPC)
        die("lock: %s", strerror(errno));
    printf("progress=%llu/%llu\n", (unsigned long long)done, (unsigned long long)total);
    fflush(stdout);
}

static bool same(const struct stat *a, const struct stat *b)
{
    return a->st_dev == b->st_dev && a->st_ino == b->st_ino && a->st_size == b->st_size &&
           MODIFIED(a).tv_sec == MODIFIED(b).tv_sec && MODIFIED(a).tv_nsec == MODIFIED(b).tv_nsec;
}

static void make_parents(char *path)
{
    for (char *slash = path + strlen(stage); (slash = strchr(slash + 1, '/')); *slash = '/') {
        *slash = 0;
        if (mkdir(path, 0755) && errno != EEXIST)
            die("%s: %s", path, strerror(errno));
    }
}

static int copy_bytes(int in, const File *file, const char *target)
{
    static char buffer[CHUNK];
    int out = open(target, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0644);
    if (out < 0)
        die("%s: %s", file->to, strerror(errno));
    for (ssize_t length; (length = read(in, buffer, sizeof buffer)); report((uint64_t)length)) {
        if (length < 0 && errno == EINTR)
            length = 0;
        if (length < 0)
            die("%s: %s", file->from, strerror(errno));
        for (ssize_t at = 0, written; at < length; at += written) {
            check_stop();
            written = write(out, buffer + at, (size_t)(length - at));
            if (written < 0 && errno == EINTR)
                written = 0;
            if (written < 0)
                die("%s: %s", file->to, strerror(errno));
        }
    }
    return out;
}

static int clone_file(int in, const File *file, const char *target)
{
#ifdef __APPLE__
    struct stat st;
    if (fclonefileat(in, AT_FDCWD, target, CLONE_NOOWNERCOPY))
        return -1;
    int out = open(target, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (out < 0 || fstat(out, &st) || (st.st_flags & UF_IMMUTABLE && fchflags(out, st.st_flags & ~(unsigned)UF_IMMUTABLE)) ||
        fchmod(out, 0644))
        die("%s: %s", file->to, strerror(errno));
    report((uint64_t)st.st_size);
    return out;
#else
    (void)in;
    (void)file;
    (void)target;
    return -1;
#endif
}

static State stage_file(const Step *step, const char *target)
{
    const File *file = step->file;
    struct stat st;
    if (step->linked && !linkat(step->source, file->from, AT_FDCWD, target, 0)) {
        report((uint64_t)file->st.st_size);
        return OK;
    }
    int in = openat(step->source, file->from, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (in < 0 || fstat(in, &st) || !same(&st, &file->st))
        die("%s changed during the import", file->from);
    int out = clone_file(in, file, target);
    if (out < 0)
        out = copy_bytes(in, file, target);
    close(in);
    if (fstat(out, &st) || st.st_size != file->st.st_size)
        die("%s changed during the import", file->from);
    State state = check_content(file->kind, out, (uint64_t)st.st_size);
    if (fsync(out) || close(out))
        die("%s: %s", file->to, strerror(errno));
    return state;
}

static void add_step(File *file, const char *dir, int source, bool linked)
{
    steps = grow(steps, step_count, sizeof *steps);
    steps[step_count++] = (Step){file, dir, source, linked};
    total += (uint64_t)file->st.st_size;
}

static void run_steps(void)
{
    char target[PATH_MAX], parent[PATH_MAX] = "";
    report(0);
    for (size_t i = 0; i < step_count; i++) {
        const Step *step = &steps[i];
        File *file = step->file;
        check_stop();
        if ((size_t)snprintf(target, sizeof target, "%s/%s/%s", stage, step->dir, file->to) >= sizeof target)
            die("%s: %s", file->to, strerror(ENAMETOOLONG));
        size_t length = (size_t)(strrchr(target, '/') - target);
        if (strncmp(target, parent, length) || parent[length]) {
            make_parents(target);
            memcpy(parent, target, length);
            parent[length] = 0;
        }
        file->state = stage_file(step, target);
        if (file->state != OK && file->kind < OGG)
            die("%s is %s", file->from, state_names[file->state]);
        if (file->state != OK && unlink(target))
            die("%s: %s", target, strerror(errno));
    }
    for (size_t i = 0; i < step_count; i++) {
        struct stat st;
        const File *file = steps[i].file;
        if (fstatat(steps[i].source, file->from, &st, AT_SYMLINK_NOFOLLOW) || !same(&st, &file->st))
            die("%s changed during the import", file->from);
    }
}

static void write_manifest(const char *dir)
{
    char path[64];
    snprintf(path, sizeof path, "%s/%s/.manifest", stage, dir);
    FILE *manifest = fopen(path, "wx");
    if (!manifest)
        die("%s: %s", path, strerror(errno));
    fputs("sp_manifest=1\n", manifest);
    for (size_t i = 0; i < step_count; i++) {
        const File *file = steps[i].file;
        if (!strcmp(steps[i].dir, dir) && file->state == OK)
            fprintf(manifest, "%llu %s\n", (unsigned long long)file->st.st_size, file->to);
    }
    if (fflush(manifest) || fsync(fileno(manifest)) || ferror(manifest))
        die("%s: %s", path, strerror(errno));
#ifdef __APPLE__
    fcntl(fileno(manifest), F_FULLFSYNC);
#endif
    if (fclose(manifest))
        die("%s: %s", path, strerror(errno));
}

static bool inside(const char *path, const char *top)
{
    char at[PATH_MAX];
    struct stat st, last = {0}, wanted;
    if (stat(top, &wanted) || (size_t)snprintf(at, sizeof at, "%s", path) >= sizeof at)
        return true;
    for (size_t length = strlen(at); !stat(at, &st); last = st, length += 3) {
        if (st.st_dev == wanted.st_dev && st.st_ino == wanted.st_ino)
            return true;
        if (st.st_dev == last.st_dev && st.st_ino == last.st_ino)
            return false;
        if (length + 4 > sizeof at)
            return true;
        memcpy(at + length, "/..", 4);
    }
    return true;
}

static int open_source(const char *dir)
{
    int fd = open(dir, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (fd < 0)
        die("%s: %s", dir, strerror(errno));
    return fd;
}

static char *resolve(const char *path)
{
    char *real = realpath(path, NULL);
    if (!real)
        die("%s: %s", path, strerror(errno));
    return real;
}

void import_data(const char *store)
{
    Flavor installed[FLAVORS] = {0};
    bool useful = false;
    for (int kind = 0; kind < FLAVORS; kind++)
        if (best[kind].source)
            best[kind].dir = resolve(best[kind].dir);
    enter_store(store, true);
    lock_fd = hold_store(F_WRLCK);
    make_dir("data");
    unsigned active = active_generation();
    retire_generations(active);
    load_installed(installed);
    for (int kind = 0; kind < FLAVORS; kind++) {
        Flavor *new = &best[kind], *old = &installed[kind];
        if (new->source && inside(new->dir, "."))
            die("%s is inside the import folder", new->dir);
        unsigned taken = new->ready ? new->available : old->ready ? new->available & ~(1u << ID1) : 0;
        int source = taken ? open_source(new->dir) : -1;
        useful |= taken != 0;
        for (size_t i = 0; i < new->count; i++)
            if (taken >> new->files[i].game & 1 && new->files[i].state == OK)
                add_step(&new->files[i], flavor_names[kind], source, false);
        unsigned kept = old->available & ~taken;
        source = kept ? open(old->dir, O_RDONLY | O_DIRECTORY | O_CLOEXEC) : -1;
        for (size_t i = 0; i < old->count; i++)
            if (kept >> old->files[i].game & 1)
                add_step(&old->files[i], flavor_names[kind], source, true);
    }
    if (!useful) {
        print_problems(installed);
        fflush(stdout);
        die("no complete game data to import");
    }
    begin("data/.new");
    run_steps();
    for (int kind = 0; kind < FLAVORS; kind++)
        for (size_t i = 0; i < step_count; i++)
            if (!strcmp(steps[i].dir, flavor_names[kind])) {
                write_manifest(flavor_names[kind]);
                break;
            }
    char next[32];
    snprintf(next, sizeof next, "data/%u", active + 1);
    check_stop();
    if (rename(stage, next))
        die("%s: %s", next, strerror(errno));
    stage = NULL;
    retire_generations(active + 1);
    memset(installed, 0, sizeof installed);
    load_installed(installed);
    print_games("sp_installed", installed, true);
    print_problems(installed);
}

static bool executable(const char *name)
{
    static const char *const suffixes[] = {".exe", ".dll", ".dylib", ".so"};
    size_t length = strlen(name);
    for (int i = 0; i < 4; i++) {
        size_t suffix = strlen(suffixes[i]);
        if (length >= suffix && !strcasecmp(name + length - suffix, suffixes[i]))
            return true;
    }
    return strstr(name, ".so.") != NULL;
}

static int by_entry(const void *a, const void *b)
{
    return strcasecmp(*(char *const *)a, *(char *const *)b);
}

static void check_name(const char *name, const char *path)
{
    const char *suffix = strrchr(name, '.');
    for (const char *c = name; *c; c++)
        if (iscntrl((unsigned char)*c) || *c == '\\')
            die("a file name contains control characters or a backslash");
    if (executable(name))
        die("%s is a program or library", path);
    if (suffix && in_flight(suffix))
        die("%s is still being written", path);
}

static bool is_pack(const char *name)
{
    size_t digits = strncasecmp(name, "pak", 3) ? 0 : strspn(name + 3, "0123456789");
    return digits && !strcasecmp(name + 3 + digits, ".pak");
}

static void walk(Flavor *mod, int parent, const char *name, const char *path, int depth)
{
    char **names = NULL;
    size_t count = 0;
    int fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    DIR *dir = fd < 0 ? NULL : fdopendir(fd);
    if (!dir)
        die("%s: %s", path, strerror(errno));
    if (depth > DEEPEST)
        die("%s is nested too deep", path);
    for (struct dirent *entry; (entry = readdir(dir)); ) {
        if (*entry->d_name == '.')
            continue;
        names = grow(names, count, sizeof *names);
        names[count++] = join("", entry->d_name);
    }
    if (count)
        qsort(names, count, sizeof *names, by_entry);
    for (size_t i = 0; i < count; i++) {
        File file = {.from = join(path, names[i]), .kind = LOOSE};
        check_name(names[i], file.from);
        if (i && !strcasecmp(names[i - 1], names[i]))
            die("%s and %s differ only in case", names[i - 1], names[i]);
        if (fstatat(fd, names[i], &file.st, AT_SYMLINK_NOFOLLOW))
            die("%s: %s", file.from, strerror(errno));
        if (S_ISDIR(file.st.st_mode)) {
            walk(mod, fd, names[i], file.from, depth + 1);
            continue;
        }
        if (!S_ISREG(file.st.st_mode))
            die("%s is %s", file.from, S_ISLNK(file.st.st_mode) ? "a symbolic link" : "not a regular file");
        file.to = join("", file.from);
        if (!*path && is_pack(names[i])) {
            file.kind = PAK;
            for (char *c = file.to; *c; c++)
                *c = (char)tolower((unsigned char)*c);
        }
        add_file(mod, file);
    }
    closedir(dir);
}

void import_mod(const char *store, int kind, const char *path, const char *name)
{
    Flavor mod = {0};
    bool replace = false;
    path = resolve(path);
    name = name ? name : strrchr(path, '/') + 1;
    if (!safe_name(kind, name))
        die("the mod needs another name: letters, digits and _-+. up to 63 characters, not a campaign's name");
    enter_store(store, true);
    int source = open_source(path);
    if (inside(path, "."))
        die("%s is inside the import folder", path);
    if (inside(".", path))
        die("%s contains the import folder", path);
    lock_fd = hold_store(F_WRLCK);
    char *root = join("mods", flavor_names[kind]), *target = join(root, name);
    make_dir("mods");
    make_dir(root);
    Mods mods = load_mods(kind);
    for (size_t i = 0; i < mods.count; i++) {
        const Mod *known = &mods.items[i];
        if (strcasecmp(known->name, name))
            continue;
        if (strcmp(known->name, name))
            die("%s is already imported as %s", name, known->name);
        if (!known->local && known->state != MISSING)
            die("%s is already used by a downloaded add-on: choose another name", name);
        replace = true;
    }
    walk(&mod, source, ".", "", 0);
    for (size_t i = 0; i < mod.count; i++)
        add_step(&mod.files[i], ".", source, false);
    begin("mods/.new");
    run_steps();
    DIR *staged = opendir(stage);
    State state = staged ? check_mod(staged) : UNREADABLE;
    if (staged)
        closedir(staged);
    if (state != OK)
        die("%s has nothing Quake can load", path);
    write_manifest(".");
    check_stop();
    if (replace ? exchange(stage, target) : rename(stage, target))
        die("%s: %s", target, strerror(errno));
    if (replace)
        remove_tree(stage);
    stage = NULL;
    printf("sp_mod=%s/%s\n", flavor_names[kind], name);
}
