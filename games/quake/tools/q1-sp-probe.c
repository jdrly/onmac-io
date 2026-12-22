#include "q1-sp.h"

#include <ctype.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>
#include <unistd.h>

enum { MAX_ENTRIES = 2048, SETTLE_SECONDS = 5 };

const char *const state_names[] = {
    "missing", "ok", "growing", "case-collision", "unreadable", "bad-header",
    "bad-directory", "truncated", "too-many-entries", "bad-markers", "damaged", "unsafe"
};
const char *const game_names[GAMES] = {"id1", "hipnotic", "rogue", "dopa", "mg1", "mg3"};
const char *const flavor_names[FLAVORS] = {"classic", "rerelease"};
const int flavor_games[FLAVORS] = {DOPA, GAMES};
Flavor best[FLAVORS];

static const char *const music_names[KINDS] = {
    [OGG] = "ogg", [OPUS] = "opus", [MP3] = "mp3", [FLAC] = "flac", [WAV] = "wav",
    [IT] = "it", [S3M] = "s3m", [XM] = "xm", [MOD] = "mod", [UMX] = "umx"
};

static const char *const markers[] = {
    "maps/start.bsp", "progs.dat", "gfx.wad", "maps/e2m1.bsp", "gfx/pop.lmp"
};
enum { SHAREWARE = 0x07, REGISTERED = 0x18, POP = 4, ANY_MAP = 0x20, POP_BYTES = 256 };

typedef struct {
    char name[56];
    unsigned char offset[4], length[4];
} Entry;

static const char *denied;
static time_t now;
static bool busy;

void *grow(void *items, size_t count, size_t size)
{
    if (count & (count - 1))
        return items;
    void *grown = realloc(items, (count ? count * 2 : 1) * size);
    if (!grown)
        die("out of memory");
    return grown;
}

char *join(const char *path, const char *name)
{
    size_t size = strlen(path) + strlen(name) + 2;
    char *joined = malloc(size);
    if (!joined)
        die("out of memory");
    snprintf(joined, size, "%s%s%s", path, *path ? "/" : "", name);
    return joined;
}

void add_file(Flavor *flavor, File file)
{
    flavor->files = grow(flavor->files, flavor->count, sizeof file);
    flavor->files[flavor->count++] = file;
}

bool in_flight(const char *suffix)
{
    return !strcasecmp(suffix, ".tmp") || !strcasecmp(suffix, ".download") ||
           !strcasecmp(suffix, ".downloading") || !strcasecmp(suffix, ".part");
}

State lookup(DIR *dir, const char *want, mode_t type, char *found, struct stat *st)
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

static int by_name(const void *a, const void *b)
{
    return strcasecmp(*(const char *const *)a, *(const char *const *)b);
}

State read_pak(int fd, uint64_t size, unsigned *marks)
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

static State read_kpf(int fd, uint64_t size)
{
    enum { TAIL = 22 + UINT16_MAX };
    static unsigned char tail[TAIL];
    size_t length = size < TAIL ? (size_t)size : TAIL;
    uint64_t start = size - length;
    if (pread(fd, tail, 4, 0) != 4)
        return TRUNCATED;
    if (memcmp(tail, "PK\3\4", 4))
        return BAD_HEADER;
    if (pread(fd, tail, length, (off_t)start) != (ssize_t)length)
        return UNREADABLE;
    const unsigned char *record = zip_end(tail, length);
    return record && (uint64_t)le32(record + 12) + le32(record + 16) <= start + (uint64_t)(record - tail) ? OK : TRUNCATED;
}

static State read_pack(DIR *dir, const char *name, uint64_t size, unsigned *marks)
{
    int fd = openat(dirfd(dir), name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0)
        return UNREADABLE;
    State state = read_pak(fd, size, marks);
    close(fd);
    return state;
}

State check_packs(DIR *dir, unsigned *packs)
{
    char want[16], name[16];
    struct stat st;
    for (*packs = 0; ; ++*packs) {
        unsigned marks = 0;
        snprintf(want, sizeof want, "pak%u.pak", *packs);
        State state = lookup(dir, want, S_IFREG, name, &st);
        if (state == MISSING)
            return OK;
        if (state == OK)
            state = read_pack(dir, name, (uint64_t)st.st_size, &marks);
        if (state != OK)
            return state;
    }
}

