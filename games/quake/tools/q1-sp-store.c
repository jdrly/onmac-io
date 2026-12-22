#include "q1-sp.h"

#include <ctype.h>
#include <errno.h>
#include <ftw.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>

const char *stage;

static bool entered;

void die(const char *format, ...)
{
    va_list arguments;
    va_start(arguments, format);
    fputs("q1-sp: ", stderr);
    vfprintf(stderr, format, arguments);
    fputc('\n', stderr);
    va_end(arguments);
    if (stage)
        remove_tree(stage);
    exit(1);
}

static int remove_entry(const char *path, const struct stat *st, int type, struct FTW *walk)
{
    (void)st;
    (void)type;
    (void)walk;
    return remove(path);
}

void remove_tree(const char *path)
{
    nftw(path, remove_entry, 16, FTW_DEPTH | FTW_PHYS);
}

static bool is_dir(const char *path)
{
    struct stat st;
    return !lstat(path, &st) && S_ISDIR(st.st_mode);
}

void make_dir(const char *path)
{
    if (mkdir(path, 0755) && errno != EEXIST)
        die("%s: %s", path, strerror(errno));
    if (!is_dir(path))
        die("%s is not a real folder", path);
}

bool enter_store(const char *path, bool create)
{
    if (create)
        make_dir(path);
    entered = is_dir(path) && !chdir(path);
    if (create && !entered)
        die("%s: %s", path, strerror(errno));
    return entered;
}

static struct flock whole(short type)
{
    return (struct flock){.l_type = type, .l_whence = SEEK_SET};
}

short store_use(unsigned long long *done, unsigned long long *total)
{
    struct flock lock = whole(F_WRLCK);
    char line[64] = "";
    int fd = open("lock", O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0)
        return F_UNLCK;
    if (fcntl(fd, F_GETLK, &lock))
        lock.l_type = F_UNLCK;
    if (lock.l_type == F_WRLCK && pread(fd, line, sizeof line - 1, 0) > 0)
        sscanf(line, "%llu %llu", done, total);
    close(fd);
    return lock.l_type;
}

int hold_store(short type)
{
    struct flock lock = whole(type);
    int fd = open("lock", O_RDWR | O_CREAT | O_NOFOLLOW | (type == F_WRLCK ? O_CLOEXEC : 0), 0644);
    if (fd < 0)
        die("lock: %s", strerror(errno));
    if (fcntl(fd, F_SETLK, &lock)) {
        if (errno != EACCES && errno != EAGAIN)
            die("lock: %s", strerror(errno));
        unsigned long long done, total;
        die("%s", store_use(&done, &total) == F_RDLCK ? "Quake is running: quit it first" : "an import is running: wait for it");
    }
    if (type == F_WRLCK && ftruncate(fd, 0))
        die("lock: %s", strerror(errno));
    return fd;
}

static unsigned generation(const char *name)
{
    size_t length = strspn(name, "0123456789");
    return length && length < 10 && !name[length] && *name != '0' ? (unsigned)atoi(name) : 0;
}

unsigned active_generation(void)
{
    unsigned active = 0;
    DIR *dir = is_dir("data") ? opendir("data") : NULL;
    for (struct dirent *entry; dir && (entry = readdir(dir)); )
        if (generation(entry->d_name) > active)
            active = generation(entry->d_name);
    if (dir)
        closedir(dir);
    return active;
}

void retire_generations(unsigned keep)
{
    DIR *dir = opendir("data");
    for (struct dirent *entry; dir && (entry = readdir(dir)); ) {
        unsigned number = generation(entry->d_name);
        if (!number || number == keep)
            continue;
        char *path = join("data", entry->d_name);
        remove_tree(path);
        free(path);
    }
    if (dir)
        closedir(dir);
}

static int game_of(const char *path)
{
    for (int g = HIPNOTIC; g < GAMES; g++) {
        size_t length = strlen(game_names[g]);
        if (!strncmp(path, game_names[g], length) && path[length] == '/')
            return g;
    }
    return ID1;
}

static void load_flavor(int kind, Flavor *flavor)
{
    char *path = join(flavor->dir, ".manifest"), *line = NULL;
    size_t capacity = 0;
    unsigned broken = 0;
    FILE *manifest = fopen(path, "r");
    if (!manifest)
        return;
    bool known = getline(&line, &capacity, manifest) > 0 && !strcmp(line, "sp_manifest=1\n");
    while (known && getline(&line, &capacity, manifest) > 0) {
        unsigned long long size;
        int name = 0;
        char *end = strchr(line, '\n');
        if (end)
            *end = 0;
        if (!end || sscanf(line, "%llu %n", &size, &name) != 1 || !line[name] || line[name] == '/' || strstr(line + name, "..")) {
            broken = ~0u;
            break;
        }
        File file = {.from = join("", line + name), .state = MISSING, .kind = LOOSE, .game = game_of(line + name), .track = -1};
        file.to = file.from;
        char *staged = join(flavor->dir, file.from);
        if (!lstat(staged, &file.st) && S_ISREG(file.st.st_mode))
            file.state = (uint64_t)file.st.st_size == size ? OK : TRUNCATED;
        free(staged);
        flavor->available |= 1u << file.game;
        broken |= (unsigned)(file.state != OK) << file.game;
        add_file(flavor, file);
    }
    fclose(manifest);
    flavor->available &= ~broken & ((1u << flavor_games[kind]) - 1);
    flavor->ready = flavor->available & 1u << ID1;
}

