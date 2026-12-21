#define _DARWIN_C_SOURCE
#define _POSIX_C_SOURCE 200809L

#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

enum { MAX_ENTRIES = 2048, SETTLE_SECONDS = 5, TRACKS = 100, WHOLE_DIR = -1 };
enum { ID1, HIPNOTIC, ROGUE, DOPA, MG1, MG3, GAMES };
enum { CLASSIC, RERELEASE, FLAVORS };

typedef enum {
    MISSING, OK, GROWING, COLLISION, UNREADABLE, BAD_HEADER,
    BAD_DIRECTORY, TRUNCATED, TOO_MANY_ENTRIES, BAD_MARKERS
} State;

static const char *const state_names[] = {
    "missing", "ok", "growing", "case-collision", "unreadable", "bad-header",
    "bad-directory", "truncated", "too-many-entries", "bad-markers"
};
static const char *const game_names[GAMES] = {"id1", "hipnotic", "rogue", "dopa", "mg1", "mg3"};
static const char *const flavor_names[FLAVORS] = {"classic", "rerelease"};
static const int flavor_games[FLAVORS] = {DOPA, GAMES};

static const char *const markers[] = {
    "maps/start.bsp", "progs.dat", "gfx.wad", "maps/e2m1.bsp", "gfx/pop.lmp"
};
enum { SHAREWARE = 0x07, REGISTERED = 0x18, POP = 4, ANY_MAP = 0x20, POP_BYTES = 256 };

typedef struct {
    char name[56];
    unsigned char offset[4], length[4];
} Entry;

typedef struct {
    State state, tracks[TRACKS];
    int culprit;
    unsigned packs, first, marks;
    bool localized;
} Game;

typedef struct {
    const char *source;
    char *dir;
    Game games[GAMES];
    State kpf;
    uint64_t bytes;
    unsigned available;
    bool ready, localized, collided;
} Flavor;

typedef State (*Reader)(int fd, uint64_t size, unsigned *marks);

static Flavor best[FLAVORS];
static const char *denied;
static time_t now;
static bool busy;

static uint32_t le32(const unsigned char *b)
{
    return b[0] | (uint32_t)b[1] << 8 | (uint32_t)b[2] << 16 | (uint32_t)b[3] << 24;
}

static bool in_flight(const char *suffix)
{
    return !strcasecmp(suffix, ".tmp") || !strcasecmp(suffix, ".download") ||
           !strcasecmp(suffix, ".downloading") || !strcasecmp(suffix, ".part");
}

static State lookup(DIR *dir, const char *want, mode_t type, char *found, struct stat *st)
{
    size_t length = strlen(want);
    State state = MISSING;
    bool partial = false;
    struct stat info;
    memset(st, 0, sizeof *st);
    rewinddir(dir);
    for (struct dirent *entry; (entry = readdir(dir)); ) {
        const char *name = entry->d_name;
        if (strncasecmp(name, want, length))
            continue;
        if (type == S_IFREG && in_flight(name + length))
            partial = true;
        if (name[length] || fstatat(dirfd(dir), name, &info, AT_SYMLINK_NOFOLLOW) ||
            (info.st_mode & S_IFMT) != type)
            continue;
        if (state != MISSING)
            return COLLISION;
        state = OK;
        memcpy(found, name, length + 1);
        *st = info;
    }
    return partial ? GROWING : state;
}

static DIR *open_dir(int parent, const char *name)
{
    int fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    DIR *dir = fd < 0 ? NULL : fdopendir(fd);
    if (!dir && fd >= 0)
        close(fd);
    return dir;
}

static State enter(DIR *parent, const char *want, char *found, DIR **dir)
{
    struct stat st;
    State state = lookup(parent, want, S_IFDIR, found, &st);
    *dir = state == OK ? open_dir(dirfd(parent), found) : NULL;
    return state == OK && !*dir ? UNREADABLE : state;
}

static bool settling(const struct stat *st)
{
    return busy || (st->st_mtime > now - SETTLE_SECONDS && st->st_mtime < now + SETTLE_SECONDS);
}

static State read_file(DIR *dir, const char *name, const struct stat *st, Reader reader, unsigned *marks)
{
    if (settling(st))
        return GROWING;
    int fd = openat(dirfd(dir), name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0)
        return UNREADABLE;
    State state = reader(fd, (uint64_t)st->st_size, marks);
    close(fd);
    return state;
}

static State check_file(DIR *dir, const char *want, Reader reader, unsigned *marks, uint64_t *bytes)
{
    char name[32];
    struct stat st;
    State state = lookup(dir, want, S_IFREG, name, &st);
    *bytes += (uint64_t)st.st_size;
    return state == OK ? read_file(dir, name, &st, reader, marks) : state;
}