static State read_file(DIR *dir, const char *name, const struct stat *st, Kind kind, unsigned *marks)
{
    if (settling(st))
        return GROWING;
    if (kind == TEXT)
        return st->st_size ? OK : TRUNCATED;
    int fd = openat(dirfd(dir), name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0)
        return UNREADABLE;
    unsigned char head[48];
    State state;
    if (kind == PAK) {
        state = read_pak(fd, (uint64_t)st->st_size, marks);
    } else if (kind == KPF) {
        state = read_kpf(fd, (uint64_t)st->st_size);
    } else {
        ssize_t length = pread(fd, head, sizeof head, 0);
        state = length < 0 ? UNREADABLE : sniff_music(kind, head, (size_t)length) ? OK : BAD_HEADER;
    }
    close(fd);
    return state;
}

static State check_file(Flavor *flavor, DIR *dir, const char *folder, const char *want, Kind kind, int game, unsigned *marks)
{
    char name[32];
    File file = {.kind = kind, .game = game, .track = -1};
    file.state = lookup(dir, want, S_IFREG, name, &file.st);
    flavor->bytes += (uint64_t)file.st.st_size;
    if (file.state == OK)
        file.state = read_file(dir, name, &file.st, kind, marks);
    if (file.state == OK) {
        file.from = join(folder, name);
        file.to = join(kind == PAK ? game_names[game] : "", want);
        add_file(flavor, file);
    }
    return file.state;
}

static int track_of(const char *name, Kind *kind)
{
    if (strncmp(name, "track", 5) || !isdigit((unsigned char)name[5]) || !isdigit((unsigned char)name[6]) || name[7] != '.')
        return -1;
    for (*kind = OGG; *kind < KINDS; ++*kind)
        if (!strcmp(name + 8, music_names[*kind]))
            return (name[5] - '0') * 10 + name[6] - '0';
    return -1;
}

static bool is_localization(const char *name)
{
    size_t length = strlen(name);
    if (length < 9 || strncmp(name, "loc_", 4) || strcmp(name + length - 4, ".txt"))
        return false;
    return strspn(name + 4, "abcdefghijklmnopqrstuvwxyz0123456789_-") == length - 8;
}

static File *file_named(Flavor *flavor, const char *to)
{
    for (size_t i = 0; i < flavor->count; i++)
        if (!strcmp(flavor->files[i].to, to))
            return &flavor->files[i];
    return NULL;
}

static void scan_folder(Flavor *flavor, DIR *parent, const char *path, int game, bool root, const char *want)
{
    bool music = !strcmp(want, "music");
    char found[16], *to = join(root ? "" : game_names[game], want);
    DIR *dir;
    State state = enter(parent, want, found, &dir);
    if (state > OK)
        add_file(flavor, (File){.to = to, .state = state, .kind = music ? OGG : TEXT, .game = game, .track = -1});
    if (state != OK)
        return;
    char *from = join(path, found);
    for (struct dirent *entry; (entry = readdir(dir)); ) {
        char name[sizeof entry->d_name];
        File file = {.state = MISSING, .kind = TEXT, .game = game, .track = -1};
        size_t length = 0;
        for (; entry->d_name[length]; length++)
            name[length] = (char)tolower((unsigned char)entry->d_name[length]);
        name[length] = 0;
        char *suffix = strrchr(name, '.');
        bool partial = suffix && in_flight(suffix);
        if (partial)
            *suffix = 0;
        if (music ? (file.track = track_of(name, &file.kind)) < 0 : !is_localization(name))
            continue;
        if (!partial && (fstatat(dirfd(dir), entry->d_name, &file.st, AT_SYMLINK_NOFOLLOW) || !S_ISREG(file.st.st_mode)))
            continue;
        file.to = join(to, name);
        File *known = file_named(flavor, file.to);
        if (!known) {
            add_file(flavor, file);
            known = &flavor->files[flavor->count - 1];
        }
        if (music)
            flavor->bytes += (uint64_t)file.st.st_size;
        if (partial) {
            known->state = GROWING;
        } else if (known->state == MISSING) {
            known->from = join(from, entry->d_name);
            known->st = file.st;
            known->state = read_file(dir, entry->d_name, &file.st, file.kind, NULL);
        } else if (known->state != GROWING) {
            known->state = COLLISION;
        }
    }
    closedir(dir);
}