void load_installed(Flavor *installed)
{
    char path[64];
    unsigned active = active_generation();
    for (int kind = 0; active && kind < FLAVORS; kind++) {
        snprintf(path, sizeof path, "data/%u/%s", active, flavor_names[kind]);
        installed[kind].dir = join("", path);
        load_flavor(kind, &installed[kind]);
    }
}

bool safe_name(int kind, const char *name)
{
    size_t length = strlen(name);
    for (size_t i = 0; i < length; i++)
        if (!isalnum((unsigned char)name[i]) && name[i] != '_' && (!i || !strchr("-+.", name[i])))
            return false;
    for (int g = 0; g < flavor_games[kind]; g++)
        if (!strcasecmp(name, game_names[g]))
            return false;
    return length && length < 64 && !strstr(name, "..");
}

State check_mod(DIR *dir)
{
    static const char *const files[] = {"progs.dat", "csprogs.dat"};
    static const char *const folders[] = {"maps", "progs", "gfx", "sound"};
    char found[16];
    struct stat st;
    unsigned packs;
    State state = check_packs(dir, &packs);
    if (state != OK || packs)
        return state;
    for (int i = 0; i < 2; i++)
        if (lookup(dir, files[i], S_IFREG, found, &st) == OK)
            return OK;
    for (int i = 0; i < 4; i++) {
        if (lookup(dir, folders[i], S_IFDIR, found, &st) != OK)
            continue;
        int fd = openat(dirfd(dir), found, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        DIR *assets = fd < 0 ? NULL : fdopendir(fd);
        int entries = 0;
        while (assets && readdir(assets))
            entries++;
        if (assets)
            closedir(assets);
        if (entries > 2)
            return OK;
    }
    return MISSING;
}

static int by_mod(const void *a, const void *b)
{
    return strcasecmp(((const Mod *)a)->name, ((const Mod *)b)->name);
}

Mods load_mods(int kind)
{
    static Mods loaded[FLAVORS];
    Mods *mods = &loaded[kind];
    char *root = join("mods", flavor_names[kind]);
    DIR *dir = !mods->items && entered && is_dir("mods") && is_dir(root) ? opendir(root) : NULL;
    for (struct dirent *entry; dir && (entry = readdir(dir)); ) {
        struct stat st;
        if (*entry->d_name == '.' || fstatat(dirfd(dir), entry->d_name, &st, AT_SYMLINK_NOFOLLOW) || S_ISREG(st.st_mode))
            continue;
        Mod mod = {.name = join("", entry->d_name), .state = UNSAFE};
        char *path = join(root, mod.name);
        DIR *content = S_ISDIR(st.st_mode) && safe_name(kind, mod.name) ? opendir(path) : NULL;
        if (content) {
            mod.state = check_mod(content);
            mod.local = !faccessat(dirfd(content), ".manifest", F_OK, 0);
            closedir(content);
        }
        free(path);
        mods->items = grow(mods->items, mods->count, sizeof mod);
        mods->items[mods->count++] = mod;
    }
    if (dir)
        closedir(dir);
    free(root);
    if (mods->count)
        qsort(mods->items, mods->count, sizeof *mods->items, by_mod);
    for (size_t i = 1; i < mods->count; i++)
        if (!strcasecmp(mods->items[i - 1].name, mods->items[i].name))
            mods->items[i - 1].state = mods->items[i].state = COLLISION;
    return *mods;
}

int flavor_of(const char *name)
{
    int kind = 0;
    while (kind < FLAVORS && strcmp(name, flavor_names[kind]))
        kind++;
    return kind;
}

void run_game(const char *store, int kind, const char *game, char **command, int count)
{
    Flavor installed[FLAVORS] = {0};
    int g = 0;
    if (!enter_store(store, false))
        die("nothing is imported yet");
    hold_store(F_RDLCK);
    load_installed(installed);
    const Flavor *flavor = &installed[kind];
    while (g < flavor_games[kind] && strcmp(game, game_names[g]))
        g++;
    bool playable = g < GAMES && flavor->available >> g & 1;
    Mods mods = load_mods(kind);
    for (size_t i = 0; i < mods.count; i++)
        playable |= mods.items[i].state == OK && !strcmp(game, mods.items[i].name);
    if (!flavor->ready || !playable)
        die("%s/%s is not imported", flavor_names[kind], game);

    char *data = realpath(flavor->dir, NULL), *root = realpath(".", NULL);
    char *addons = join("mods", flavor_names[kind]), *profile = join("profiles", flavor_names[kind]);
    char **line = calloc((size_t)count + 9, sizeof *line);
    if (!data || !root || !line)
        die("%s", strerror(errno));
    make_dir("mods");
    make_dir(addons);
    make_dir("profiles");
    make_dir(profile);
    char *launch[] = {
        command[0], "-basedir", data, "-basedir", join(root, addons), "-profile", join(root, profile), "-game", (char *)(uintptr_t)game
    };
    int used = g == ID1 ? 7 : 9;
    memcpy(line, launch, (size_t)used * sizeof *line);
    memcpy(line + used, command + 1, (size_t)(count - 1) * sizeof *line);
    execv(command[0], line);
    die("%s: %s", command[0], strerror(errno));
}