static int by_name(const void *a, const void *b)
{
    return strcasecmp(*(const char *const *)a, *(const char *const *)b);
}

static State read_pak(int fd, uint64_t size, unsigned *marks)
{
    static Entry entries[MAX_ENTRIES];
    static const char *names[MAX_ENTRIES];
    unsigned char header[12];
    if (pread(fd, header, sizeof header, 0) != (ssize_t)sizeof header)
        return TRUNCATED;
    if (memcmp(header, "PACK", 4))
        return BAD_HEADER;
    uint32_t offset = le32(header + 4), length = le32(header + 8);
    if (offset < sizeof header || offset > INT32_MAX || !length || length % sizeof(Entry))
        return BAD_DIRECTORY;
    if (length > sizeof entries)
        return TOO_MANY_ENTRIES;
    if ((uint64_t)offset + length > size)
        return TRUNCATED;
    if (pread(fd, entries, length, offset) != (ssize_t)length)
        return UNREADABLE;

    size_t count = length / sizeof(Entry);
    for (size_t i = 0; i < count; i++) {
        const Entry *entry = &entries[i];
        const char *end = memchr(entry->name, 0, sizeof entry->name);
        uint32_t start = le32(entry->offset), bytes = le32(entry->length);
        if (!end)
            return BAD_DIRECTORY;
        if ((uint64_t)start + bytes > size)
            return TRUNCATED;
        if (start > INT32_MAX || bytes > INT32_MAX)
            return BAD_DIRECTORY;
        names[i] = entry->name;
        for (unsigned m = 0; m < sizeof markers / sizeof *markers; m++)
            if (!strcmp(entry->name, markers[m]) && (m != POP || bytes == POP_BYTES))
                *marks |= 1u << m;
        if (end - entry->name > 9 && !strncmp(entry->name, "maps/", 5) && !strcmp(end - 4, ".bsp"))
            *marks |= ANY_MAP;
    }
    qsort(names, count, sizeof *names, by_name);
    for (size_t i = 1; i < count; i++)
        if (!strcasecmp(names[i - 1], names[i]) && strcmp(names[i - 1], names[i]))
            return COLLISION;
    return OK;
}

static State read_kpf(int fd, uint64_t size, unsigned *marks)
{
    enum { RECORD = 22, TAIL = RECORD + UINT16_MAX };
    static unsigned char tail[TAIL];
    size_t length = size < TAIL ? (size_t)size : TAIL;
    uint64_t start = size - length;
    (void)marks;
    if (pread(fd, tail, 4, 0) != 4)
        return TRUNCATED;
    if (memcmp(tail, "PK\3\4", 4))
        return BAD_HEADER;
    if (pread(fd, tail, length, (off_t)start) != (ssize_t)length)
        return UNREADABLE;
    for (size_t at = length < RECORD ? 0 : length - RECORD + 1; at-- > 0; ) {
        const unsigned char *record = tail + at;
        if (!memcmp(record, "PK\5\6", 4) && at + RECORD + record[20] + record[21] * 256u == length)
            return (uint64_t)le32(record + 12) + le32(record + 16) <= start + at ? OK : TRUNCATED;
    }
    return TRUNCATED;
}

static State read_ogg(int fd, uint64_t size, unsigned *marks)
{
    char magic[4];
    (void)size;
    (void)marks;
    return pread(fd, magic, 4, 0) == 4 && !memcmp(magic, "OggS", 4) ? OK : BAD_HEADER;
}

static void scan_music(DIR *parent, Game *game, uint64_t *bytes)
{
    char found[8];
    DIR *dir;
    struct stat st;
    if (enter(parent, "music", found, &dir) != OK)
        return;
    for (struct dirent *entry; (entry = readdir(dir)); ) {
        const char *name = entry->d_name;
        if (strncasecmp(name, "track", 5) || !isdigit((unsigned char)name[5]) ||
            !isdigit((unsigned char)name[6]) || strncasecmp(name + 7, ".ogg", 4))
            continue;
        State *track = &game->tracks[(name[5] - '0') * 10 + name[6] - '0'];
        if (in_flight(name + 11))
            *track = GROWING;
        if (name[11] || fstatat(dirfd(dir), name, &st, AT_SYMLINK_NOFOLLOW) || !S_ISREG(st.st_mode))
            continue;
        *bytes += (uint64_t)st.st_size;
        if (*track == MISSING)
            *track = read_file(dir, name, &st, read_ogg, NULL);
        else if (*track != GROWING)
            *track = COLLISION;
    }
    closedir(dir);
}