static void scan_game(DIR *root, int id, Flavor *flavor)
{
    char folder[16], name[32];
    Game *game = &flavor->games[id];
    DIR *dir;
    game->state = enter(root, game_names[id], folder, &dir);
    game->culprit = game->state == MISSING ? 0 : WHOLE_DIR;
    if (game->state != OK)
        return;
    for (int i = 0; ; i++) {
        unsigned marks = 0;
        snprintf(name, sizeof name, "pak%d.pak", i);
        State state = check_file(flavor, dir, folder, name, PAK, id, &marks);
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
    scan_folder(flavor, dir, folder, id, false, "music");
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

static int by_target(const void *a, const void *b)
{
    return strcmp(((const File *)a)->to, ((const File *)b)->to);
}

static void scan_localization(DIR *root, Flavor *flavor)
{
    scan_folder(flavor, root, "", ID1, true, "localization");
    for (int g = 0; g < GAMES; g++) {
        char folder[16];
        DIR *dir;
        if (enter(root, game_names[g], folder, &dir) != OK)
            continue;
        scan_folder(flavor, dir, folder, g, false, "localization");
        closedir(dir);
    }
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
    scan_game(root, ID1, &flavor);
    bool remaster = named || has(base->first, REGISTERED);
    if (remaster || base->packs < 2)
        flavor.kpf = check_file(&flavor, root, "", "QuakeEX.kpf", KPF, ID1, NULL);
    int kind = remaster || flavor.kpf != MISSING ? RERELEASE : CLASSIC;
    for (int g = HIPNOTIC; g < flavor_games[kind]; g++)
        scan_game(root, g, &flavor);
    if (kind == RERELEASE)
        scan_localization(root, &flavor);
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
    if (flavor.count)
        qsort(flavor.files, flavor.count, sizeof *flavor.files, by_target);
    consider(kind, &flavor);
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

static bool localized(const Flavor *flavor, const char *folder)
{
    size_t length = strlen(folder);
    for (size_t i = 0; i < flavor->count; i++) {
        const File *file = &flavor->files[i];
        if (file->kind == TEXT && file->state == OK && !strncmp(file->to, folder, length) && file->to[length] == '/')
            return true;
    }
    return false;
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
        int last = -1;
        bool any = false;
        printf("sp_%s_%s=%s\nsp_%s_%s_tracks=", name, game_names[g], state_names[flavor->games[g].state], name, game_names[g]);
        for (size_t i = 0; i < flavor->count; i++) {
            const File *file = &flavor->files[i];
            if (file->game != g || file->track < 0 || file->track == last || file->state != OK)
                continue;
            last = file->track;
            printf("%s%d", separator(&any), last);
        }
        putchar('\n');
    }
    if (kind != RERELEASE)
        return;
    printf("sp_rerelease_kpf=%s\nsp_rerelease_localization=", state_names[flavor->kpf]);
    for (int g = -1; g < GAMES; g++) {
        char *folder = join(g < 0 ? "" : game_names[g], "localization");
        if (localized(flavor, folder))
            printf("%s%s", separator(&some), folder);
    }
    putchar('\n');
}

void print_games(const char *key, const Flavor *flavors, bool ready)
{
    bool some = false;
    printf("%s=", key);
    for (int kind = 0; kind < FLAVORS; kind++)
        for (int g = 0; g < flavor_games[kind]; g++)
            if (flavors[kind].available >> g & 1 && (flavors[kind].ready || !ready))
                printf("%s%s/%s", separator(&some), flavor_names[kind], game_names[g]);
    putchar('\n');
}

static void print_files(const char *prefix, const Flavor *flavor, const char *name, int game, bool *some)
{
    for (size_t i = 0; i < flavor->count; i++) {
        const File *file = &flavor->files[i];
        if (file->game == game && file->state != OK)
            printf("%s%s%s/%s:%s", separator(some), prefix, name, file->to, state_names[file->state]);
    }
}

static void print_source(int kind, bool *some)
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
        print_files("", flavor, name, g, some);
    }
    if (kind == RERELEASE && flavor->kpf != OK)
        printf("%s%s/QuakeEX.kpf:%s", separator(some), name, state_names[flavor->kpf]);
}

