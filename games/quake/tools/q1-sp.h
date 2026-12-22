#ifndef Q1_SP_H
#define Q1_SP_H

#define _DARWIN_C_SOURCE
#define _GNU_SOURCE

#include <dirent.h>
#include <fcntl.h>
#include <limits.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/stat.h>

enum { TRACKS = 100, WHOLE_DIR = -1 };
enum { ID1, HIPNOTIC, ROGUE, DOPA, MG1, MG3, GAMES };
enum { CLASSIC, RERELEASE, FLAVORS };

typedef enum {
    MISSING, OK, GROWING, COLLISION, UNREADABLE, BAD_HEADER,
    BAD_DIRECTORY, TRUNCATED, TOO_MANY_ENTRIES, BAD_MARKERS, DAMAGED, UNSAFE
} State;

typedef enum { PAK, KPF, TEXT, LOOSE, OGG, OPUS, MP3, FLAC, WAV, IT, S3M, XM, MOD, UMX, KINDS } Kind;

typedef struct {
    char *from, *to;
    struct stat st;
    State state;
    Kind kind;
    int game, track;
} File;

typedef struct {
    State state;
    int culprit;
    unsigned packs, first, marks;
} Game;

typedef struct {
    const char *source;
    char *dir;
    Game games[GAMES];
    File *files;
    size_t count;
    State kpf;
    uint64_t bytes;
    unsigned available;
    bool ready, collided;
} Flavor;

typedef struct {
    char *name;
    State state;
    bool local;
} Mod;

typedef struct {
    Mod *items;
    size_t count;
} Mods;

extern const char *const state_names[], *const game_names[GAMES], *const flavor_names[FLAVORS];
extern const int flavor_games[FLAVORS];
extern Flavor best[FLAVORS];
extern const char *stage;

void *grow(void *items, size_t count, size_t size);
char *join(const char *path, const char *name);
void add_file(Flavor *flavor, File file);
bool in_flight(const char *suffix);
State lookup(DIR *dir, const char *want, mode_t type, char *found, struct stat *st);
State read_pak(int fd, uint64_t size, unsigned *marks);
State check_packs(DIR *dir, unsigned *packs);
void scan_sources(int count, char **sources);
void print_games(const char *key, const Flavor *flavors, bool ready);
void print_problems(const Flavor *installed);

uint32_t le32(const unsigned char *b);
const unsigned char *zip_end(const unsigned char *tail, size_t length);
bool sniff_music(Kind kind, const unsigned char *head, size_t length);
State check_content(Kind kind, int fd, uint64_t size);

void die(const char *format, ...) __attribute__((noreturn, format(printf, 1, 2)));
void remove_tree(const char *path);
void make_dir(const char *path);
bool enter_store(const char *path, bool create);
int hold_store(short type);
short store_use(unsigned long long *done, unsigned long long *total);
void retire_generations(unsigned keep);
unsigned active_generation(void);
void load_installed(Flavor *installed);
bool safe_name(int kind, const char *name);
State check_mod(DIR *dir);
Mods load_mods(int kind);
int flavor_of(const char *name);
void run_game(const char *store, int kind, const char *game, char **command, int count);

void import_data(const char *store);
void import_mod(const char *store, int kind, const char *dir, const char *name);

#endif