static bool scan_localization(DIR *parent)
{
    char found[16];
    DIR *dir;
    struct stat st;
    bool localized = false;
    if (enter(parent, "localization", found, &dir) != OK)
        return false;
    for (struct dirent *entry; !localized && (entry = readdir(dir)); ) {
        size_t length = strlen(entry->d_name);
        localized = length > 8 && !strncasecmp(entry->d_name, "loc_", 4) &&
                    !strcasecmp(entry->d_name + length - 4, ".txt") &&
                    !fstatat(dirfd(dir), entry->d_name, &st, AT_SYMLINK_NOFOLLOW) &&
                    S_ISREG(st.st_mode) && st.st_size && !settling(&st);
    }
    closedir(dir);
    return localized;
}

static void scan_game(DIR *root, const char *want, Game *game, uint64_t *bytes)
{
    char name[32];
    DIR *dir;
    game->state = enter(root, want, name, &dir);
    game->culprit = game->state == MISSING ? 0 : WHOLE_DIR;
    if (game->state != OK)
        return;
    for (int i = 0; ; i++) {
        unsigned marks = 0;
        snprintf(name, sizeof name, "pak%d.pak", i);
        State state = check_file(dir, name, read_pak, &marks, bytes);
        if (state != MISSING)
            game->packs++;
        else if (i)
            break;
        if (state != OK && game->state == OK) {
            game->state = state;
            game->culprit = i;
        }
        if (!i)
            game->first = marks;
        game->marks |= marks;
    }
    scan_music(dir, game, bytes);
    game->localized = scan_localization(dir);
    closedir(dir);
}

static void fail(Game *game, State state, int culprit)
{
    if (game->state == OK) {
        game->state = state;
        game->culprit = culprit;
    }
}

static bool has(unsigned marks, unsigned wanted)
{
    return (marks & wanted) == wanted;
}

static unsigned available_games(const Flavor *flavor)
{
    unsigned count = 0;
    for (int g = 0; g < GAMES; g++)
        count += flavor->available >> g & 1;
    return count;
}

static void consider(int kind, Flavor *candidate)
{
    Flavor *current = &best[kind];
    bool present = candidate->collided || (kind == RERELEASE && candidate->kpf != MISSING);
    for (int g = 0; g < flavor_games[kind]; g++) {
        const Game *game = &candidate->games[g];
        present |= game->packs || game->state != MISSING;
        candidate->available |= (unsigned)(game->state == OK) << g;
    }
    if (!present)
        return;
    if (current->source) {
        if (candidate->ready != current->ready) {
            if (current->ready)
                return;
        } else {
            unsigned ours = available_games(candidate), theirs = available_games(current);
            if (ours < theirs || (ours == theirs && candidate->bytes <= current->bytes))
                return;
        }
    }
    *current = *candidate;
}

static void scan_root(DIR *root, const char *source, char *path, bool named)
{
    Flavor flavor = {.source = source, .dir = path};
    Game *base = &flavor.games[ID1];
    scan_game(root, game_names[ID1], base, &flavor.bytes);
    bool remaster = named || has(base->first, REGISTERED);
    if (remaster || base->packs < 2)
        flavor.kpf = check_file(root, "QuakeEX.kpf", read_kpf, NULL, &flavor.bytes);
    int kind = remaster || flavor.kpf != MISSING ? RERELEASE : CLASSIC;
    for (int g = HIPNOTIC; g < flavor_games[kind]; g++)
        scan_game(root, game_names[g], &flavor.games[g], &flavor.bytes);
    flavor.localized = kind == RERELEASE && scan_localization(root);
    if (!has(base->first, kind == RERELEASE ? SHAREWARE | REGISTERED : SHAREWARE))
        fail(base, BAD_MARKERS, 0);
    if (kind == CLASSIC && base->packs < 2)
        fail(base, MISSING, 1);
    if (!has(base->marks, REGISTERED))
        fail(base, BAD_MARKERS, 1);
    for (int g = HIPNOTIC; g < flavor_games[kind]; g++)
        if (!(flavor.games[g].marks & ANY_MAP))
            fail(&flavor.games[g], BAD_MARKERS, 0);
    flavor.ready = base->state == OK && (kind == CLASSIC || flavor.kpf == OK);
    consider(kind, &flavor);
}

static char *join(const char *path, const char *name)
{
    size_t size = strlen(path) + strlen(name) + 2;
    char *joined = malloc(size);
    if (!joined)
        exit(1);
    snprintf(joined, size, "%s/%s", path, name);
    return joined;
}