void print_problems(const Flavor *installed)
{
    bool some = false;
    fputs("sp_problem=", stdout);
    if (denied)
        printf("%s%s:%s", separator(&some), denied, state_names[UNREADABLE]);
    for (int kind = 0; kind < FLAVORS; kind++)
        print_source(kind, &some);
    for (int kind = 0; kind < FLAVORS; kind++) {
        for (int g = 0; g < GAMES; g++)
            print_files("installed/", &installed[kind], flavor_names[kind], g, &some);
        Mods mods = load_mods(kind);
        for (size_t i = 0; i < mods.count; i++) {
            const Mod *mod = &mods.items[i];
            if (mod->state > OK && !safe_name(kind, mod->name))
                printf("%smods/%s:%s", separator(&some), flavor_names[kind], state_names[UNSAFE]);
            else if (mod->state > OK)
                printf("%smods/%s/%s:%s", separator(&some), flavor_names[kind], mod->name, state_names[mod->state]);
        }
    }
    putchar('\n');
}

void scan_sources(int count, char **sources)
{
    now = time(NULL);
    for (int i = 0; i + 2 < count; i += 3) {
        busy = !strcmp(sources[i + 1], "growing");
        scan_source(sources[i], sources[i + 2]);
    }
}

static void print_mods(int kind)
{
    bool some = false;
    Mods mods = load_mods(kind);
    printf("sp_%s_mods=", flavor_names[kind]);
    for (size_t i = 0; i < mods.count; i++)
        if (mods.items[i].state == OK)
            printf("%s%s:%s", separator(&some), mods.items[i].name, mods.items[i].local ? "local" : "downloaded");
    putchar('\n');
}

static void print_status(const char *store)
{
    Flavor installed[FLAVORS] = {0};
    unsigned long long done = 0, total = 0;
    short use = F_UNLCK;
    if (enter_store(store, false)) {
        load_installed(installed);
        use = store_use(&done, &total);
    }
    puts("sp_schema=1");
    for (int kind = 0; kind < FLAVORS; kind++)
        print_flavor(kind);
    print_games("sp_available", best, false);
    print_games("sp_installed", installed, true);
    for (int kind = 0; kind < FLAVORS; kind++)
        print_mods(kind);
    printf("sp_busy=%s\nsp_import_bytes=%llu\nsp_import_total=%llu\n",
           use == F_WRLCK ? "import" : use == F_RDLCK ? "play" : "", done, total);
    print_problems(installed);
}

int main(int argc, char **argv)
{
    const char *command = argc > 2 ? argv[1] : "";
    int kind = argc > 3 ? flavor_of(argv[3]) : FLAVORS;
    if (!strcmp(command, "status") && argc % 3 == 0) {
        scan_sources(argc - 3, argv + 3);
        print_status(argv[2]);
    } else if (!strcmp(command, "import") && argc > 3 && argc % 3 == 0) {
        scan_sources(argc - 3, argv + 3);
        import_data(argv[2]);
        return 0;
    } else if (!strcmp(command, "mod") && (argc == 5 || argc == 6) && kind < FLAVORS) {
        import_mod(argv[2], kind, argv[4], argv[5]);
        return 0;
    } else if (!strcmp(command, "run") && argc > 5 && kind < FLAVORS) {
        run_game(argv[2], kind, argv[4], argv + 5, argc - 5);
    } else {
        fputs("usage: q1-sp status|import <store> [<source> settled|growing <dir>]...\n"
              "       q1-sp mod <store> classic|rerelease <dir> [name]\n"
              "       q1-sp run <store> classic|rerelease <game or mod> <engine> [argument]...\n", stderr);
        return 2;
    }
    return fflush(stdout) ? 1 : 0;
}