static void scan_source(const char *source, char *path)
{
    char found[16];
    DIR *child;
    char *slash = strrchr(path, '/');
    if (slash && slash != path && !strcasecmp(slash + 1, game_names[ID1])) {
        *slash = 0;
        slash = strrchr(path, '/');
    }
    DIR *root = strpbrk(path, "\r\n") ? (errno = EINVAL, NULL) : opendir(path);
    if (!root) {
        if (errno != ENOENT && errno != ENOTDIR && !denied)
            denied = source;
        return;
    }
    bool named = slash && !strcasecmp(slash + 1, flavor_names[RERELEASE]);
    scan_root(root, source, path, named);
    State state = named ? MISSING : enter(root, flavor_names[RERELEASE], found, &child);
    if (state == OK) {
        scan_root(child, source, join(path, found), true);
        closedir(child);
    } else if (state == COLLISION) {
        Flavor collided = {.source = source, .dir = path, .collided = true};
        consider(RERELEASE, &collided);
    } else if (state == UNREADABLE && !denied) {
        denied = source;
    }
    closedir(root);
}

static const char *separator(bool *some)
{
    const char *text = *some ? "," : "";
    *some = true;
    return text;
}

static void print_flavor(int kind)
{
    const Flavor *flavor = &best[kind];
    const char *name = flavor_names[kind];
    bool some = false;
    printf("sp_%s_ready=%d\n", name, flavor->ready);
    printf("sp_%s_source=%s\n", name, flavor->source ? flavor->source : "");
    printf("sp_%s_dir=%s\n", name, flavor->source ? flavor->dir : "");
    printf("sp_%s_bytes=%llu\n", name, (unsigned long long)flavor->bytes);
    for (int g = 0; g < flavor_games[kind]; g++) {
        const Game *game = &flavor->games[g];
        bool any = false;
        printf("sp_%s_%s=%s\nsp_%s_%s_tracks=", name, game_names[g], state_names[game->state], name, game_names[g]);
        for (int t = 0; t < TRACKS; t++)
            if (game->tracks[t] == OK)
                printf("%s%d", separator(&any), t);
        putchar('\n');
    }
    if (kind != RERELEASE)
        return;
    printf("sp_rerelease_kpf=%s\nsp_rerelease_localization=", state_names[flavor->kpf]);
    if (flavor->localized)
        printf("%slocalization", separator(&some));
    for (int g = 0; g < GAMES; g++)
        if (flavor->games[g].localized)
            printf("%s%s/localization", separator(&some), game_names[g]);
    putchar('\n');
}

static void print_problems(int kind, bool *some)
{
    const Flavor *flavor = &best[kind];
    const char *name = flavor_names[kind];
    if (!flavor->source)
        return;
    if (flavor->collided) {
        printf("%s%s:%s", separator(some), name, state_names[COLLISION]);
        return;
    }
    for (int g = 0; g < flavor_games[kind]; g++) {
        const Game *game = &flavor->games[g];
        if (game->state != OK && (game->state != MISSING || game->packs || g == ID1)) {
            printf("%s%s/%s", separator(some), name, game_names[g]);
            if (game->culprit != WHOLE_DIR)
                printf("/pak%d.pak", game->culprit);
            printf(":%s", state_names[game->state]);
        }
        for (int t = 0; t < TRACKS; t++)
            if (game->tracks[t] > OK)
                printf("%s%s/%s/music/track%02d.ogg:%s", separator(some), name, game_names[g], t,
                       state_names[game->tracks[t]]);
    }
    if (kind == RERELEASE && flavor->kpf != OK)
        printf("%s%s/QuakeEX.kpf:%s", separator(some), name, state_names[flavor->kpf]);
}

int main(int argc, char **argv)
{
    bool some = false;
    if ((argc - 1) % 3) {
        fputs("usage: q1-sp-probe [<source> settled|growing <dir>]...\n", stderr);
        return 2;
    }
    now = time(NULL);
    for (int i = 1; i < argc; i += 3) {
        busy = !strcmp(argv[i + 1], "growing");
        scan_source(argv[i], argv[i + 2]);
    }
    puts("sp_schema=1");
    for (int kind = 0; kind < FLAVORS; kind++)
        print_flavor(kind);
    fputs("sp_available=", stdout);
    for (int kind = 0; kind < FLAVORS; kind++)
        for (int g = 0; g < flavor_games[kind]; g++)
            if (best[kind].available >> g & 1)
                printf("%s%s/%s", separator(&some), flavor_names[kind], game_names[g]);
    some = false;
    fputs("\nsp_installed=\nsp_problem=", stdout);
    if (denied)
        printf("%s%s:%s", separator(&some), denied, state_names[UNREADABLE]);
    for (int kind = 0; kind < FLAVORS; kind++)
        print_problems(kind, &some);
    putchar('\n');
    return fflush(stdout) ? 1 : 0;
}
