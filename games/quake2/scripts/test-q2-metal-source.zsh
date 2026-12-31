#!/bin/zsh
set -euo pipefail

repo="${0:A:h:h}"
shared="${repo:h}/shared"
q2src="${1:-${Q2M_SRC:-$repo/work/q2-metal/src/q2pro}}"
box="${TMPDIR:-/tmp}/q2-metal-source-test.$$"
trap 'rm -rf "$box"' EXIT
mkdir -p "$box"

pass=0 failed=0
ok() {
  local what=$1; shift
  if "$@" >/dev/null 2>&1; then
    pass=$((pass + 1))
  else
    failed=$((failed + 1))
    print -r -- "FAIL: $what"
  fi
}
is() {
  if [[ "$2" == "$3" ]]; then
    pass=$((pass + 1))
  else
    failed=$((failed + 1))
    print -r -- "FAIL: $1: got '$2', wanted '$3'"
  fi
}

for s in q2-metal.zsh test-q2-metal-source.zsh test-q2-metal-bundle.zsh test-q2-metal-validator.zsh check-q2m-forks.zsh check-q2m-shaders.zsh release/quake2-native.zsh; do
  ok "scripts/$s exists and passes zsh -n" eval "[[ -f '$repo/scripts/$s' ]] && zsh -n '$repo/scripts/$s'"
done

status_out=$(Q2M_WORK="$box/work" Q2M_LOGS="$box/logs" zsh "$repo/scripts/q2-metal.zsh" status)
is "q2-metal.zsh status prints key=value lines only" "$(print -r -- "$status_out" | grep -c -v '^[a-z0-9_]*=')" 0
is "sandbox status built=0" "$(print -r -- "$status_out" | sed -n 's/^built=//p')" 0

source "$repo/scripts/release/quake2-native.zsh"
for f in README.md ART.md LICENSE release/{README,ART}.md "$NOTES" release/AppIcon.icon/{icon.json,Assets/{crescent,numeral}.svg} \
         app/Resources/Art/q2-{background.jpg,logo.png} \
         assets/q2-hud/themes/{q4,cpma,tech}/${^HUD_FONT_FILES} assets/q2-hud/pics/${^HUD_PICTURES}; do
  ok "release has $f" test -s "$repo/$f"
done

patches=("$repo"/patches/q2pro-metal/*.patch(N))
is "exactly twenty-four Q2PRO Metal patches" "$#patches" 24

if [[ -d "$q2src/.git" ]]; then
  pinned=$(sed -n 's/^Q2PRO_COMMIT=\([^#[:space:]]*\).*/\1/p' "$repo/scripts/q2-metal.zsh" | head -1)
  if git -C "$q2src" cat-file -e "$pinned^{commit}" 2>/dev/null; then
    mkdir -p "$box/clean"
    git -C "$q2src" archive "$pinned" | tar -x -C "$box/clean"
    git -C "$box/clean" init --quiet
    git -C "$box/clean" add -A
    git -C "$box/clean" -c user.name=t -c user.email=t@t commit --quiet -m base

    for p in "${patches[@]}"; do
      ok "patch ${p:t} applies cleanly at pinned commit" git -C "$box/clean" apply --index "$p"
    done

    cat >"$box/skins.c" <<'C'
void Com_Error(error_type_t code, const char *fmt, ...) { abort(); }
static cvar_t enemy, team, noskins;
static cvar_t *cl_enemyskin = &enemy, *cl_teamskin = &team, *cl_noskins = &noskins;
enum { ca_precached = 3 };
static struct { int state; } cls;
typedef struct {
    char name[MAX_QPATH], raw_model[MAX_QPATH], raw_skin[MAX_QPATH];
    char model_name[MAX_QPATH], skin_name[MAX_QPATH];
    int model, skin, icon, weaponmodel[2];
} clientinfo_t;
static struct {
    clientinfo_t clientinfo[MAX_CLIENTS], baseclientinfo;
    int clientNum, numWeaponModels;
    char weaponModels[2][MAX_QPATH], configstrings[MAX_CLIENTS][MAX_QPATH];
    struct { int playerskins; } csr;
} cl;
void CL_LoadClientinfo(clientinfo_t *, const char *);
qhandle_t R_RegisterModel(const char *path)
{
    return strstr(path, "missing") ? 0 : strstr(path, "female") ? 2 : 1;
}
qhandle_t R_RegisterImage(const char *path, imagetype_t type, imageflags_t flags)
{
    return strstr(path, "missing") ? 0 : strstr(path, "athena") ? 2 : 1;
}
C
    sed -n -e '/^size_t Q_concat_array(/,/^}/p' -e '/^bool COM_IsPath(/,/^}/p' \
      -e '/^int Q_strn\{0,1\}casecmp(/,/^}/p' "$box/clean/src/shared/shared.c" >>"$box/skins.c"
    sed -n -e '/^static void ParsePlayerSkin(/,/^}/p' -e '/^void CL_ParsePlayerSkin(/,/^}/p' \
      -e '/^bool CL_IsTeammate(/,/^}/p' -e '/^static bool CL_OverrideSkin(/,/^}/p' \
      -e '/^void CL_ReloadClientinfo(/,/^}/p' -e '/^void CL_LoadClientinfo(/,/^}/p' \
      "$box/clean/src/client/precache.c" >>"$box/skins.c"
    sed -n '/^static void cl_noskins_changed(/,/^}/p' "$box/clean/src/client/main.c" >>"$box/skins.c"
    sed -n -e '/^enum { PLAYER/,/^static browser_t browsers/p' -e '/^static int Navigate(/,/^}/p' \
      -e '/^static void BrowserMouse(/,/^}/p' "$box/clean/src/client/ui/playerconfig.c" >>"$box/skins.c"
    sed -n '/^static bool is_player_portrait(/,/^}/p' "$repo/q2mtl/q2m_texture.c" >>"$box/skins.c"
    cat >>"$box/skins.c" <<'C'
uiStatic_t uis;
int main(void)
{
    assert(is_player_portrait("players/male/grunt_i.pcx"));
    assert(is_player_portrait("PLAYERS/female/ATHENA_I"));
    assert(is_player_portrait("players/custom/a.b_i.png"));
    assert(!is_player_portrait("pics/grunt_i.pcx"));
    assert(!is_player_portrait("players/male/grunt_icon.pcx"));
    assert(!is_player_portrait("players/male/sub/grunt_i.pcx"));
    assert(!is_player_portrait("players//grunt_i.pcx"));
    clientinfo_t *mate = &cl.clientinfo[0], *other = &cl.clientinfo[1], *local = &cl.clientinfo[3];
    cl.clientNum = 3;
    cl.numWeaponModels = 2;
    strcpy(cl.weaponModels[0], "weapon.md2");
    strcpy(cl.weaponModels[1], "w_railgun.md2");
    strcpy(cl.configstrings[0], "mate\\female/CTF_R");
    strcpy(cl.configstrings[1], "other\\male/ctf_b");
    strcpy(cl.configstrings[3], "self\\male/ctf_r");
    enemy.string = "female/athena";
    team.string = "";
    cl_noskins_changed(&enemy);
    assert(!other->model);
    team.string = "male/major";
    assert(!CL_IsTeammate(&cl.clientinfo[2], &cl.clientinfo[2]));
    team.string = "";
    cls.state = ca_precached;
    cl_noskins_changed(&enemy);
    assert(!strcmp(mate->skin_name, "CTF_R") && !strcmp(local->skin_name, "ctf_r"));
    assert(other->model == 2 && other->skin == 2 && other->weaponmodel[1] == 2);
    assert(!strcmp(other->raw_skin, "ctf_b") && !strcmp(other->raw_model, "male"));
    team.string = "male/major";
    cl_noskins_changed(&team);
    assert(!strcmp(mate->skin_name, "major") && !strcmp(local->skin_name, "ctf_r"));
    strcpy(cl.configstrings[3], "self\\male/ctf_b");
    CL_ReloadClientinfo();
    assert(!strcmp(other->skin_name, "major") && !strcmp(mate->skin_name, "athena"));
    strcpy(cl.configstrings[3], "self\\male/grunt");
    strcpy(cl.configstrings[1], "bot\\male/grunt");
    strcpy(cl.configstrings[0], "remote\\female/grunt");
    CL_ReloadClientinfo();
    assert(!strcmp(mate->skin_name, "athena") && !strcmp(other->skin_name, "major"));
    team.string = "";
    cl_noskins_changed(&team);
    assert(other->skin == 2 && local->skin == 1);
    const char *invalid[] = { "", "bad", "missing/athena", "female/missing",
        "../grunt", "male/x/y", "male/", "male/abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyz0123456789" };
    for (size_t i = 0; i < q_countof(invalid); i++) {
        enemy.string = (char *)invalid[i];
        cl_noskins_changed(&enemy);
        assert(other->model == 1 && other->weaponmodel[1] == 1 && !strcmp(other->skin_name, "grunt"));
        assert(mate->model == 2 && !strcmp(mate->skin_name, "grunt"));
    }

    tile_t tiles[27] = { [1].model = "male", [14].model = "female", [26].model = "cyborg" };
    browser_t b = { .tiles = tiles, .count = 27, .selected = 23 };
    assert(Navigate(&b, K_RIGHTARROW) == 24 && Navigate(&b, K_DOWNARROW) == 26);
    assert(Navigate(&b, K_PGDN) == 26 && Navigate(&b, K_MWHEELDOWN) == 26);
    b.selected = 24;
    assert(Navigate(&b, K_UPARROW) == 18 && Navigate(&b, K_LEFTARROW) == 23);
    assert(Navigate(&b, K_PGUP) == 0 && Navigate(&b, K_MWHEELUP) == 0);
    assert(Navigate(&b, 'F') == 14 && Navigate(&b, 'm') == 1 && Navigate(&b, 'c') == 26);
    assert(Navigate(&b, 'z') == 24);
    b.preview.width = 240;
    uis.scale = b.scale = 1;
    uis.width = b.width = 640;
    b.dragging = true;
    uis.mouseCoords[0] = 120;
    BrowserMouse(&b.menu, false);
    assert(b.yaw == 180 && b.dragging);
    uis.mouseCoords[0] = 240;
    BrowserMouse(&b.menu, true);
    assert(b.yaw == 360 && !b.dragging);
    uis.scale = 0.5f;
    b.scale = 2 / 3.0f;
    uis.width = 320;
    b.dragging = true;
    BrowserMouse(&b.menu, false);
    uis.mouseCoords[0] = 360;
    BrowserMouse(&b.menu, true);
    assert(b.yaw == 720);
}
C
    cc -std=c11 -DUSE_LITTLE_ENDIAN=1 -DUSE_CLIENT=1 -DUSE_UI=1 -I"$box/clean/inc" \
      -I"$box/clean/src/client/ui" -include assert.h -include ui.h "$box/skins.c" -lm -o "$box/skins"
    ok "role classification, invalid overrides, live reload, skin paging, letter jumps and drag" "$box/skins"

    cat >"$box/screenshot.c" <<'C'
#include <assert.h>
#include "shared/shared.h"
#include "common/async.h"
#include "common/common.h"
#include "common/zone.h"
#include "system/system.h"
#include "../refresh/images.h"
#include <unistd.h>

static int readback, live, writes;
char fs_gamedir[] = ".";
size_t Q_strlcpy(char *dst, const char *src, size_t size) { return snprintf(dst, size, "%s", src); }
void *Z_Malloc(size_t size) { live++; return malloc(size); }
char *Z_TagCopyString(const char *s, memtag_t tag) { return strcpy(Z_Malloc(strlen(s) + 1), s); }
void Z_Free(void *p) { live -= p != NULL; free(p); }
void Com_LPrintf(print_type_t type, const char *fmt, ...) { }
const char *Com_GetLastError(void) { return ""; }
const char *Q_ErrorString(int error) { return ""; }
void Com_QueueAsyncWork(asyncwork_t *work) { work->work_cb(work->cb_arg); work->done_cb(work->cb_arg); }
int IMG_ReadPixels(screenshot_t *s) { s->pixels = Z_Malloc(16); return readback; }
static int create_screenshot(char *buffer, size_t size, FILE **f, const char *name, const char *ext)
{
    Q_strlcpy(buffer, name, size);
    return (*f = fopen(buffer, "wb")) ? 0 : -1;
}
static int save(const screenshot_t *s) { writes++; return 0; }
C
    sed -n '/^static void screenshot_work_cb(/,/^#endif/{ /^#endif/!p; }' "$box/clean/src/refresh/images.c" >>"$box/screenshot.c"
    cat >>"$box/screenshot.c" <<'C'
int main(int argc, char **argv)
{
    for (int async = 0; async < 2; async++) {
        readback = Q_ERR_FAILURE;
        make_screenshot(argv[1], ".png", save, async, 0);
        assert(!live && !writes && access(argv[1], F_OK));
        readback = Q_ERR_SUCCESS;
        make_screenshot(argv[1], ".png", save, async, 0);
        assert(!live && writes == 1 && !remove(argv[1]));
        writes = 0;
    }
}
C
    ok "failed GPU readback releases sync and async screenshots without freeing the stack" eval '
      cc -std=gnu11 -fsanitize=address -DUSE_LITTLE_ENDIAN=1 -DUSE_CLIENT=1 -DUSE_REF=1 -I"$box/clean/inc" \
        -I"$box/clean/src/refresh" "$box/screenshot.c" -o "$box/screenshot" && "$box/screenshot" "$box/shot.png"'

    cat >"$box/alias.c" <<'C'
#include <assert.h>
#include "shared/shared.h"
#include "common/cmd.h"
#include "common/common.h"
#include "common/cvar.h"
#include "common/files.h"
#include "common/prompt.h"
#include "common/utils.h"
#include "common/zone.h"
#include "client/client.h"

static cvar_t no, vars[] = {
    { .name = "fov", .string = "110" },
    { .name = "nl", .string = "x\nalias evil pwned" },
    { .name = "cr", .string = "x\ralias evil pwned" },
};
cvar_t *dedicated = &no;
static char config[CMD_BUFFER_SIZE], output[4096], stuffed_text[4096];
static cmdbuf_t stuffed;
static struct { const char *path, *text; } files[4];

void Com_Error(error_type_t code, const char *fmt, ...) { abort(); }
void Com_LPrintf(print_type_t type, const char *fmt, ...)
{
    size_t len = strlen(output);
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(output + len, sizeof(output) - len, fmt, ap);
    va_end(ap);
}
void Com_SetColor(color_index_t color) {}
color_index_t Com_ParseColor(const char *s) { return COLOR_NONE; }
bool Com_WildCmpEx(const char *filter, const char *string, int term, bool ignorecase) { return false; }
unsigned Com_HashString(const char *s, unsigned size)
{
    unsigned hash = 0;
    while (*s)
        hash = 127 * hash + *s++;
    return hash & (size - 1);
}
void Com_Generic_c(genctx_t *ctx, int argnum) {}
bool CL_ForwardToServer(void) { return false; }
void Cvar_Command(cvar_t *var) {}
bool Cvar_Exists(const char *name, bool weak) { return Cvar_FindVar(name); }
cvar_t *Cvar_FindVar(const char *name)
{
    for (size_t i = 0; i < q_countof(vars); i++)
        if (!strcmp(vars[i].name, name))
            return &vars[i];
    return NULL;
}
void Prompt_AddMatch(genctx_t *ctx, const char *s) {}
const char *Q_ErrorString(int error) { return "error"; }
void Z_Free(void *ptr) { free(ptr); }
void *Z_Malloc(size_t size) { return malloc(size); }
void *Z_TagMalloc(size_t size, memtag_t tag) { return malloc(size); }
char *Z_TagCopyString(const char *s, memtag_t tag) { return strdup(s); }
void FS_File_g(const char *path, const char *ext, unsigned flags, genctx_t *ctx) {}
size_t FS_NormalizePathBuffer(char *out, const char *in, size_t size) { return Q_strlcpy(out, in, size); }
int FS_LoadFileEx(const char *path, void **buffer, unsigned flags, memtag_t tag)
{
    for (size_t i = 0; i < q_countof(files); i++) {
        if (files[i].path && !strcmp(files[i].path, path)) {
            *buffer = strdup(files[i].text);
            return strlen(files[i].text);
        }
    }
    *buffer = NULL;
    return Q_ERR(ENOENT);
}
int FS_FPrintf(qhandle_t f, const char *fmt, ...)
{
    size_t len = strlen(config);
    va_list ap;
    va_start(ap, fmt);
    int ret = vsnprintf(config + len, sizeof(config) - len, fmt, ap);
    va_end(ap);
    return ret;
}

static void run(cmdbuf_t *buf, const char *text)
{
    output[0] = 0;
    Cbuf_Frame(buf);
    Cbuf_AddText(buf, text);
    Cbuf_AddText(buf, "\n");
    Cbuf_Execute(buf);
    Cbuf_Execute(&cmd_buffer);
}
static void local(const char *text) { run(&cmd_buffer, text); }
static void server(const char *text) { run(&stuffed, text); }
static void start(void)
{
    Cbuf_Init();
    Cmd_Init();
    stuffed = (cmdbuf_t){
        .from = FROM_STUFFTEXT,
        .text = stuffed_text,
        .maxsize = sizeof(stuffed_text),
        .exec = Cmd_ExecuteString,
    };
}
static void save(void)
{
    config[0] = 0;
    Cmd_WriteAliases(1);
}
static void restart(void)
{
    save();
    start();
    files[3].path = "config.cfg";
    files[3].text = config;
    local("exec config.cfg");
}
static bool is(const char *name, const char *value)
{
    const char *s = Cmd_AliasCommand(name);
    return value ? s && !strcmp(s, value) : !s;
}
static bool saved(const char *line)
{
    save();
    return strstr(config, line);
}

int main(int argc, char **argv)
{
    start();
    if (!strcmp(argv[1], "roundtrip")) {
        char first[sizeof(config)], full[MAX_STRING_CHARS], line[MAX_STRING_CHARS + 32];
        local("alias +double_jump \"+moveup; wait; -moveup; wait; +moveup\"");
        local("alias -double_jump -moveup");
        local("alias empty \"\"");
        local("alias macro \"echo $fov\"");
        local("alias dollar echo $$fov");
        local("alias \"odd;name // $fov\" \"  say http://x /* y */ \\ \"");
        local("alias \"\" nameless");
        for (int i = 0; i < 3; i++) {
            restart();
            assert(is("+double_jump", "+moveup; wait; -moveup; wait; +moveup"));
            assert(is("-double_jump", "-moveup") && is("empty", "") && is("macro", "echo $fov"));
            assert(is("dollar", "echo $fov") && is("", "nameless"));
            assert(is("odd;name // $fov", "  say http://x /* y */ \\ "));
            local("macro");
            assert(!strcmp(output, "110\n"));
            if (i)
                assert(!strcmp(first, config));
            strcpy(first, config);
        }
        memset(full, 'v', sizeof(full));
        full[MAX_STRING_CHARS - sizeof("alias \"\" \"\"") - 1] = 0;
        snprintf(line, sizeof(line), "alias n %s", full);
        local(line);
        restart();
        assert(is("n", full));
        strcat(full, "v");
        snprintf(line, sizeof(line), "alias m %s", full);
        local(line);
        assert(is("m", NULL));
    } else if (!strcmp(argv[1], "unalias")) {
        local("alias -double_jump -moveup; alias keep a; alias -a b; alias gone c");
        local("unalias -double_jump; unalias gone; unalias -- -a");
        restart();
        assert(is("-double_jump", NULL) && is("gone", NULL) && is("-a", NULL) && is("keep", "a"));
        local("alias one 1; tempalias two 2; unalias -a");
        assert(is("one", NULL) && is("two", NULL) && is("keep", NULL));
        local("alias one again");
        assert(is("one", "again") && saved("alias \"one\" \"again\"\n"));
    } else if (!strcmp(argv[1], "tempalias")) {
        files[0].path = "quakeonmac.cfg";
        files[0].text = argv[2];
        local("alias zoomuser \"set fov 40\"; alias +qzoom old");
        for (int i = 0; i < 2; i++) {
            local("exec quakeonmac.cfg");
            assert(is("+qzoom", "qz_in") && is("menu_quit", ""));
            local("+qzoom");
            assert(is("+qzoom", "qz_none") && is("-qzoom", "qz_out"));
            save();
            assert(!strcmp(config, "alias \"zoomuser\" \"set fov 40\"\n"));
            local("-qzoom");
            assert(is("+qzoom", "qz_in") && is("-qzoom", "qz_none"));
            restart();
            assert(is("+qzoom", NULL) && is("zoomuser", "set fov 40"));
        }
        local("tempalias mine a; alias mine b");
        restart();
        assert(is("mine", "b"));
    } else if (!strcmp(argv[1], "stufftext")) {
        local("alias mine good; alias toggle \"echo local\"");
        server("alias mine evil; tempalias mine evil; unalias mine; unalias -a");
        assert(is("mine", "good") && is("toggle", "echo local"));
        server("alias srv \"alias srv on; alias mine evil; alias nested evil\"; tempalias srvtemp x");
        assert(is("srvtemp", "x"));
        local("srv");
        assert(is("srv", "on") && is("nested", "evil") && is("mine", "good"));
        files[0].path = "server.cfg";
        files[0].text = "alias filed evil\nif 1 == 1 then alias branch evil\nalias mine evil\n";
        server("exec server");
        assert(is("filed", "evil") && is("branch", "evil") && is("mine", "good"));
        files[1].path = "default.cfg";
        files[1].text = "alias newgame \"map demo1\"\n";
        local("exec default.cfg");
        assert(is("newgame", "map demo1"));
        save();
        assert(!strcmp(config, "alias \"mine\" \"good\"\nalias \"toggle\" \"echo local\"\n"));
        Cbuf_AddText(&cmd_buffer, "wait; alias after_wait local\n");
        Cbuf_Execute(&cmd_buffer);
        Cbuf_AddText(&stuffed, "exec server\n");
        Cbuf_Execute(&stuffed);
        Cbuf_Frame(&cmd_buffer);
        Cbuf_Execute(&cmd_buffer);
        assert(saved("alias \"after_wait\" \"local\"\n"));
        assert(!strstr(config, "filed") && !strstr(config, "branch"));
        local("alias newgame mine; alias filed mine; unalias srvtemp");
        restart();
        assert(is("newgame", "mine") && is("filed", "mine") && is("srvtemp", NULL));
        server("unalias -a");
        assert(is("newgame", "mine"));
    } else if (!strcmp(argv[1], "injection")) {
        static const char *const attacks[] = {
            "alias a ${qt}${nl}${qt}", "alias a ${qt}${cr}${qt}", "alias ${qt}${nl}${qt} b",
            "alias ${qt}${cr}${qt} b", "alias a b${qt}; alias evil pwned", "alias a \"b\nalias evil2 pwned",
        };
        local("alias keep good");
        for (size_t i = 0; i < q_countof(attacks); i++) {
            Cbuf_Frame(&cmd_buffer);
            Cmd_ExecuteString(&cmd_buffer, attacks[i]);
            assert(is("evil", NULL) && is("evil2", NULL));
            save();
            assert(!strpbrk(config, "\r"));
            for (char *s = config; *s; s = strchr(s, '\n') + 1) {
                int quotes = 0;
                assert(!strncmp(s, "alias \"", 7));
                for (char *p = s; *p != '\n'; p++)
                    quotes += *p == '"';
                assert(quotes == 4);
            }
            restart();
            assert(is("evil", NULL) && is("evil2", NULL) && is("keep", "good"));
        }
    } else {
        return 2;
    }
    return 0;
}
C
    ok "alias harness compiles against the patched cmd.c" cc -std=gnu11 -fsigned-char -fsanitize=address,undefined \
      -fno-sanitize-recover=all -DUSE_LITTLE_ENDIAN=1 -DUSE_CLIENT=1 -I"$box/clean/inc" \
      "$box/alias.c" "$box/clean/src/common/cmd.c" "$box/clean/src/shared/shared.c" -lm -o "$box/alias"
    Q2M_WORK="$box/alias-work" Q2M_LOGS="$box/logs" Q2M_WINDOW=1920x1080 zsh "$repo/scripts/q2-metal.zsh" home >/dev/null
    export ASAN_OPTIONS=detect_leaks=0
    ok "user aliases round-trip through config.cfg byte for byte" "$box/alias" roundtrip
    ok "unalias drops saved aliases, including names that start with -" "$box/alias" unalias
    ok "generated quakeonmac.cfg zooms without saving launcher aliases" \
      "$box/alias" tempalias "$(<"$box/alias-work/home/baseq2/quakeonmac.cfg")"
    ok "server and default.cfg aliases are never saved and never replace a user alias" "$box/alias" stufftext
    ok "quotes, newlines and carriage returns cannot inject config.cfg commands" "$box/alias" injection
    unset ASAN_OPTIONS
    ok "config.cfg writes aliases between bindings and cvars" eval '
      [[ "$(sed -n "/^static void CL_WriteConfig(void)/,/^}/p" "$box/clean/src/client/main.c" | grep -oE "(Key|Cmd|Cvar)_Write[A-Za-z]+")" \
        == $'\''Key_WriteBindings\nCmd_WriteAliases\nCvar_WriteVariables'\'' ]]'

    cat >"$box/graph.c" <<'C'
#include <assert.h>
#include "g_local.h"
game_locals_t game = { .maxclients = 1 };
static edict_t ents[6];
edict_t *g_edicts = ents;
game_export_t globals = { .num_edicts = 6 };
static bool reachable(edict_t *from, edict_t *to) { return true; }
C
    sed -n -e '/^#define MAX_NODES/,/^} node_t;/p' -e '/^static node_t /p' -e '/^static int num_nodes/p' \
      -e '/^static void build_graph(/,/^}/p' "$box/clean/src/game/g_bot.c" >>"$box/graph.c"
    cat >>"$box/graph.c" <<'C'
int main(void)
{
    static gitem_t item;
    static const int flags[] = { 0, DROPPED_ITEM, DROPPED_PLAYER_ITEM };
    for (int i = 0; i < 3; i++)
        ents[i + 2] = (edict_t){ .inuse = true, .item = &item, .spawnflags = flags[i], .classname = "weapon_railgun" };
    ents[5] = (edict_t){ .inuse = true, .classname = "info_player_deathmatch" };
    build_graph();
    assert(num_nodes == 2 && nodes[0].ent == &ents[2] && nodes[1].ent == &ents[5]);
}
C
    ok "bot waypoints skip dropped items whose edicts get recycled" eval '
      cc -std=c11 -DUSE_LITTLE_ENDIAN=1 -DUSE_NEW_GAME_API=1 -DUSE_PROTOCOL_EXTENSIONS=1 -I"$box/clean/inc" \
        -I"$box/clean/src/game" "$box/graph.c" -lm -o "$box/graph" && "$box/graph"'

    cat >"$box/test-hud.c" <<'C'
#include <assert.h>
#define STAT_MINUS 10
#include "ui.h"
#define Q_snprintf snprintf
#define Q_scnprintf snprintf
#include "hud.c"
unsigned com_linenum;
static struct { int sb_pics[2][11]; } scr;
static char file[4096], image[128];
static cvar_t font, style, speed, dx, dy;
static int pops, reloads, writes;
static bool fail;
uiStatic_t uis;
list_t ui_menus;
refcfg_t r_config;
char *va(const char *fmt, ...) {
    static char buf[128];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    return buf;
}
cvar_t *Cvar_FindVar(const char *key) {
    if (!strcmp(key, "scr_speed")) return &speed;
    if (!strcmp(key, "scr_speed_x")) return &dx;
    if (!strcmp(key, "scr_speed_y")) return &dy;
    if (!strcmp(key, "scr_hud_style")) return &style;
    assert(!strcmp(key, "scr_hud_font"));
    return &font;
}
int Cvar_VariableInteger(const char *key) { return Cvar_FindVar(key)->integer; }
void Cvar_SetInteger(cvar_t *v, int n, from_t from) { assert(from == FROM_MENU); v->integer = n; if (v == &style) SCR_ReloadHud(); }
int FS_WriteFile(const char *name, const void *buf, size_t len) {
    if (fail) return -1;
    assert(len < sizeof(file));
    memcpy(file, buf, len + 1);
    writes++;
    return 0;
}
int FS_RenameFile(const char *a, const char *b) { assert(!strcmp(b, "hud.layout")); return 0; }
const char *SCR_CustomHud(void) { return file; }
void SCR_ReloadHud(void) { reloads++; }
float SCR_HudScale(void) { return 0.25f; }
int R_Width2D(float s) { return Q_rint(r_config.width * s); }
void R_SetScale2D(float s) {}
void R_DrawFill32(int x, int y, int w, int h, uint32_t c) {}
void R_SetAlpha(float a) {}
void R_ClearColor(void) {}
void R_DrawStretchPic(int x, int y, int w, int h, qhandle_t pic) {}
void UI_DrawString(int x, int y, int flags, const char *s) {}
void UI_DrawRect32(const vrect_t *r, int border, uint32_t c) {}
void SCR_HudNumber(int x, int y, int width, int value) {}
void UI_PopMenu(void) { pops++; uis.activeMenu = NULL; }
qhandle_t R_RegisterImage(const char *name, imagetype_t t, imageflags_t f) {
    strcpy(image, name);
    return strstr(name, "hudfont/") ? (fail ? 0 : 2) : 1;
}
C
    sed -n '/^size_t COM_ParseToken(/,/^}/p' "$box/clean/src/shared/shared.c" >>"$box/test-hud.c"
    sed -n -e '/^static const char \*HUD_Theme(/,/^}/p' -e '/^qhandle_t SCR_HudFont(/,/^}/p' \
      -e '/^static void HUD_RegisterDigits(/,/^}/p' -e '/^static bool HUD_Integer(/,/^}/p' \
      -e '/^static bool HUD_ValidLayout(/,/^}/p' "$box/clean/src/client/screen.c" >>"$box/test-hud.c"
    cat >>"$box/test-hud.c" <<'C'
int main(void) {
    const char *themes[] = {"modern", "q4", "cpma", "tech"};
    for (int i = 0; i <= 4; i++) {
        font.integer = i;
        assert(SCR_HudFont("conchars") == (i == 4 ? 1 : 2));
        if (i < 4) assert(strstr(image, themes[i]));
        HUD_RegisterDigits(i);
        for (int j = 0; j < 22; j++) assert(scr.sb_pics[j/11][j%11] == (i == 4 ? 1 : 2));
    }
    assert(!strcmp(HUD_Theme(-1), "modern") && !strcmp(HUD_Theme(99), "modern"));
    fail = true;
    font.integer = 1;
    HUD_RegisterDigits(1);
    assert(scr.sb_pics[1][10] == 1 && SCR_HudFont("conchars") == 1);
    fail = false;
    r_config.width = 3840;
    r_config.height = 2160;
    uis.scale = 0.5f;
    uis.width = 1920;
    uis.activeMenu = &editor;
    dy.integer = -72;
    Open(&editor);
    for (int p = 0; p < 3; p++) {
        Keydown(&editor, '1' + p);
        assert(Style(&layout) == p);
        WriteLayout(&layout, file, sizeof(file));
        assert(HUD_ValidLayout(file, 32));
        layout_t l;
        assert(ParseLayout(&l, file) && Style(&l) == p);
    }
    uis.mouseCoords[0] = 960 - 216 + 10;
    uis.mouseCoords[1] = 14;
    Keydown(&editor, K_MOUSE1);
    assert(Style(&layout) == 0);
    uis.mouseCoords[0] = 650; uis.mouseCoords[1] = 1042;
    Keydown(&editor, K_MOUSE1);
    uis.mouseCoords[0] = 68; uis.mouseCoords[1] = 82;
    Hud_Mouse(false); Hud_Mouse(true);
    assert(layout.blocks[0].x == 32 && layout.blocks[0].y == 40);
    Keydown(&editor, K_RIGHTARROW);
    Keydown(&editor, 'i');
    Keydown(&editor, K_TAB);
    Keydown(&editor, 'v');
    fail = true;
    assert(Keydown(&editor, K_ENTER) == QMS_BEEP && !pops && !writes && !reloads);
    fail = false;
    Keydown(&editor, K_ENTER);
    assert(pops == 1 && writes == 1 && reloads == 1 && style.integer == 3);
    assert(HUD_ValidLayout(file, 32) && strstr(file, "xl 40 yt 40 hnum") && !strstr(file, "rnum"));
    Open(&editor);
    assert(!warning && !layout.blocks[0].icon && !layout.blocks[1].visible && layout.blocks[0].x == 40);
    r_config.width = 3200;
    r_config.height = 2400;
    Draw(&editor);
    assert(layout.blocks[FRAGS].x == 750 && layout.blocks[AMMO].x == 340 && layout.blocks[AMMO].y == 576);
    Keydown(&editor, K_ESCAPE);
    assert(pops == 2 && writes == 1);
    strcpy(file, "// hud1 9 640 360\nxl 0 hnum");
    Open(&editor);
    assert(warning && Style(&layout) == 0);
    assert(!HUD_ValidLayout("if 1 pic 99", 32));
}
C
    cc -std=c11 -DUSE_LITTLE_ENDIAN=1 -DUSE_CLIENT=1 -DUSE_UI=1 -I"$box/clean/inc" \
      -I"$box/clean/src/client/ui" "$box/test-hud.c" -lm -o "$box/hud"
    ok "live font paths, fallback, HUD drag, toolbar, save, DSL round-trip, anchors and cancel" "$box/hud"
    cat >"$box/svg.c" <<'C'
#include <assert.h>
#include "shared/shared.h"
#include "images.h"
#include "svg.h"

static int live;
void Com_Error(error_type_t code, const char *fmt, ...) { abort(); }
void Com_LPrintf(print_type_t type, const char *fmt, ...) {}
void *Z_TagMalloc(size_t size, memtag_t tag) { live++; return malloc(size); }
void Z_Free(void *p) { live -= p != NULL; free(p); }

static const char *draw(const void *text, size_t len, int w, int h, svgimage_t *svg)
{
    byte *copy = malloc(len ? len : 1);
    memcpy(copy, text, len);
    const char *error = SVG_Rasterize(copy, len, w, h, svg);
    free(copy);
    assert(live == !error && !error == !!svg->pixels);
    return error;
}
static void release(svgimage_t *svg) { Z_Free(svg->pixels); assert(!live); }
static void rejects(const char *text, const char *why)
{
    svgimage_t svg;
    const char *error = draw(text, strlen(text), 64, 64, &svg);
    if (!error || !strstr(error, why)) {
        fprintf(stderr, "%s: got %s, wanted %s\n", text, error, why);
        abort();
    }
    error = draw(text, strlen(text), 0, 0, &svg);
    assert(error && strstr(error, why));
}
static const byte *pixel(const svgimage_t *svg, double x, double y)
{
    int px = x * svg->raster_width, py = y * svg->raster_height;
    return svg->pixels + (py * svg->raster_width + px) * 4;
}
static void shape(const char *body, double x, double y, uint32_t rgb, int alpha)
{
    char text[1024];
    svgimage_t svg;
    Q_snprintf(text, sizeof(text), "<svg viewBox='0 0 100 100'>%s</svg>", body);
    const char *error = draw(text, strlen(text), 100, 100, &svg);
    const byte *p = error ? NULL : pixel(&svg, x / 100, y / 100);
    if (!p || abs(p[3] - alpha) > 1 || (alpha && (p[0] << 16 | p[1] << 8 | p[2]) != rgb)) {
        fprintf(stderr, "%s: %s at %g %g\n", body, error ? error : "wrong pixel", x, y);
        abort();
    }
    release(&svg);
}
static void crosshairs(char **paths)
{
    static const struct { double white[2], black[2], clear[2]; int alpha; } spots[] = {
        { { 128, 12 }, { 128, 5.5 }, { 60, 128 }, 255 }, { { 80, 128 }, { 128, 8 }, { 2, 2 }, 115 },
        { { 128, 88 }, { 117.5, 88 }, { 128, 128 }, 255 }, { { 128, 128 }, { 117.5, 60 }, { 60, 60 }, 255 },
        { { 128, 128 }, { 113.5, 80 }, { 60, 60 }, 255 }, { { 128, 128 }, { 113.5, 128 }, { 60, 60 }, 255 },
        { { 128, 128 }, { 128, 116.5 }, { 128, 60 }, 255 }, { { 128, 128 }, { 116, 128 }, { 128, 14 }, 255 },
        { { 128, 100 }, { 119.5, 100 }, { 128, 14 }, 255 },
    };
    static const struct { int w, h; } sizes[] = {
        { 6, 6 }, { 32, 32 }, { 64, 64 }, { 96, 96 }, { 85, 64 }, { 160, 160 }, { 256, 256 }, { 1024, 1024 }
    };
    for (int i = 0; i < q_countof(spots); i++) {
        byte text[4096];
        FILE *f = fopen(paths[i], "rb");
        assert(f);
        size_t len = fread(text, 1, sizeof(text), f);
        fclose(f);
        for (int j = 0; j < q_countof(sizes); j++) {
            svgimage_t svg;
            assert(!draw(text, len, sizes[j].w, sizes[j].h, &svg));
            assert(svg.width == 256 && svg.height == 256);
            assert(svg.raster_width == sizes[j].w && svg.raster_height == sizes[j].h);
            int drawn = 0;
            for (int k = 0; k < sizes[j].w * sizes[j].h; k++) {
                const byte *p = svg.pixels + k * 4;
                assert(p[0] == p[1] && p[1] == p[2]);
                drawn += p[3] > 0;
            }
            assert(drawn && drawn <= sizes[j].w * sizes[j].h);
            if (sizes[j].h >= 256) {
                const byte *p = pixel(&svg, spots[i].white[0] / 256, spots[i].white[1] / 256);
                assert(p[0] == 255 && abs(p[3] - spots[i].alpha) <= 1);
                p = pixel(&svg, spots[i].black[0] / 256, spots[i].black[1] / 256);
                assert(p[0] <= 8 && p[3] >= 240);
                assert(!pixel(&svg, spots[i].clear[0] / 256, spots[i].clear[1] / 256)[3]);
            }
            release(&svg);
        }
        svgimage_t svg;
        assert(!draw(text, len, 64, 64, &svg));
        if (i == 2 || i == 3 || i == 5)
            for (int k = 0; k < 64 * 64; k++)
                assert(svg.pixels[k * 4 + 3] % 255 == 0 && svg.pixels[k * 4] % 255 == 0);
        for (int y = 0; y < 64; y++) {
            for (int x = 0; x < 64; x++) {
                const byte *p = svg.pixels + (y * 64 + x) * 4, *q = svg.pixels + (y * 64 + 63 - x) * 4;
                if (abs(p[3] - q[3]) > 8) {
                    fprintf(stderr, "ch%d is lopsided at %d %d: %d %d\n", i + 19, x, y, p[3], q[3]);
                    abort();
                }
            }
        }
        release(&svg);
    }
}
static void shapes(void)
{
    shape("<rect x='10' y='10' width='20' height='20' fill='#f80'/>", 15, 15, 0xff8800, 255);
    shape("<rect width='100' height='100' rx='50' fill='red'/>", 3, 3, 0, 0);
    shape("<rect width='100' height='100' ry='50' fill='red'/>", 50, 3, 0xff0000, 255);
    shape("<ellipse cx='50' cy='50' rx='40' ry='10'/>", 50, 35, 0, 0);
    shape("<circle cx='50' cy='50' r='40' fill='white' fill-opacity='.5'/>", 50, 50, 0xffffff, 128);
    shape("<circle cx='50' cy='50' r='40' fill='rgb(0, 0, 255)' style='opacity: 50% ; fill : lime;'/>", 50, 50, 0x00ff00, 128);
    shape("<g fill='red' transform='translate(50 50) rotate(90) scale(2)'><rect x='10' width='5' height='5'/></g>", 45, 75, 0xff0000, 255);
    shape("<rect width='10' height='10' transform='rotate(180, 50, 50)'/>", 95, 95, 0, 255);
    shape("<rect width='10' height='10' transform='matrix(1 0 0 1 40 0) skewX(45)'/>", 55, 8, 0, 255);
    shape("<path d='M0 0h40v40h-40zM10 10v20h20v-20z'/>", 20, 20, 0, 0);
    shape("<path d='M0 0h40v40h-40zM10 10h20v20h-20z'/>", 20, 20, 0, 255);
    shape("<path fill-rule='evenodd' d='M0 0h40v40h-40zM10 10h20v20h-20z'/>", 20, 20, 0, 0);
    shape("<path d='M0,50C0,0 100,0 100,50'/>", 50, 15, 0, 255);
    shape("<path d='M0,50C0,0 50,0 50,50S100,100 100,50'/>", 75, 80, 0, 255);
    shape("<path d='M0 50Q25 0 50 50T100 50'/>", 75, 65, 0, 255);
    shape("<path d='M10 50a40 40 0 0180 0'/>", 50, 15, 0, 255);
    shape("<path d='M10 50A40 40 0 0 0 90 50'/>", 50, 15, 0, 0);
    shape("<polygon points='10,10 90,10 50,90'/>", 50, 50, 0, 255);
    shape("<polyline fill='none' stroke='red' stroke-width='6' points='10,10 50,10 50,50'/>", 52, 8, 0xff0000, 255);
    shape("<polyline fill='none' stroke='red' stroke-width='6' stroke-linejoin='bevel' points='10,10 50,10 50,50'/>", 52, 7, 0, 0);
    shape("<polyline fill='none' stroke='red' stroke-width='40' stroke-linejoin='round' points='10,50 50,50 50,90'/>", 62, 38, 0xff0000, 255);
    shape("<line x1='30' y1='50' x2='60' y2='50' stroke='red' stroke-width='10'/>", 27, 50, 0, 0);
    shape("<line x1='30' y1='50' x2='60' y2='50' stroke='red' stroke-width='10' stroke-linecap='square'/>", 25, 45, 0xff0000, 255);
    shape("<line x1='30' y1='50' x2='60' y2='50' stroke='red' stroke-width='20' stroke-linecap='round'/>", 22, 50, 0xff0000, 255);
    shape("<path d='M50 50h0' stroke='red' stroke-width='20' stroke-linecap='round'/>", 57, 50, 0xff0000, 255);
    shape("<defs><rect width='100' height='100'/></defs><image href='file:///etc/passwd'/><use href='http://x/y.svg#z'/>", 50, 50, 0, 0);
    shape("<rect width='100' height='100' fill='url(http://x/y.svg#z)'/>", 50, 50, 0, 0);
    shape("<!-- <rect> --><title>x</title><rect r='nan' width='100' height='100'/>", 50, 50, 0, 255);
}
static void limits(void)
{
    static const char *const bad[][2] = {
        { "", "not text" }, { "   ", "Missing <svg>" }, { "<html></html>", "Missing <svg>" }, { "<g/>", "Missing <svg>" },
        { "<svg/>", "Missing SVG dimensions" }, { "<svg width='8'/>", "Missing SVG dimensions" },
        { "<svg width='0' height='8'/>", "dimensions" }, { "<svg width='-8' height='8'/>", "dimensions" },
        { "<svg width='NaN' height='8'/>", "Invalid number" }, { "<svg width='inf' height='8'/>", "Invalid number" },
        { "<svg width='1e9' height='8'/>", "Invalid number" }, { "<svg width='1e999999999999' height='8'/>", "Invalid number" },
        { "<svg viewBox='0 0 0 0'/>", "viewBox" }, { "<svg viewBox='0 0 -1 1'/>", "viewBox" }, { "<svg viewBox='0 0 1'/>", "viewBox" },
        { "<svg viewBox='0 0 1e300 1'/>", "viewBox" }, { "<svg viewBox='nan 0 1 1'/>", "viewBox" },
        { "<svg width='1' height='1' viewBox='0 0 1e-99 1e-99'/>", "out of range" },
        { "<svg height='1e6' viewBox='0 0 1e6 1e-9'/>", "dimensions" },
        { "<svg viewBox='0 0 9 9'>", "Unexpected end" }, { "<svg viewBox='0 0 9 9'", "Malformed" },
        { "<svg viewBox='0 0 9 9'><g></svg>", "Mismatched" }, { "<svg viewBox='0 0 9 9", "Malformed" },
        { "<svg viewBox=0/>", "Malformed" }, { "<!-- <svg", "Malformed" }, { "<>", "Malformed" },
        { "<!DOCTYPE svg [<!ENTITY a SYSTEM 'file:///etc/passwd'>]><svg viewBox='0 0 9 9'/>", "Malformed" },
        { "<svg viewBox='0 0 9 9'><circle r='-1'/></svg>", "Negative" }, { "<svg viewBox='0 0 9 9'><circle r='NaN'/></svg>", "Invalid number" },
        { "<svg viewBox='0 0 9 9'><rect width='1' height='-1'/></svg>", "Negative" },
        { "<svg viewBox='0 0 9 9'><rect stroke-width='infinity'/></svg>", "Invalid number" },
        { "<svg viewBox='0 0 9 9'><path d='L1 1'/></svg>", "Invalid path" }, { "<svg viewBox='0 0 9 9'><path d='M1'/></svg>", "Invalid path" },
        { "<svg viewBox='0 0 9 9'><path d='M0 0A1 1 0 2 0 1 1'/></svg>", "Invalid path" }, { "<svg viewBox='0 0 9 9'><path d='M0 0Z1'/></svg>", "Invalid path" },
        { "<svg viewBox='0 0 9 9'><polygon points='1 2 3'/></svg>", "Invalid points" },
        { "<svg viewBox='0 0 9 9'><g transform='scale(1e6) scale(1e6)'/></svg>", "out of range" },
        { "<svg viewBox='0 0 9 9'><g transform='skewX(90)'/></svg>", "out of range" },
        { "<svg viewBox='0 0 9 9'><g transform='scale('/></svg>", "Invalid transform" }, { "<svg viewBox='0 0 9 9'><g fill='#12'/></svg>", "Invalid color" },
    };
    static char text[SVG_MAX_BYTES + 1];
    svgimage_t svg;

    for (int i = 0; i < q_countof(bad); i++)
        rejects(bad[i][0], bad[i][1]);

    static const struct { const char *text; int w, h; } natural[] = {
        { "<svg width='1e6' height='1e6'/>", 1024, 1024 }, { "<svg width='1e6' height='1'/>", 1024, 1 },
        { "<svg width='.2' height='.2px'/>", 1, 1 }, { "<svg width='100%' viewBox='0 0 30 20'/>", 30, 20 },
        { "<svg width='60' viewBox='0 0 30 20'/>", 60, 40 }, { "\xef\xbb\xbf<?xml version='1.0'?><svg viewBox='-5 -5 10 10'/>", 10, 10 },
    };
    for (int i = 0; i < q_countof(natural); i++) {
        assert(!draw(natural[i].text, strlen(natural[i].text), 0, 0, &svg));
        assert(svg.width == natural[i].w && svg.raster_width == natural[i].w);
        assert(svg.height == natural[i].h && svg.raster_height == natural[i].h);
        release(&svg);
    }

    strcpy(text, "<svg viewBox='0 0 9 9'/>");
    size_t used = strlen(text);
    assert(draw(text, used + 1, 9, 9, &svg));
    memset(text + used, ' ', sizeof(text) - used);
    assert(!draw(text, SVG_MAX_BYTES, 9, 9, &svg));
    release(&svg);
    assert(!strcmp(draw(text, SVG_MAX_BYTES + 1, 9, 9, &svg), "SVG is larger than 256 KiB"));
    static const int sizes[][2] = { { -1, 9 }, { 9, 0 }, { 1025, 9 }, { 9, INT_MAX }, { INT_MIN, INT_MIN } };
    for (int i = 0; i < q_countof(sizes); i++)
        assert(!strcmp(draw(text, used, sizes[i][0], sizes[i][1], &svg), "Invalid SVG raster size"));

    static const char *const heavy[] = {
        "<circle r='1e6' stroke='red' stroke-width='9'/>", "<rect width='9' height='9'/>",
        "<path stroke='red' d='M0 0A9 9 0 0 1 9 9'/>", "<g>"
    };
    for (int i = 0; i < q_countof(heavy); i++) {
        strcpy(text, "<svg viewBox='0 0 9 9'>");
        for (used = strlen(text); used + strlen(heavy[i]) < SVG_MAX_BYTES; used += strlen(heavy[i]))
            strcpy(text + used, heavy[i]);
        const char *error = draw(text, used, 1024, 1024, &svg);
        assert(error && (strstr(error, "complex") || strstr(error, "deeply")));
    }
    strcpy(text, "<svg viewBox='0 0 9 9'><path d='M0 0");
    for (used = strlen(text); used < SVG_MAX_BYTES - 4; used += 4)
        strcpy(text + used, " 1 2");
    strcpy(text + used, "'/>");
    assert(strstr(draw(text, used + 3, 9, 9, &svg), "complex"));
}
static void fuzz(char **paths)
{
    static const char *const tokens[] = { "1e99", "-1", "NaN", "1e-99", "999999", "<g>", "</g>", "/>", "\"", "'", "rotate(", "scale(1e6)",
        "A1 1 0 01 9 9", "z", "M", "<!--", "<![CDATA[", "style=\"", "stroke-linejoin=\"round\"", "stroke-width=\"1e6\"" };
    unsigned seed = 226, passed = 0;
#define NEXT(n) ((seed = seed * 1664525u + 1013904223u) >> 8) % (n)
    for (int i = 0; i < 4000; i++) {
        byte text[4096];
        FILE *f = fopen(paths[i % 9], "rb");
        size_t len = fread(text, 1, 2048, f);
        fclose(f);
        for (int j = NEXT(6); j >= 0; j--) {
            size_t at = NEXT(len);
            if (NEXT(2)) {
                text[at] = NEXT(3) ? "0123456789.-e<>/\"= "[NEXT(19)] : NEXT(256);
            } else {
                const char *token = tokens[NEXT(q_countof(tokens))];
                size_t size = strlen(token);
                memmove(text + at + size, text + at, len - at);
                memcpy(text + at, token, size);
                len += size;
            }
        }
        svgimage_t svg;
        if (!draw(text, len, 1 + NEXT(96), 1 + NEXT(96), &svg)) {
            passed++;
            release(&svg);
        }
    }
    assert(passed > 100 && passed < 3900);
}
int main(int argc, char **argv)
{
    assert(argc == 10);
    crosshairs(argv + 1);
    shapes();
    limits();
    fuzz(argv + 1);
}
C
    svg_test() {
      cc -std=gnu11 -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all -DUSE_LITTLE_ENDIAN=1 -DUSE_CLIENT=1 -DUSE_REF=1 \
        -I"$box/clean/inc" -I"$box/clean/src/refresh" "$box/svg.c" "$1" "$box/clean/src/shared/shared.c" -lm -o "$box/svg" || return 2
      ASAN_OPTIONS=quarantine_size_mb=1 "$box/svg" "$repo"/assets/q2-hud/pics/ch{19..27}.svg
    }
    ok "SVG crosshairs rasterize at every size with black outlines and white fills, and hostile input fails cleanly" svg_test "$box/clean/src/refresh/svg.c"
    svg_catches() {
      sed "$2" "$box/clean/src/refresh/svg.c" >"$box/svg-$1.c"
      ! cmp -s "$box/clean/src/refresh/svg.c" "$box/svg-$1.c" || return 1
      local rc=0
      svg_test "$box/svg-$1.c" || rc=$?
      (( rc == 1 || rc == 134 ))
    }
    ok "SVG test rejects a missing size limit" svg_catches bytes 's/len > SVG_MAX_BYTES/0/'
    ok "SVG test rejects an unbounded work budget" svg_catches work 's/s->work < 0/0/'
    ok "SVG test rejects a leaked canvas" svg_catches leak '/IMG_FreePixels(s->canvas);/s/.*/        ;/'
    ok "SVG test rejects unchecked transforms" svg_catches range 's/!(fabs(v\[i\]) <= SVG_MAX_MATRIX)/0/'

    cat >"$box/hits.c" <<'C'
#include <assert.h>
#include "g_local.h"

static edict_t host, target;
static gclient_t player, bot;
static cvar_t dm, zero, mode, duration = { .integer = 200 };
cvar_t *deathmatch = &dm, *coop = &zero, *dmflags = &zero, *skill = &zero;
level_locals_t level;
int meansOfDeath;
bool Bot_IsHost(edict_t *ent) { return ent == &host; }
bool OnSameTeam(edict_t *a, edict_t *b) { return false; }
vec_t VectorNormalize2(const vec3_t in, vec3_t out) { abort(); }
#define SpawnDamage(...) ((void)0)
#define CheckPowerArmor(...) 0
static int armor;
#define CheckArmor(...) armor
#define CheckTeamDamage(...) false
#define Killed(...) ((void)0)
#define M_ReactToDamage(...) ((void)0)
static void pain(edict_t *t, edict_t *a, float k, int d) {}

static cvar_t *cl_hit_markers = &mode, *scr_hit_marker_time = &duration;
static struct { int hit_marker_count; unsigned hit_marker_time; } cl;
static struct { unsigned realtime; } cls;
static struct { int count; } te;
static struct { int hit_marker_pic; } scr = {42};
static int events, sounds, draws, bytes, payload;
enum { listener_entnum = 1, cl_sfx_hit_marker = 77 };
#define R_SetColor(...) ((void)0)
static void SCR_DrawReticle(int pic)
{
    assert(pic == 42);
    draws++;
}
static void S_StartSound(const vec3_t origin, int ent, int channel, int sfx, float vol, float att, float offset)
{
    assert(!origin && ent == listener_entnum && channel == 257 && sfx == 77 && vol == 1 && att == ATTN_NONE);
    sounds++;
}
static void write_byte(int n) { assert(n == (bytes++ ? TE_DAMAGE_DEALT : svc_temp_entity)); }
static void write_short(int n) { assert(bytes == 2 && n > 0 && n <= INT16_MAX); payload = n; }
static int MSG_ReadShort(void) { return payload; }
static void receive(edict_t *ent, qboolean reliable)
{
    assert(ent == &host && !reliable && bytes == 2 && payload);
    events++;
    bytes = 0;
    switch (TE_DAMAGE_DEALT) {
C
    sed -n '/^    case TE_DAMAGE_DEALT:/,/break;/p' "$box/clean/src/client/parse.c" >>"$box/hits.c"
    print -r -- '    }
    switch (TE_DAMAGE_DEALT) {' >>"$box/hits.c"
    sed -n '/^    case TE_DAMAGE_DEALT:/,/break;/p' "$box/clean/src/client/tent.c" >>"$box/hits.c"
    print -r -- '    }
    payload = 0;
}' >>"$box/hits.c"
    sed -n '/^static void SCR_DrawHitMarker(/,/^}/p' "$box/clean/src/client/screen.c" >>"$box/hits.c"
    sed -n '/^void T_Damage(/,/^}/p' "$box/clean/src/game/g_combat.c" >>"$box/hits.c"
    cat >>"$box/hits.c" <<'C'
game_import_t gi = { .WriteByte = write_byte, .WriteShort = write_short, .unicast = receive };
static void hit(edict_t *victim, int damage)
{
    vec3_t point = {0};
    T_Damage(victim, &host, &host, point, point, point, damage, 0, DAMAGE_RADIUS, MOD_UNKNOWN);
}
int main(void)
{
    host.client = &player;
    host.takedamage = true;
    host.health = 100;
    host.pain = pain;
    target.takedamage = true;
    target.pain = pain;
    for (int i = 0; i <= 2; i++) {
        dm.value = i != 1;
        target.client = dm.value ? &bot : NULL;
        target.svflags = dm.value ? 0 : SVF_MONSTER;
        target.health = 10;
        mode.integer = i;
        cls.realtime = 100;
        hit(&target, 10);
        assert(events == i + 1 && cl.hit_marker_count == (i ? 10 : 0));
        assert(!i || cl.hit_marker_time == 100);
        assert(sounds == (i == 2));
        draws = 0;
        SCR_DrawHitMarker();
        assert(draws == (i > 0));
        cls.realtime += 201;
        SCR_DrawHitMarker();
        assert(!cl.hit_marker_count && draws == (i > 0));
        hit(&target, 10);
        assert(events == i + 1);
    }
    target.health = 100;
    hit(&host, 1);
    hit(&target, 0);
    target.flags = FL_GODMODE;
    hit(&target, 1);
    target.flags = 0;
    target.client = NULL;
    hit(&target, 1);
    assert(events == 3 && sounds == 1);
    target.client = &bot;
    target.health = 100;
    armor = 4;
    hit(&target, 4);
    assert(target.health == 100 && cl.hit_marker_count == 4 && events == 4 && sounds == 2);
}
C
    cc -std=c11 -DUSE_LITTLE_ENDIAN=1 -DUSE_NEW_GAME_API=1 -DUSE_PROTOCOL_EXTENSIONS=1 -I"$box/clean/inc" -I"$box/clean/src/game" "$box/hits.c" -lm -o "$box/hits"
    ok "local bot and monster damage reaches the client in all marker modes and expires" "$box/hits"

    cat >"$box/crosshair.c" <<'C'
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#define max(a,b) ((a) > (b) ? (a) : (b))
#define Q_rint(x) ((x) < 0 ? ((int)((x) - 0.5f)) : ((int)((x) + 0.5f)))
#define Q_stricmp strcasecmp
#define q_countof(a) (sizeof(a) / sizeof((a)[0]))
#include <stdbool.h>
#define min(a,b) ((a) < (b) ? (a) : (b))
#define MakeColor(r,g,b,a) ((r)+(g)+(b)+(a))
enum { STAT_LAYOUTS, STAT_AMMO, LAYOUTS_LAYOUT = 1, LAYOUTS_INVENTORY = 2 };
#define GUNINDEX_MASK 8191
typedef unsigned char byte;
typedef struct { int integer; float value; } cvar_t;
typedef int qhandle_t;
static struct {
    struct { int u32; } preview_color;
    qhandle_t hit_marker_pic, sb_pics[2][10];
    int hud_width, hud_height;
    float hud_scale;
} scr = { .hud_scale = 1 };
static struct { int width, height; } r_config = { 640, 480 };
static struct {
    struct { struct {
        unsigned gunindex;
        int stats[2];
        struct { int pm_flags; short velocity[3]; } pmove;
    } ps; } frame;
    struct { unsigned max_models; } csr;
    byte weapon_crosshair[4];
    struct { byte weapon, ammo; } bar_items[12];
    int inventory[256];
    float predicted_velocity[3];
} cl;
static cvar_t bar, alpha, *scr_weaponbar = &bar, *scr_alpha = &alpha;
static int pics[500], draws, accents, tint, last_x, last_y, last_w, last_h;
static float aspect, draw_scale = 1;
static cvar_t scale = { .value = 1 }, offset_x, offset_y, stretch;
static cvar_t *ch_scale = &scale, *ch_x = &offset_x, *ch_y = &offset_y, *cl_aspect_hud = &stretch;
static float V_Aspect(void) { return aspect; }
static void R_SetScale(float value) { draw_scale = value; }
static void R_SetScale2D(float value) { draw_scale = value; }
static void R_DrawExactPic(int x, int y, int w, int h, int pic)
{
    assert(draw_scale == 1);
    last_x = x;
    last_y = y;
    last_w = w;
    last_h = h;
    pics[draws++] = pic;
}
static void R_SetColor(int color) { tint = color; }
static void R_ClearColor(void) { tint = 0; }
static void R_DrawStretchPic(int x, int y, int w, int h, int pic)
{
    assert(x >= 0 && x + w <= scr.hud_width && y >= 32 && y + h <= scr.hud_height - 76);
    pics[draws++] = pic;
}
static void R_DrawFill32(int x, int y, int w, int h, int color)
{
    assert(color && x >= 0 && y >= 32);
    accents += w == 2 || h == 2;
}
static cvar_t dx, dy, *scr_speed_x = &dx, *scr_speed_y = &dy;
typedef float vec3_t[3];
enum { UI_CENTER = 1, PMF_NO_PREDICTION = 64 };
static struct { struct { int playback; } demo; struct { int protocol, message; } netchan; } cls;
static cvar_t prediction, *cl_predict = &prediction;
static int (*Q_snprintf)(char *, size_t, const char *, ...) = snprintf;
static const char *expected_speed = " 321 ups";
static void SCR_DrawString(int x, int y, int flags, const char *text)
{
    assert(flags == UI_CENTER && !strcmp(text, expected_speed));
    assert(x == 480 + dx.integer && y == (dy.integer < 0 ? 468 : 20));
}
static cvar_t enabled, *ch_weapon = &enabled;
static cvar_t gun, hand, *cl_gun = &gun, *info_hand = &hand;
enum { PROTOCOL_VERSION_R1Q2 = 35, clc_setting, CLS_NOGUN };
static int last_setting;
static void MSG_WriteByte(int value) { assert(value == clc_setting); }
static void MSG_WriteShort(int value) { last_setting = value; }
static void MSG_FlushTo(int *message) { *message = last_setting; }
static float Cvar_ClampValue(cvar_t *v, float lo, float hi) { return v->value = fminf(hi, fmaxf(lo, v->value)); }
static void R_GetPicSize(int *w, int *h, qhandle_t pic)
{
    *w = pic == 1 ? 8 : pic == 2 ? 64 : pic >= 19 && pic <= 27 ? 256 : 128;
    *h = pic == 1 ? 8 : pic >= 19 && pic <= 27 ? 256 : 128;
}
C
    sed -n '/^int R_Width2D(/,/^}/p' "$box/clean/src/refresh/draw.c" >>"$box/crosshair.c"
    sed -n -e '/^static inline int Q_clip(/,/^}/p' -e '/^#define VectorCopy(/p' -e '/^#define VectorScale(/,/))$/p' \
      "$box/clean/inc/shared/shared.h" >>"$box/crosshair.c"
    sed -n -e '/^void CL_GetVelocity(/,/^}/p' -e '/^static void CL_UpdateGunSetting(/,/^}/p' "$box/clean/src/client/main.c" >>"$box/crosshair.c"
    sed -n -e '1,/^static crosshair_t crosshairs\[\]/ { /^typedef struct {$/,/^} crosshair_t;/p; }' \
      -e '/^static crosshair_t crosshairs\[\]/,/^};/p' \
      -e '/^bool SCR_DrawCrosshairPreview(/,/^}/p' -e '/^static float SCR_Stretch2D(/,/^}/p' -e '/^static void ch_pic_size(/,/^}/p' -e '/^static void SCR_DrawReticle(/,/^}/p' -e '/^static void ch_scale_changed(/,/^}/p' \
      -e '/^static struct weapon_bar_entry {$/,/^};/p' -e '/^void SCR_UpdateWeaponItem(/,/^}/p' \
      -e '/^static void SCR_DrawWeaponBar(/,/^}/p' \
      -e '/^static void SCR_DrawSpeed(/,/^}/p' \
      -e '/^byte SCR_WeaponSlot(/,/^}/p' -e '/^static const crosshair_t \*SCR_CurrentCrosshair(/,/^}/p' \
      "$box/clean/src/client/screen.c" >>"$box/crosshair.c"
    cat >>"$box/crosshair.c" <<'C'
static void check_reticle(int width, int height, float hud_scale, float value, int w, int h)
{
    static const int offsets[][2] = { { 0, 0 }, { 3, -5 } };
    r_config.width = scr.hud_width = width;
    r_config.height = scr.hud_height = height;
    scr.hud_scale = hud_scale;
    scale.value = value;
    ch_scale_changed(&scale);
    draw_scale = 1;
    for (int i = 0; i < 2; i++) {
        offset_x.integer = offsets[i][0];
        offset_y.integer = offsets[i][1];
        SCR_DrawReticle(19);
        assert(last_w == w && last_h == h);
        assert(fabs(last_x + w / 2.0 - width / 2.0 - offsets[i][0] * SCR_Stretch2D(hud_scale) / hud_scale) <= 1);
        assert(fabs(last_y + h / 2.0 - height / 2.0 - offsets[i][1] / hud_scale) <= 0.5);
    }
    offset_x.integer = offset_y.integer = 0;
}
static void check_reticles(void)
{
    static const struct { float scale; int size; } sizes[] = {
        { 0, 6 }, { 0.1f, 6 }, { 0.95f, 61 }, { 1, 64 }, { 1.5f, 96 }, { 2.5f, 160 }, { 4, 256 }, { 99, 256 }
    };
    for (aspect = 0; aspect < 2; aspect += 1.3333f) {
        stretch.integer = 0;
        for (size_t i = 0; i < q_countof(sizes); i++)
            check_reticle(3840, 2160, 0.25f, sizes[i].scale, sizes[i].size, sizes[i].size);
    }
    aspect = 1.3333f;
    stretch.integer = 1;
    check_reticle(3840, 2160, 0.25f, 1, 85, 64);
    check_reticle(3840, 2160, 0.25f, 1.5f, 128, 96);
    check_reticle(1920, 1080, 0.5f, 1.5f, 64, 48);
    aspect = 0;
    check_reticle(3840, 2160, 0.25f, 1.5f, 96, 96);
    stretch.integer = 0;
    check_reticle(1920, 1080, 0.5f, 1, 32, 32);
    check_reticle(3457, 2235, 0.25f, 1, 64, 64);
    check_reticle(640, 480, 1, 0.1f, 2, 2);
    for (int i = 0, last = 0; i <= 48; i++) {
        int size = lroundf(6.4f + i * 3.2f);
        check_reticle(3840, 2160, 0.25f, 0.1f + i * 0.05f, size, size);
        assert(size - last <= 6);
        last = size;
    }
}
static void check_preview(void)
{
    static const struct { float ui, scale; int w, h; } cases[] = {
        { 0.25f, 1, 64, 64 }, { 0.25f, 2.5f, 160, 160 }, { 0.25f, 4, 160, 160 }, { 1, 4, 40, 40 }, { 0.5f, 0.1f, 6, 6 },
    };
    r_config.width = 3840;
    r_config.height = 2160;
    scr.hud_scale = 0.25f;
    crosshairs[0].pic = 19;
    for (stretch.integer = 0; stretch.integer < 2; stretch.integer++) {
        aspect = stretch.integer ? 1.3333f : 0;
        for (size_t i = 0; i < q_countof(cases); i++) {
            scale.value = cases[i].scale;
            int center = R_Width2D(cases[i].ui) / 2;
            assert(SCR_DrawCrosshairPreview(NULL, center, 50, 40, cases[i].ui) && draw_scale == cases[i].ui);
            assert(last_h == cases[i].h && abs(last_w - Q_rint(cases[i].w * (stretch.integer ? 4 / 3.0f : 1))) <= 1);
            assert(abs(last_x * 2 + last_w - 3840) <= 1 && abs(last_y * 2 + last_h - Q_rint(100 / cases[i].ui)) <= 1);
        }
    }
    aspect = 0;
    stretch.integer = 0;
}
int main(void)
{
    cls.netchan.protocol = PROTOCOL_VERSION_R1Q2;
    CL_UpdateGunSetting();
    assert(cls.netchan.message == 1);
    bar.integer = 1;
    CL_UpdateGunSetting();
    assert(cls.netchan.message == 2);
    gun.integer = 1;
    hand.integer = 2;
    CL_UpdateGunSetting();
    assert(cls.netchan.message == 2);
    hand.integer = bar.integer = 0;
    CL_UpdateGunSetting();
    assert(cls.netchan.message == 0);
    scr.hud_width = 960;
    scr.hud_height = 540;
    cl.predicted_velocity[0] = -192.5f;
    cl.predicted_velocity[1] = 256.5f;
    cl.predicted_velocity[2] = 900;
    cl_predict->integer = 1;
    dy.integer = -72;
    SCR_DrawSpeed();
    dx.integer = -20;
    dy.integer = 20;
    SCR_DrawSpeed();
    cl.frame.ps.pmove.velocity[0] = 1440;
    cl.frame.ps.pmove.velocity[1] = -1920;
    cl.frame.ps.pmove.velocity[2] = 4096;
    expected_speed = " 300 ups";
    cls.demo.playback = 1;
    SCR_DrawSpeed();
    cls.demo.playback = 0;
    cl_predict->integer = 0;
    SCR_DrawSpeed();
    cl_predict->integer = 1;
    cl.frame.ps.pmove.pm_flags = PMF_NO_PREDICTION;
    SCR_DrawSpeed();
    cvar_t vars[q_countof(crosshairs)] = {0};
    for (size_t i = 0; i < q_countof(crosshairs); i++) {
        crosshairs[i].var = &vars[i];
        crosshairs[i].pic = atoi(crosshairs[i].initial);
    }
    crosshairs[0].pic = 1;
    scr.hit_marker_pic = 2;
    int w, h;
    ch_pic_size(2, &w, &h);
    assert(w == 8 && h == 16);
    cl.csr.max_models = 4;
    cl.frame.ps.gunindex = 8192 | 3;
    cl.weapon_crosshair[3] = SCR_WeaponSlot("models/weapons/v_blast/tris.md2");
    assert(SCR_CurrentCrosshair() == crosshairs);
    enabled.integer = 1;
    const struct { const char *path, *name; int pic; } cases[] = {
        { "blast", "blaster", 6 }, { "shotg", "shotgun", 7 }, { "shotg2", "ssg", 7 },
        { "machn", "machinegun", 5 }, { "chain", "chaingun", 8 }, { "handgr", "grenades", 3 },
        { "launch", "gl", 12 }, { "rocket", "rl", 4 }, { "hyperb", "hb", 8 },
        { "rail", "rail", 9 }, { "bfg", "bfg", 10 },
    };
    for (size_t i = 0; i < q_countof(cases); i++) {
        char path[64];
        snprintf(path, sizeof(path), "models/weapons/v_%s/tris.md2", cases[i].path);
        cl.weapon_crosshair[3] = SCR_WeaponSlot(path);
        const crosshair_t *ch = SCR_CurrentCrosshair();
        assert(ch != crosshairs && !strcmp(ch->name + 3, cases[i].name));
        ch_pic_size(ch->pic, &w, &h);
        assert(ch->pic == cases[i].pic && w == 16 && h == 16);
        ch->var->integer = -1;
        assert(SCR_CurrentCrosshair() == crosshairs);
        ch->var->integer = 0;
        assert(SCR_CurrentCrosshair() == ch);
    }
    cl.weapon_crosshair[3] = SCR_WeaponSlot("models/weapons/v_shotg3/tris.md2");
    assert(SCR_CurrentCrosshair() == crosshairs);
    cl.frame.ps.gunindex = 0;
    assert(SCR_CurrentCrosshair() == crosshairs);
    cl.frame.ps.gunindex = 4;
    assert(SCR_CurrentCrosshair() == crosshairs);
    cl.frame.ps.gunindex = 8192 | 3;
    cl.weapon_crosshair[3] = SCR_WeaponSlot("models/weapons/v_rail/tris.md2");
    bar_weapons[10].pic = 100;
    scr.sb_pics[1][0] = 200;
    scr.sb_pics[0][7] = 207;
    SCR_DrawWeaponBar();
    assert(!draws);
    bar.integer = 1;
    SCR_DrawWeaponBar();
    assert(accents == 1 && draws == 2 && pics[0] == 100 && pics[1] == 200);
    SCR_UpdateWeaponItem(42, "Railgun");
    SCR_UpdateWeaponItem(250, "Slugs");
    cl.inventory[42] = 1;
    cl.inventory[250] = 7;
    cl.weapon_crosshair[3] = SCR_WeaponSlot("models/weapons/v_blast/tris.md2");
    draws = accents = 0;
    SCR_DrawWeaponBar();
    assert(accents == 1 && draws == 3 && pics[1] == 100 && pics[2] == 207);
    SCR_UpdateWeaponItem(42, "Unknown");
    draws = 0;
    SCR_DrawWeaponBar();
    assert(draws == 1);
    for (int i = 1; i <= 11; i++) {
        SCR_UpdateWeaponItem(i, bar_weapons[i].name);
        cl.inventory[i] = 1;
    }
    scr.hud_width = 320;
    scr.hud_height = 240;
    for (bar.integer = 1; bar.integer <= 3; bar.integer++) {
        draws = accents = 0;
        SCR_DrawWeaponBar();
        assert(accents == 1 && draws >= 11);
    }
    scale.value = 0.75f;
    ch_pic_size(1, &w, &h);
    assert(w == 6 && h == 6);
    ch_pic_size(3, &w, &h);
    assert(w == 12 && h == 12);
    scr.preview_color.u32 = 123;
    draws = 0;
    crosshairs[0].pic = 21;
    crosshairs[1].pic = 38;
    scale.value = 2;
    assert(SCR_DrawCrosshairPreview(NULL, 160, 100, 40, 1));
    assert(pics[0] == 21 && last_w == 32 && last_h == 32 && !tint);
    vars[1].integer = -1;
    assert(SCR_DrawCrosshairPreview(vars + 1, 160, 100, 40, 1) && pics[1] == 21);
    vars[1].integer = 38;
    assert(SCR_DrawCrosshairPreview(vars + 1, 160, 100, 40, 1) && pics[2] == 38);
    crosshairs[1].pic = 2;
    scale.value = 9;
    ch_scale_changed(&scale);
    assert(scale.value == 4 && SCR_DrawCrosshairPreview(vars + 1, 160, 100, 40, 1));
    assert(last_w == 20 && last_h == 40);
    vars[1].integer = crosshairs[1].pic = 0;
    assert(!SCR_DrawCrosshairPreview(vars + 1, 160, 100, 40, 1) && draws == 4);
    draws = 0;
    check_reticles();
    check_preview();
}
C
    cc -std=c11 -Wall -Wextra -Werror -Wno-missing-field-initializers "$box/crosshair.c" -lm -o "$box/crosshair"
    ok "hidden and centered weapon IDs, weapon bar, speed offsets, weapon slots, defaults, inheritance, skin bits and scaled crosshairs/marker" "$box/crosshair"

    cat >"$box/aspect.c" <<'C'
#include <assert.h>
#include "ui.h"
typedef float GLfloat;
typedef float mat4_t[16];
uiStatic_t uis;
refcfg_t r_config;
cvar_t *cl_aspect, *cl_aspect_hud, *cl_viewbob, *cl_gunbob;
static cvar_t aspect, stretch, adjust, gunfov, hand, gun, menu_scale;
cvar_t *cl_adjustfov = &adjust, *cl_gunfov = &gunfov, *info_hand = &hand, *cl_gun = &gun;
static cvar_t *ui_scale = &menu_scale;
static struct { mat4_t proj_matrix; } gls;
static struct { float scale; bool scissor; } draw = { .scale = 1 };
static struct { struct { int width, height; float fov_x, fov_y; } fd; } glr;
static clipRect_t scissor;
static float gun_x, gun_y;
void Com_Error(error_type_t code, const char *fmt, ...) { abort(); }
float Cvar_ClampValue(cvar_t *v, float lo, float hi) { return Q_clipf(v->value, lo, hi); }
float R_ClampScale(cvar_t *v) { return 1 / v->value; }
void Menu_Init(menuFrameWork_t *menu) {}
void Hud_Mouse(bool release) {}
bool UI_DoHitTest(void) { return false; }
static void GL_Flush2D(void) {}
static void update_vp_matrix(void) {}
static void q2m_set_scissor_2d(const clipRect_t *rc) { scissor = rc ? *rc : (clipRect_t){0}; }
static void q2m_cmd_set_winding(bool flipped) {}
static void GL_Frustum(GLfloat x, GLfloat y, GLfloat reflect) { gun_x = x; gun_y = y; }
cvar_t *Cvar_FindVar(const char *name) { return NULL; }
void Cvar_SetInteger(cvar_t *v, int value, from_t from) { v->value = v->integer = value; }
void Cvar_SetByVar(cvar_t *v, const char *value, from_t from) { v->string = (char *)value; v->value = atof(value); }
#define BitField_Pop(item) abort()
#define Field_Pop(item) abort()
#define Keybind_Pop(item) abort()
void Cvar_SetValue(cvar_t *v, float value, from_t from) { v->value = value; }
static char readout[16];
char *va(const char *fmt, ...)
{
    static char text[16];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(text, sizeof(text), fmt, ap);
    va_end(ap);
    return text;
}
void UI_DrawChar(int x, int y, int flags, int ch) {}
void UI_DrawString(int x, int y, int flags, const char *text)
{
    if (text && strchr(text, '%'))
        strcpy(readout, text);
}
#define SpinControl_Pop(item) abort()
#define Strings_Pop(item) abort()
C
    sed -n -e '/^static void Pairs_Pop(/,/^}/p' -e '/^static void Toggle_Pop(/,/^}/p' \
      -e '/^static menuSound_t LiveSetting_Change(/,/^}/p' -e '/^static bool HudSetting(/,/^}/p' \
      -e '/^static bool LiveSetting(/,/^}/p' -e '/^void Menu_Pop(/,/^}/p' \
      -e '/^static void Slider_Pop(/,/^}/p' -e '/^static menuSound_t Slider_DoSlide(.*)$/,/^}/p' -e '/^static void Slider_Draw(/,/^}/p' \
      -e '/^static bool CrosshairMenu(/,/^}/p' -e '/^enum { PREVIEW_HEIGHT/p' -e '/^void Menu_Size(/,/^}/p' \
      "$box/clean/src/client/ui/menu.c" >>"$box/aspect.c"
    sed -n '/^begin video/,/^end/p' "$box/clean/src/client/ui/q2pro.menu" |
      awk '/^    (values|pairs|toggle|range) / {n++} END {print "#define VIDEO_ROWS " n}' >>"$box/aspect.c"
    sed -n '/^static void load_proj_matrix(/,/^}/p;/^void GL_Ortho(/,/^}/p' "$repo/q2mtl/q2m_state.c" >>"$box/aspect.c"
    sed -n -e '/^float V_CalcFov(/,/^}/p' -e '/^float V_Aspect(/,/^}/p' -e '/^void V_AdjustFov(/,/^}/p' \
      "$box/clean/src/client/view.c" >>"$box/aspect.c"
    sed -n -e '/^static int ortho_width(/,/^}/p' -e '/^void R_SetClipRect(/,/^}/p' -e '/^static void set_ortho(/,/^}/p' \
      -e '/^void R_SetScale(/,/^}/p' -e '/^int R_Width2D(/,/^}/p' -e '/^void R_SetScale2D(/,/^}/p' \
      "$box/clean/src/refresh/draw.c" >>"$box/aspect.c"
    sed -n -e '/^static void UI_Resize(/,/^}/p' -e '/^bool UI_CursorInRect(/,/^}/p' -e '/^void UI_MouseEvent(/,/^}/p' \
      "$box/clean/src/client/ui/ui.c" >>"$box/aspect.c"
    sed -n '/^static void setup_weaponmodel(/,/^}/p' "$repo/q2mtl/q2m_mesh.c" >>"$box/aspect.c"
    cat >>"$box/aspect.c" <<'C'
static double half(float fov) { return tan(fov * M_PIf / 360); }
static bool near(double a, double b, double tolerance) { return fabs(a - b) <= tolerance; }
static float to_pixels(float x) { return (gls.proj_matrix[0] * x + gls.proj_matrix[12] + 1) * r_config.width / 2; }
static void check_fov(int height)
{
    float x, y;
    double ratio = (double)r_config.width / height;
    double clamped = aspect.value > 0 ? fmin(4, fmax(0.5, aspect.value)) : 0;
    if (clamped)
        ratio *= clamped * r_config.height / r_config.width;
    for (int fov = 1; fov <= 179; fov++) {
        adjust.integer = 1;
        V_AdjustFov(fov, r_config.width, height, &x, &y);
        assert(y == V_CalcFov(fov, 4, 3) && near(half(x) / half(y) / ratio, 1, 1e-3));
        assert(clamped || x == V_CalcFov(y, height, r_config.width));
        adjust.integer = 0;
        V_AdjustFov(fov, r_config.width, height, &x, &y);
        assert(x == fov && near(half(x) / half(y) / ratio, 1, 1e-3));
        assert(clamped || y == V_CalcFov(x, r_config.width, height));
        for (adjust.integer = 0; adjust.integer < 2; adjust.integer++) {
            gunfov.value = fov;
            V_AdjustFov(Q_clip(fov, 30, 160), r_config.width, height, &x, &y);
            glr.fd.width = r_config.width;
            glr.fd.height = height;
            setup_weaponmodel();
            assert(gun_x == x && gun_y == y);
            gunfov.value = 0;
            glr.fd.fov_x = 100;
            glr.fd.fov_y = 70;
            setup_weaponmodel();
            assert(gun_x == 100 && gun_y == 70);
        }
    }
    V_AdjustFov(0, r_config.width, height, &x, &y);
    V_AdjustFov(1000, r_config.width, height, &x, &y);
}
static void check_2d(float scale)
{
    float native = 1 / scale, factor = 1;
    int height = Q_rint(r_config.height * scale), width = Q_rint(r_config.width * scale);
    if (stretch.integer && aspect.value > 0) {
        float clamped = fminf(4, fmaxf(0.5f, aspect.value));
        width = R_Width2D(scale);
        assert(width % 2 == 0 && width >= 320);
        factor = r_config.width / (r_config.height * clamped);
        if (r_config.height * clamped * scale < 320)
            factor = r_config.width * scale / 320;
    }
    assert(R_Width2D(scale) == width);
    R_SetScale2D(scale);
    assert(near(gls.proj_matrix[5], -2.0 / height, 1e-6));
    assert(near(to_pixels(0), 0, 0.01) && near(to_pixels(width), r_config.width, 0.01));
    float left = to_pixels((width - 16) / 2), right = to_pixels((width - 16) / 2 + 16);
    assert(near(left + right, r_config.width, 0.02));
    assert(near((right - left) / (16 * native), factor, 0.004));

    R_SetClipRect(&(clipRect_t){ .left = 8, .top = 8, .right = width - 8, .bottom = height - 8 });
    assert(draw.scissor && scissor.left >= 0 && scissor.right <= r_config.width);
    assert(scissor.left <= to_pixels(8) + 0.01 && scissor.left > to_pixels(8) - 1.01);
    assert(scissor.right >= to_pixels(width - 8) - 0.01 && scissor.right < to_pixels(width - 8) + 1.01);
    assert(scissor.top == (int)(8 * native) && scissor.bottom == (int)((height - 8) * native));
    R_SetClipRect(&(clipRect_t){ .left = 0, .top = 0, .right = width, .bottom = height });
    assert(!scissor.left && scissor.right == r_config.width && scissor.bottom == r_config.height);
    R_SetClipRect(NULL);
    assert(!draw.scissor);

    menu_scale.value = native;
    UI_Resize();
    assert(uis.width == width && uis.height == height);
    vrect_t button = { width - 40, 20, 24, 8 };
    for (int x = 0; x < r_config.width; x++) {
        UI_MouseEvent(x, 24 * native);
        assert(near(to_pixels(uis.mouseCoords[0]), x, 0.5 * r_config.width / width + 0.01));
        assert(near(UI_Mouse(0, 0.5f), (double)x * R_Width2D(0.5f) / r_config.width, 0.51 * R_Width2D(0.5f) / width));
        if (x > to_pixels(button.x) && x < to_pixels(button.x + button.width - 0.51f))
            assert(UI_CursorInRect(&button));
        if (x < to_pixels(button.x - 0.51f) || x > to_pixels(button.x + button.width))
            assert(!UI_CursorInRect(&button));
    }
    R_SetScale(1);
    assert(near(to_pixels(100), 100, 0.01) && draw.scale == 1);
}
static void check_menu(void)
{
    char *values[] = { "0", "1.3333", "1.25" };
    cvar_t sync = {0};
    menuSpinControl_t rows[] = {
        { .generic.type = MTYPE_PAIRS, .cvar = &aspect, .itemvalues = values, .numItems = 3, .curvalue = 1 },
        { .generic.type = MTYPE_TOGGLE, .cvar = &stretch, .curvalue = 1 },
        { .generic.type = MTYPE_TOGGLE, .cvar = &sync, .curvalue = 1 },
    };
    void *items[] = { &rows[0], &rows[1], &rows[2] };
    menuFrameWork_t menu = { .name = "video", .items = items, .nitems = 3 };
    LiveSetting_Change(&rows[0].generic);
    LiveSetting_Change(&rows[1].generic);
    assert(aspect.value == 1.3333f && stretch.integer == 1 && !sync.integer);
    Menu_Pop(&menu);
    assert(aspect.value == 1.3333f && stretch.integer == 1 && sync.integer == 1);
    Cvar_SetByVar(&aspect, "1.6", FROM_CONSOLE);
    Cvar_SetInteger(&stretch, 0, FROM_CONSOLE);
    Menu_Pop(&menu);
    assert(aspect.value == 1.6f && !stretch.integer);

    cvar_t view_bob = {0}, gun_bob = {0};
    cl_viewbob = &view_bob;
    cl_gunbob = &gun_bob;
    static char *names[] = { "video", "video", "gunmodel" };
    for (int i = 0; i < 3; i++) {
        cvar_t *var = i ? &gun_bob : &view_bob;
        menuSpinControl_t row = { .generic.type = MTYPE_TOGGLE, .cvar = var, .curvalue = 1 };
        void *item = &row;
        menuFrameWork_t bob_menu = { .name = names[i], .items = &item, .nitems = 1 };
        assert(LiveSetting(&row.generic));
        LiveSetting_Change(&row.generic);
        assert(var->integer == 1);
        Cvar_SetInteger(var, 0, FROM_CONSOLE);
        Menu_Pop(&bob_menu);
        assert(!var->integer);
    }

    cvar_t reticle = { .value = 1 };
    menuSlider_t slider = { .generic.type = MTYPE_SLIDER, .cvar = &reticle, .minvalue = 0.1f, .maxvalue = 2.5f, .step = 0.05f };
    void *item = &slider;
    menuFrameWork_t reticle_menu = { .name = "crosshair", .items = &item, .nitems = 1 };
    slider.generic.parent = &reticle_menu;
    slider.generic.change = LiveSetting_Change;
    slider.curvalue = 1;
    Slider_DoSlide(&slider, 1);
    assert(near(reticle.value, 1.05, 1e-6));
    reticle.value = 3.5f;
    Menu_Pop(&reticle_menu);
    assert(reticle.value == 3.5f);
    Slider_Draw(&slider);
    assert(!strcmp(readout, "350%") && slider.curvalue == 2.5f);
    Slider_DoSlide(&slider, -1);
    assert(near(reticle.value, 2.45, 1e-6));
    Slider_Draw(&slider);
    assert(!strcmp(readout, "245%"));
    reticle_menu.name = "gunmodel";
    readout[0] = 0;
    Slider_Draw(&slider);
    assert(!readout[0]);
}
static void check_video_fit(void)
{
    static const int modes[][3] = { {320, 240, 1}, {640, 480, 1}, {1920, 1080, 2}, {3840, 2160, 4} };
    menuCommon_t rows[VIDEO_ROWS];
    void *items[VIDEO_ROWS];
    for (int i = 0; i < VIDEO_ROWS; i++) {
        rows[i] = (menuCommon_t){ .type = MTYPE_TOGGLE };
        items[i] = &rows[i];
    }
    menuFrameWork_t menu = { .name = "video", .items = items, .nitems = VIDEO_ROWS, .banner = 1, .banner_rc = { .width = 275, .height = 32 } };
    for (int i = 0; i < q_countof(modes); i++) {
        uis.width = modes[i][0] / modes[i][2];
        uis.height = modes[i][1] / modes[i][2];
        Menu_Size(&menu);
        assert(menu.banner_rc.y >= 0 && rows[0].y >= menu.banner_rc.y + menu.banner_rc.height);
        for (int j = 1; j < VIDEO_ROWS; j++)
            assert(rows[j].y >= rows[j - 1].y + CONCHAR_HEIGHT);
        assert(rows[VIDEO_ROWS - 1].y + CONCHAR_HEIGHT <= uis.height);
    }
}
int main(void)
{
    static const int modes[][2] = { {3840, 2160}, {3456, 2234}, {2560, 1440}, {1920, 1200}, {1280, 960} };
    static const float aspects[] = { 0, -1, NAN, 0.01f, 0.5f, 1.25f, 1.3333f, 1.5f, 1.6f, 1.7778f, 2.3333f, 4, 99, INFINITY };
    r_config.width = 640;
    r_config.height = 480;
    assert(R_Width2D(1) == 640);
    cl_aspect = &aspect;
    cl_aspect_hud = &stretch;
    for (int i = 0; i < q_countof(modes); i++) {
        r_config.width = modes[i][0];
        r_config.height = modes[i][1];
        for (int j = 0; j < q_countof(aspects); j++) {
            aspect.value = aspects[j];
            check_fov(r_config.height);
            check_fov(r_config.height - 32);
            for (stretch.integer = 0; stretch.integer < 2; stretch.integer++) {
                GL_Ortho(0, r_config.width, r_config.height, 0, -1, 1);
                draw.scale = 1;
                check_2d(1);
                check_2d(0.5f);
                if (r_config.width >= 2560)
                    check_2d(0.25f);
            }
        }
    }

    r_config.width = 3840;
    r_config.height = 2160;
    menu_scale.value = 4;
    aspect.value = 1.3333f;
    stretch.integer = 0;
    UI_Resize();
    UI_MouseEvent(2880, 1080);
    assert(uis.width == 960 && uis.mouseCoords[0] == 720 && uis.mouseCoords[1] == 270);
    stretch.integer = 1;
    UI_Resize();
    assert(uis.width == 720 && uis.mouseCoords[0] == 540 && uis.mouseCoords[1] == 270);
    aspect.value = 1.25f;
    UI_Resize();
    assert(uis.width == 676 && uis.mouseCoords[0] == 507);
    check_menu();
    check_video_fit();
}
C
    aspect_test() {
      cc -std=c11 -ffp-contract=off -DUSE_METAL=1 -DUSE_LITTLE_ENDIAN=1 -DUSE_CLIENT=1 -DUSE_UI=1 -I"$box/clean/inc" \
        -I"$box/clean/src/client/ui" "$1" -lm -o "${1:r}" || return 2
      "${1:r}"
    }
    ok "aspect FOV, viewmodel parity, HUD width, scissor, mouse mapping, live toggles, menu close and Video Setup fit" aspect_test "$box/aspect.c"
    aspect_catches() {
      sed "$2" "$box/aspect.c" >"$box/aspect-mutant.c"
      ! cmp -s "$box/aspect.c" "$box/aspect-mutant.c" || return 1
      local rc=0
      aspect_test "$box/aspect-mutant.c" || rc=$?
      (( rc == 134 ))
    }
    ok "aspect test rejects a native-only 3D view" aspect_catches view 's/float w = aspect ? .* : width;/float w = width;/'
    ok "aspect test rejects unguarded FOV input" aspect_catches guard '/fov = Q_clipf(fov, 1, 179);/d'
    ok "aspect test rejects an unclamped ratio" aspect_catches clamp 's/Q_clipf(cl_aspect->value, 0.5f, 4.0f)/cl_aspect->value/'
    ok "aspect test rejects a native-only weapon model" aspect_catches gun 's/V_AdjustFov(Cvar_ClampValue(cl_gunfov, 30, 160).*/{ fov_x = Cvar_ClampValue(cl_gunfov, 30, 160); fov_y = V_CalcFov(fov_x, glr.fd.width, glr.fd.height); }/'
    ok "aspect test rejects an unstretched HUD" aspect_catches hud 's/if (!aspect || !cl_aspect_hud->integer)/if (1)/'
    ok "aspect test rejects an off-center odd HUD width" aspect_catches odd 's/aspect \* scale \* 0.5f) \* 2/aspect * scale)/'
    ok "aspect test rejects an unscaled scissor" aspect_catches scissor 's/rc.left = clip->left .*/rc.left = clip->left * scale;/'
    ok "aspect test rejects native menu mouse coordinates" aspect_catches mouse 's/Q_rint((float)x \* uis.width .*/Q_rint(x * uis.scale);/'
    ok "aspect test rejects a menu close that restores stale values" aspect_catches menu 's/HudSetting(menu, item) || LiveSetting(item)/HudSetting(menu, item)/'
    ok "aspect test rejects a menu close that restores stale bob settings" aspect_catches bob 's/ || var == cl_viewbob || var == cl_gunbob//'
    ok "aspect test rejects a crosshair menu close that restores stale values" aspect_catches reticle 's/if (CrosshairMenu(menu) || HudSetting/if (HudSetting/'
    ok "aspect test rejects a stale cursor after a live toggle" aspect_catches cursor '/uis.mouseCoords\[0\] \* uis.width/d'

    cat >"$box/bob.c" <<'C'
#include <assert.h>
#include "client.h"
client_state_t cl;
client_static_t cls;
static cvar_t viewbob, gunbob, kick, gun, hand, gunfov, gunalpha, gunxyz[3], predict, local;
cvar_t *cl_viewbob = &viewbob, *cl_gunbob = &gunbob, *cl_kickangles = &kick, *cl_gun = &gun, *info_hand = &hand;
cvar_t *cl_gunfov = &gunfov, *cl_gunalpha = &gunalpha, *cl_predict = &predict, *info_fov = &local, *info_uf = &local, *sv_paused = &local;
cvar_t *cl_gun_x = &gunxyz[0], *cl_gun_y = &gunxyz[1], *cl_gun_z = &gunxyz[2];
vec3_t listener_origin, listener_forward, listener_right, listener_up;
qhandle_t gun_model;
int gun_frame;
static entity_t view[64];
static int entities;
void V_AddEntity(const entity_t *ent) { assert(entities < 64); view[entities++] = *ent; }
float Cvar_ClampValue(cvar_t *v, float lo, float hi) { return Q_clipf(v->value, lo, hi); }
int Key_IsDown(int key) { return 0; }
void CL_Heatbeam(const vec3_t start, const vec3_t forward) {}
void CL_MonsterPlasma_Shell(const vec3_t origin) {}
void Com_Error(error_type_t code, const char *fmt, ...) { abort(); }
void Com_LPrintf(print_type_t type, const char *fmt, ...) {}
uint32_t Com_SlowRand(void) { return 0; }
void vectoangles2(const vec3_t value, vec3_t angles) { VectorClear(angles); }
static centity_t *get_player_entity(void) { return NULL; }
static float lerp_entity_alpha(const centity_t *ent) { return 1; }
static int shell_effect_hack(const centity_t *ent) { return 0; }
C
    sed -n '/^float V_CalcFov(/,/^}/p' "$box/clean/src/client/view.c" >>"$box/bob.c"
    sed -n -e '/^static void CL_AddViewWeapon(/,/^}/p' -e '/^static void CL_SetupFirstPersonView(/,/^}/p' \
      -e '/^static inline float lerp_client_fov(/,/^}/p' -e '/^static inline void lerp_values(/,/^}/p' \
      -e '/^static void get_view_offset(/,/^}/p' -e '/^void CL_CalcViewValues(/,/^}/p' \
      "$box/clean/src/client/entities.c" >>"$box/bob.c"
    print -r -- 'static qhandle_t cl_mod_grapple_cable = 77, cl_mod_lightning = 78, cl_mod_heatbeam = 79, cl_mod_monster_heatbeam = 80;' >>"$box/bob.c"
    sed -n -e '/^#define MAX_BEAMS/p' -e '/^typedef struct {/{:a;N;/\n}/!ba;/} beam_t;/p;}' -e '/^static beam_t   cl_playerbeams/p' \
      -e '/^static void CL_AddPlayerBeams(/,/^}/p' "$box/clean/src/client/tent.c" >>"$box/bob.c"
    cat >>"$box/bob.c" <<'C'
#if USE_FPS
#define OLD cl.oldkeyframe.ps
#define NEW cl.keyframe.ps
#else
#define OLD cl.oldframe.ps
#define NEW cl.frame.ps
#endif
static void set_lerp(float lerp)
{
    cl.lerpfrac = lerp;
#if USE_FPS
    cl.keylerpfrac = lerp;
#endif
}
static bool near(float a, float b) { return fabsf(a - b) < 0.001f; }
static void state(player_state_t *ps, int type, int flags, float x, float y, float z)
{
    ps->pmove.pm_type = type;
    ps->pmove.pm_flags = flags;
    VectorSet(ps->viewoffset, x, y, z);
}
static void expect(float lerp, float x, float y, float z)
{
    set_lerp(lerp);
    CL_CalcViewValues();
    assert(near(cl.refdef.vieworg[0], x) && near(cl.refdef.vieworg[1], y) && near(cl.refdef.vieworg[2], z));
    assert(VectorCompare(cl.refdef.vieworg, listener_origin));
}
static void both(int type, int flags, float x, float y, float z, float want)
{
    state(&OLD, type, flags, x, y, z);
    state(&NEW, type, flags, x, y, z);
    expect(0.5f, x, y, want);
}
static void check_view(void)
{
    for (float bob = 0; bob <= 6; bob += 0.25f) {
        viewbob.integer = 0;
        both(PM_NORMAL, 0, 0, 0, 22 + bob, 22);
        both(PM_NORMAL, PMF_DUCKED, 0, 0, -2 + bob, -2);
        state(&OLD, PM_NORMAL, 0, 0, 0, 22 + bob);
        state(&NEW, PM_NORMAL, PMF_DUCKED, 0, 0, 4 - bob);
        for (float lerp = 0; lerp <= 1; lerp += 0.125f)
            expect(lerp, 0, 0, 22 - 24 * lerp);
        state(&OLD, PM_NORMAL, PMF_DUCKED, 0, 0, -2 + bob);
        state(&NEW, PM_NORMAL, 0, 0, 0, 28 - bob);
        for (float lerp = 0; lerp <= 1; lerp += 0.125f)
            expect(lerp, 0, 0, -2 + 24 * lerp);
        for (int type = PM_SPECTATOR; type <= PM_FREEZE; type++) {
            both(type, 0, 0, 0, 22 + bob, 22 + bob);
            both(type, PMF_DUCKED, 0, 0, -2 + bob, -2 + bob);
        }
        viewbob.integer = 1;
        both(PM_NORMAL, 0, 0, 0, 22 + bob, 22 + bob);
        both(PM_NORMAL, PMF_DUCKED, 0, 0, -2 + bob, -2 + bob);
    }
    viewbob.integer = 0;
    both(PM_NORMAL, 0, 2, -1, 25, 22);
    both(PM_NORMAL, 0, 0, 0, 30, 24);
    both(PM_NORMAL, PMF_DUCKED, 0, 0, 7, 1);
    for (float z = -22; z <= 22; z += 0.25f)
        both(PM_NORMAL, 0, 0, 0, z, z);
    static const float custom[][3] = { {0, 0, 30.25f}, {0, 0, 31}, {0, 0, 46}, {0, 0, -31}, {-20, 0, 25}, {0, 15, 25} };
    for (int i = 0; i < q_countof(custom); i++)
        both(PM_NORMAL, 0, custom[i][0], custom[i][1], custom[i][2], custom[i][2]);
    both(PM_NORMAL, PMF_DUCKED, 0, 0, 22, 22);
    both(PM_NORMAL, PMF_DUCKED, 0, 0, 8, 8);
    state(&OLD, PM_NORMAL, 0, 0, 0, 26);
    state(&NEW, PM_DEAD, 0, 0, 0, 24);
    expect(0, 0, 0, 22);
    expect(0.5f, 0, 0, 23);
    expect(1, 0, 0, 24);
}
static void check_kick(void)
{
    both(PM_NORMAL, 0, 0, 0, 22, 22);
    VectorSet(OLD.kick_angles, -4, 1, 2);
    VectorSet(NEW.kick_angles, -8, 3, 6);
    for (kick.integer = 1; kick.integer >= 0; kick.integer--) {
        viewbob.integer = gunbob.integer = 0;
        CL_CalcViewValues();
        CL_SetupFirstPersonView();
        assert(near(cl.refdef.viewangles[0], kick.integer * -6));
        assert(near(cl.refdef.viewangles[1], kick.integer * 2) && near(cl.refdef.viewangles[2], kick.integer * 4));
    }
    VectorClear(OLD.kick_angles);
    VectorClear(NEW.kick_angles);
}
static void check_gun(void)
{
    vec3_t start[2], origin[2];
    both(PM_NORMAL, 0, 0, 0, 22, 22);
    cl.model_draw[1] = 5;
    NEW.gunindex = 1;
    OLD.gunframe = 8;
    NEW.gunframe = 9;
    VectorSet(OLD.gunangles, 2, 4, -6);
    VectorSet(NEW.gunangles, 4, 8, -2);
    VectorSet(OLD.gunoffset, 1, 2, 3);
    VectorSet(NEW.gunoffset, 3, 6, 9);
    gunxyz[0].value = 1.5f;
    gunxyz[1].value = -2;
    gunxyz[2].value = 4;
    cl_playerbeams[0] = (beam_t){ .entity = 1, .model = 9, .endtime = 100, .end = { 512, 0, 22 } };
    for (gunbob.integer = 0; gunbob.integer < 2; gunbob.integer++) {
        int on = gunbob.integer;
        entities = 0;
        CL_AddViewWeapon();
        assert(entities == 1 && view[0].model == 5);
        assert(near(view[0].angles[0], on * 3) && near(view[0].angles[1], on * 6) && near(view[0].angles[2], on * -4));
        assert(near(view[0].origin[0], -2 + on * 2) && near(view[0].origin[1], -1.5f + on * 4));
        assert(near(view[0].origin[2], 26 + on * 6));
        assert(view[0].frame == 9 && view[0].oldframe == 8 && near(view[0].backlerp, 0.5f));
        VectorCopy(view[0].origin, origin[on]);
        CL_AddPlayerBeams();
        VectorCopy(cl_playerbeams[0].start, start[on]);
        assert(near(start[on][0], on * 2) && near(start[on][1], on * 4) && near(start[on][2], 22 + on * 6));
    }
    for (int i = 0; i < 3; i++)
        assert(near(start[1][i] - start[0][i], origin[1][i] - origin[0][i]));
}
int main(int argc, char **argv)
{
    cl.frame.valid = true;
    cls.demo.playback = true;
    cls.demo.compat = true;
    kick.integer = gun.integer = 1;
    gunalpha.value = 1;
    cl.frame.ps.fov = cl.oldframe.ps.fov = OLD.fov = NEW.fov = 90;
    if (!strcmp(argv[1], "view"))
        check_view();
    else if (!strcmp(argv[1], "gun"))
        check_gun();
    else
        check_kick();
}
C
    bob_test() {
      local fps
      for fps in 0 1; do
        cc -std=gnu11 -O1 -DUSE_FPS=$fps -DUSE_METAL=1 -DUSE_LITTLE_ENDIAN=1 -DUSE_CLIENT=1 -DUSE_UI=1 \
          -I"$box/clean/inc" -I"$box/clean/src/client" "$1" "$box/clean/src/shared/shared.c" -lm -o "${1:r}" || return 2
        "${1:r}" "$2" || return $?
      done
    }
    bob_catches() {
      sed "$3" "$box/bob.c" >"$box/bob-mutant.c"
      ! cmp -s "$box/bob.c" "$box/bob-mutant.c" || return 1
      local rc=0
      bob_test "$box/bob-mutant.c" "$2" || rc=$?
      (( rc == 134 ))
    }
    ok "cl_viewbob 0 keeps a steady eye height, crouch lerp, special states and mod offsets" bob_test "$box/bob.c" view
    ok "cl_gunbob 0 removes sway but keeps gun offsets, frames and beam alignment" bob_test "$box/bob.c" gun
    ok "kick angles stay server-controlled with both bob settings off" bob_test "$box/bob.c" kick
    ok "bob test rejects ignored cl_viewbob" bob_catches view view 's/if (cl_viewbob->integer || /if (1 || /'
    ok "bob test rejects flattened dead and spectator views" bob_catches state view 's/ || ps->pmove.pm_type != PM_NORMAL//'
    ok "bob test rejects one eye height for both stances" bob_catches duck view 's/ps->pmove.pm_flags & PMF_DUCKED ? -2.0f : 22.0f/22.0f/'
    ok "bob test rejects clamping custom eye heights" bob_catches height view 's/ || offset\[2\] > 30//'
    ok "bob test rejects clamping a standing eye height while ducked" bob_catches stance view 's/if (bob <= max_bob + max_kick)/if (1)/'
    ok "bob test rejects clamping off-center mod views" bob_catches center view 's/fabsf(offset\[[01]\]) > 14/0/g'
    ok "bob test rejects ignored cl_gunbob" bob_catches sway gun 's/if (cl_gunbob->integer)/if (1)/'
    ok "bob test rejects misaligned player beams" bob_catches beam gun '/^static void CL_AddPlayerBeams(/,/^}/s/if (cl_gunbob->integer)/if (1)/'
    ok "bob test rejects kick angles tied to cl_viewbob" bob_catches kick kick 's/if (cl_kickangles->integer)/if (cl_kickangles->integer \&\& cl_viewbob->integer)/'
    ok "bob settings default to off and are archived, and cl_kickangles stays a cheat" eval '
      grep -qF "cl_viewbob = Cvar_Get(\"cl_viewbob\", \"0\", CVAR_ARCHIVE);" "$box/clean/src/client/main.c" &&
      grep -qF "cl_gunbob = Cvar_Get(\"cl_gunbob\", \"0\", CVAR_ARCHIVE);" "$box/clean/src/client/main.c" &&
      grep -qF "cl_kickangles = Cvar_Get(\"cl_kickangles\", \"1\", CVAR_CHEAT);" "$box/clean/src/client/main.c"'
    ok "bob rows follow stretch hud in Video Setup, and Weapon Model Setup resets weapon bob to off" eval '
      menu="$box/clean/src/client/ui/q2pro.menu"
      [[ "$(sed -n "/^begin video/,/^end/p" "$menu" | grep -A2 "cl_aspect_hud$" | tail -n 2)" == \
        $'\''    toggle "view bob" cl_viewbob\n    toggle "weapon bob" cl_gunbob'\'' ]] &&
      [[ "$(grep -c "cl_viewbob" "$menu")" == 1 ]] &&
      sed -n "/^begin gunmodel/,/^end/p" "$menu" | grep -qF "toggle \"weapon bob\" cl_gunbob" &&
      grep "reset weapon position" "$menu" | grep -qF "set cl_gunbob 0;"'

    cat >"$box/input.c" <<'C'
#include <assert.h>
#include <math.h>
#include <stdbool.h>
#include <string.h>

typedef struct cvar_s {
    int integer;
    float value;
    void (*changed)(struct cvar_s *);
} cvar_t;

enum { ACT_MINIMIZED, ACT_RESTORED, ACT_ACTIVATED };
enum { KEY_MENU = 1, KEY_CONSOLE = 2 };
enum { QVF_FULLSCREEN = 1 };
enum { ca_disconnected, ca_active };
enum { PM_NORMAL, PM_FREEZE };
enum { K_SHIFT = 1 };
enum { PITCH, YAW };

static struct {
    int active;
    int key_dest;
    int state;
    struct { bool playback; } demo;
} cls;
static struct { unsigned flags; } r_config;
static struct {
    struct { struct { struct { int pm_type; } pmove; } ps; } frame;
    float fov_x, fov_y;
    float mousemove[2];
    float viewangles[2];
} cl;

static cvar_t sv_paused_var, in_enable_var, in_grab_var, zero_var, sens_var = { .value = 1.0f };
static cvar_t *sv_paused = &sv_paused_var;
static cvar_t *m_filter = &zero_var, *m_accel = &zero_var, *m_autosens = &zero_var;
static cvar_t *sensitivity = &sens_var, *lookstrafe = &zero_var, *freelook = &sens_var;
static cvar_t *m_side = &sens_var, *m_yaw = &sens_var, *m_pitch = &sens_var, *m_forward = &sens_var;
static float autosens_x, autosens_y;
static struct { int state; } in_strafe;
static bool in_mlooking;

static bool init_result = true;
static int init_calls, shutdown_calls, grab_calls, warp_calls, motion_calls;
static bool last_grab;
static int last_warp_x, last_warp_y;

static bool fake_init_mouse(void) { init_calls++; return init_result; }
static void fake_shutdown_mouse(void) { shutdown_calls++; }
static void fake_grab_mouse(bool grab) { grab_calls++; last_grab = grab; }
static void fake_warp_mouse(int x, int y) { warp_calls++; last_warp_x = x; last_warp_y = y; }
static bool fake_get_mouse_motion(int *dx, int *dy) { motion_calls++; *dx = 4; *dy = -2; return true; }

typedef struct {
    bool (*init_mouse)(void);
    void (*shutdown_mouse)(void);
    void (*grab_mouse)(bool grab);
    void (*warp_mouse)(int x, int y);
    bool (*get_mouse_motion)(int *dx, int *dy);
} vid_driver_t;

static const vid_driver_t fake_vid = {
    .init_mouse = fake_init_mouse,
    .shutdown_mouse = fake_shutdown_mouse,
    .grab_mouse = fake_grab_mouse,
    .warp_mouse = fake_warp_mouse,
    .get_mouse_motion = fake_get_mouse_motion,
};
static const vid_driver_t *vid = &fake_vid;

static bool Key_IsDown(int key) { (void)key; return false; }
static void Com_Printf(const char *fmt, ...) { (void)fmt; }
static float Cvar_ClampValue(cvar_t *v, float lo, float hi) { return fminf(hi, fmaxf(lo, v->value)); }

static cvar_t *Cvar_Get(const char *name, const char *val, int flags)
{
    (void)val;
    (void)flags;
    if (!strcmp(name, "in_enable"))
        return &in_enable_var;
    if (!strcmp(name, "in_grab"))
        return &in_grab_var;
    assert(!"unexpected Cvar_Get");
    return NULL;
}

static void Cvar_Set(const char *name, const char *val)
{
    assert(!strcmp(name, "in_enable"));
    in_enable_var.integer = val[0] - '0';
    if (in_enable_var.changed)
        in_enable_var.changed(&in_enable_var);
}

void IN_Init(void);
void IN_Shutdown(void);
C
    sed -n \
      -e '1,/^static in_state_t/ { /^typedef struct {$/,/^} in_state_t;/p; }' \
      -e '/^static in_state_t/,/^void IN_Init(void)/ { /^void IN_Init(void)/!p; }' \
      -e '/^void IN_Init(void)/,/^}/p' \
      -e '/^static void CL_MouseMove(void)/,/^}/p' \
      "$box/clean/src/client/input.c" >>"$box/input.c"
    cat >>"$box/input.c" <<'C'
int main(void)
{
    cls.active = ACT_ACTIVATED;
    cls.state = ca_active;
    in_grab_var.integer = 1;

    IN_Activate();
    IN_WarpMouse(10, 20);
    CL_MouseMove();
    IN_Shutdown();
    assert(!init_calls && !shutdown_calls && !grab_calls && !warp_calls && !motion_calls);

    in_enable_var.integer = 0;
    IN_Init();
    assert(!init_calls && !grab_calls && !in_grab);
    IN_Activate();
    r_config.flags = QVF_FULLSCREEN;
    IN_Activate();
    r_config.flags = 0;
    IN_WarpMouse(12, 34);
    CL_MouseMove();
    IN_Shutdown();
    assert(!init_calls && !shutdown_calls && !grab_calls && !warp_calls && !motion_calls);

    in_enable_var.integer = 1;
    init_result = false;
    IN_Init();
    assert(init_calls == 1 && in_enable_var.integer == 0 && !grab_calls);
    IN_Activate();
    IN_WarpMouse(1, 2);
    CL_MouseMove();
    IN_Frame();
    assert(init_calls == 1 && !shutdown_calls && !grab_calls && !warp_calls && !motion_calls);

    init_result = true;
    Cvar_Set("in_enable", "1");
    IN_Frame();
    assert(init_calls == 2 && !shutdown_calls && grab_calls == 1 && last_grab);
    IN_WarpMouse(55, 66);
    assert(warp_calls == 1 && last_warp_x == 55 && last_warp_y == 66);
    CL_MouseMove();
    assert(motion_calls == 1);

    Cvar_Set("in_enable", "0");
    IN_Frame();
    assert(shutdown_calls == 1 && !in_grab->changed);
    IN_Activate();
    IN_WarpMouse(77, 88);
    CL_MouseMove();
    IN_Shutdown();
    assert(shutdown_calls == 1 && grab_calls == 1 && warp_calls == 1 && motion_calls == 1);
    return 0;
}
C
    cc -std=c11 -Wall -Wextra -Werror -Wno-unused-parameter "$box/input.c" -lm -o "$box/input"
    ok "IN_Activate and sibling input entry points stay guarded when in_enable is 0" "$box/input"

    for preset in default starter; do
      Q2M_WORK="$box/work" Q2M_HOME="$box/work/home" zsh "$repo/scripts/q2-metal.zsh" apply-defaults "$preset"
      ok "$preset avoids cheat-protected cvars" python3 - "$box/clean/src" "$repo/q2mtl" "$box/work/home/baseq2/config.cfg" <<'PY'
import pathlib, re, sys
src, metal, cfg = map(pathlib.Path, sys.argv[1:])
settings = set(re.findall(r'^seta (\w+)', cfg.read_text(), re.M))
for root in (src / "client", src / "common", src / "game", src / "server", metal):
    for file in root.rglob("*.c"):
        cheats = set(re.findall(r'(?:Cvar_Get|gi\.cvar)\("([^"]+)"[^;]*?CVAR_CHEAT', file.read_text(errors="replace")))
        assert not settings & cheats, settings & cheats
PY
    done

    video="$box/clean/src/unix/video"
    ok "macOS video stops SDL text input" grep -Fq 'SDL_StopTextInput();' "$video/mac_keys.m"
    ok "macOS disables the accent picker" grep -Eq '"ApplePressAndHoldEnabled" *: *@NO' "$video/mac_keys.m"
    ok "SDL input uses physical digits and console key" python3 - "$video" <<'PY'
import pathlib, re, sys

video = pathlib.Path(sys.argv[1])
handler = (video / "sdl.c").read_text().split("static void key_event(", 1)[1].split("\n}", 1)[0]
assert "event->keysym.scancode" in handler and "keysym.sym" not in handler
mapping = dict(re.findall(r"^\[SDL_SCANCODE_(\w+)\] = '(.)',", (video / "keytables/sdl.h").read_text(), re.M))
for digit in "1234567890":
    assert mapping[digit] == digit
assert mapping["GRAVE"] == "`"
PY

    sdl="${Q2M_WORK:-$repo/work/q2-metal}/sdl2"
    if [[ -f "$sdl/lib/libSDL2.a" ]]; then
      sed -n '/^static const byte scantokey\[\]/,/^static void mouse_button_event/{ /^static void mouse_button_event/!p; }' "$video/sdl.c" > "$box/keys.c"
      cat >> "$box/keys.c" <<'C'
static unsigned received;
void Key_Event2(unsigned key, bool down, unsigned time)
{
    received = down && time == 42 ? key : 0;
}

int main(void)
{
    SDL_KeyboardEvent event = { .state = SDL_PRESSED, .timestamp = 42 };
    const unsigned czech[] = { '+', U'ě', U'š', U'č', U'ř', U'ž', U'ý', U'á', U'í', U'é' };
    for (unsigned i = 0; i < 10; ++i) {
        event.keysym.scancode = SDL_SCANCODE_1 + i;
        event.keysym.sym = czech[i];
        for (int shift = 0; shift <= 1; ++shift) {
            received = 0;
            event.keysym.mod = shift ? KMOD_SHIFT : KMOD_NONE;
            key_event(&event);
            if (received != (unsigned)"1234567890"[i]) return 1;
        }
    }
    event.keysym.scancode = SDL_SCANCODE_GRAVE;
    key_event(&event);
    return received != '`';
}
C
      cc -std=c11 -Wall -Wextra -Werror -I"$sdl/include/SDL2" -I"$box/clean/inc" -I"$video" \
        -include SDL.h -include shared/shared.h -include client/keys.h -DCom_DPrintf=printf -DUSE_LITTLE_ENDIAN=1 \
        "$box/keys.c" -o "$box/keys"
      ok "Q2PRO key_event ignores Czech symbols with and without Shift" "$box/keys"

      print "Ran compiled Q2PRO key_event checks"
      if [[ "$(uname -s)" == Darwin ]]; then
        cat "$video/mac_keys.m" - > "$box/keyboard.m" <<'OBJC'
@interface TestApp : NSObject
@property(nonatomic, strong) NSWindow *keyWindow;
@property(nonatomic, strong) NSWindow *modalWindow;
@end
@implementation TestApp
@end

static BOOL forwarded;
static void record_event(id receiver, SEL selector, NSEvent *event)
{
    forwarded = receiver && selector == @selector(sendEvent:) && event;
}

static BOOL dispatch_key(TestApp *app, NSEventType type, unichar key, NSEventModifierFlags flags)
{
    NSString *chars = [NSString stringWithCharacters:&key length:1];
    NSEvent *event = [NSEvent keyEventWithType:type location:NSZeroPoint modifierFlags:flags
                                     timestamp:0 windowNumber:0 context:nil characters:chars
                   charactersIgnoringModifiers:chars isARepeat:NO keyCode:0];
    forwarded = NO;
    mac_send_event(app, @selector(sendEvent:), event);
    return forwarded;
}

int main(void)
{
    @autoreleasepool {
        SDL_SetHint(SDL_HINT_MAC_BACKGROUND_APP, "1");
        for (int i = 0; i < 2; i++) {
            if (i) SDL_QuitSubSystem(SDL_INIT_VIDEO);
            if (mac_init_video() < 0) return 1;
            NSNumber *hold = [NSUserDefaults.standardUserDefaults objectForKey:@"ApplePressAndHoldEnabled"];
            if (![hold isEqual:@NO] || SDL_EventState(SDL_TEXTINPUT, SDL_QUERY) != SDL_DISABLE ||
                SDL_EventState(SDL_TEXTEDITING, SDL_QUERY) != SDL_DISABLE) return 2;
        }
        SDL_Window *window = SDL_CreateWindow("test", 0, 0, 64, 64, SDL_WINDOW_HIDDEN);
        if (!window) return 3;
        mac_keys_window(window);
        TestApp *app = [TestApp new];
        app.keyWindow = game_window;
        if (!app.keyWindow || !send_event) return 4;
        void (*original)(id, SEL, NSEvent *) = send_event;
        send_event = record_event;
        if (dispatch_key(app, NSEventTypeKeyDown, 'a', 0) ||
            dispatch_key(app, NSEventTypeKeyUp, 'a', 0) ||
            dispatch_key(app, NSEventTypeKeyDown, NSF7FunctionKey, 0) ||
            dispatch_key(app, NSEventTypeKeyDown, NSF6FunctionKey, NSEventModifierFlagShift) ||
            !dispatch_key(app, NSEventTypeKeyDown, 'm', NSEventModifierFlagCommand)) return 5;
        for (unichar key = NSF7FunctionKey; key <= NSF12FunctionKey; key++)
            if (!dispatch_key(app, NSEventTypeKeyDown, key, NSEventModifierFlagShift)) return 6;
        mac_keys_window(NULL);
        if (!dispatch_key(app, NSEventTypeKeyDown, 'a', 0)) return 7;
        send_event = original;
        SDL_DestroyWindow(window);
        SDL_Quit();
        return 0;
    }
}
OBJC
        flags=$(PKG_CONFIG_LIBDIR="$sdl/lib/pkgconfig" pkg-config --static --cflags --libs sdl2)
        clang -Wall -Wextra -Werror -fobjc-arc "$box/keyboard.m" ${=flags} -o "$box/keyboard"
        ok "Cocoa restart disables text input and PressAndHold and filters gameplay keys" env SDL_VIDEODRIVER=cocoa "$box/keyboard"
        print "Ran Cocoa restart and keyboard dispatch checks"
      fi
    fi

    sed -n "/^begin startserver$/,/^end$/p" "$box/clean/src/client/ui/q2pro.menu" >"$box/startserver"
    ok "Start Server offers 0..8 bots at the pin" grep -F '"bots" bot_count 0 1 2 3 4 5 6 7 8' "$box/startserver"
    cat >"$box/start.c" <<'C'
#include <assert.h>
#include <dirent.h>
#include <strings.h>
#include <sys/stat.h>
#include "ui.h"
#include "common/files.h"
#define BASEGAME "baseq2"
#define Q_strcasecmp strcasecmp
#define Q_snprintf(buf, size, ...) ((size_t)snprintf(buf, size, __VA_ARGS__))
#define Z_TagMalloc(n, tag) malloc(n)
#define Z_TagCopyString(s, tag) strdup(s)
#define Z_Realloc realloc
#define Z_Free free
void FS_FreeList(void **list)
{
    for (int i = 0; list && list[i]; i++)
        free(list[i]);
    free(list);
}
C
    sed -n '/^bool COM_IsPath(/,/^}/p' "$box/clean/src/shared/shared.c" >>"$box/start.c"
    sed -n '/^static int ModCompare(/,/^void UI_StartServer_f(/ { /^void UI_StartServer_f(/!p; }' \
        "$box/clean/src/client/ui/menu.c" >>"$box/start.c"
    cat >>"$box/start.c" <<'C'
#define Cvar_Get(name, value, flags) (flags)
int main(void)
{
    int cl_hit_markers = 0;
C
    sed -n '/cl_hit_markers = Cvar_Get(/p' "$box/clean/src/client/tent.c" >>"$box/start.c"
    cat >>"$box/start.c" <<'C'
    assert(cl_hit_markers == (CVAR_ARCHIVE | CVAR_USERINFO));
    const char *roots[] = { "home", "lib", "data" };
    menuSpinControl_t s = {0};
    StartMods(&s, roots, 3);
    assert(s.numItems == 1 && !strcmp(s.itemnames[0], BASEGAME));
    const char *dirs[] = { "home/3zb2", "home/xatrix", "lib/ctf", "lib/3zb2",
                           "data/rogue", "data/baseq2", "data/bad;cmd", "data/noexec" };
    for (int i = 0; i < q_countof(dirs); i++) {
        char path[MAX_OSPATH];
        assert(!mkdir(dirs[i], 0700));
        snprintf(path, sizeof(path), "%s/game" CPUSTRING LIBSUFFIX, dirs[i]);
        FILE *file = fopen(path, "w");
        assert(file && !fclose(file));
        assert(!chmod(path, !strcmp(dirs[i], "data/noexec") ? 0644 : 0755));
    }
    StartMods(&s, roots, 3);
    const char *expected[] = { "baseq2", "3zb2", "ctf", "rogue", "xatrix" };
    assert(s.numItems == q_countof(expected) && !s.itemnames[s.numItems]);
    for (int i = 0; i < s.numItems; i++)
        assert(!strcmp(s.itemnames[i], expected[i]));
    FS_FreeList((void **)s.itemnames);
    assert(ValidMap("q2dm1") && !ValidMap("") && !ValidMap("demo1;quit"));
    const char *lists[] = { "botlist dm0;", "botlist dm1;", "botlist dm2;", "botlist default;" };
    char out[512];
    for (int i = 0; i < 4; i++) {
        StartCommands(out, sizeof(out), "3zb2", "q2dm1", 0, 2, 3, i, true);
        assert(strstr(out, "deathmatch 1; set maxclients 8;") && strstr(out, lists[i]));
        assert(strstr(out, "autospawn 3; set ctf 0;") && strstr(out, "map q2dm1 force"));
    }
    StartCommands(out, sizeof(out), "3zb2", "demo1", 0, 8, 8, 2, false);
    assert(strstr(out, "maxclients 9;") && strstr(out, "autospawn 8;") && !strstr(out, "botlist"));
    StartCommands(out, sizeof(out), "3zb2", "demo1", 1, 4, 3, 0, true);
    assert(strstr(out, "coop 1; set deathmatch 0; set maxclients 4;") && !strstr(out, "botlist"));
    StartCommands(out, sizeof(out), "", "demo1", 0, 16, 8, 3, true);
    assert(strstr(out, "maxclients 16;") && !strstr(out, "autospawn"));
}
C
    mkdir -p "$box/mods"/{home,lib,data}/other
    touch "$box/mods/home/other/game-wrong.so"
    cc -std=gnu11 -DUSE_LITTLE_ENDIAN=1 -DUSE_CLIENT=1 -DUSE_UI=1 -DCPUSTRING="\"$(uname -m)\"" \
      -I"$box/clean/inc" -I"$box/clean/src/client/ui" "$box/start.c" -o "$box/start"
    ok "native mod discovery, map safety, server slots, 3zb2 skill lists and hit marker userinfo" \
      sh -c 'cd "$1" && "$2"' sh "$box/mods" "$box/start"
    tierb_out=$(python3 - "$box/clean" <<'PY'
import os, re, sys

root = sys.argv[1]
tier_b = [
    "src/refresh/sky.c",
    "src/refresh/draw.c",
    "src/refresh/surf.c",
    "src/refresh/models.c",
]

def strip_comments(text):
    text = re.sub(r'/\*.*?\*/', lambda m: "\n" * m.group(0).count("\n"), text, flags=re.S)
    text = re.sub(r'//.*', '', text)
    return text

def eval_use_metal_lines(text):
    stack = []
    out = []
    for lineno, line in enumerate(text.splitlines(), 1):
        s = line.strip()
        m_if = re.match(r'^#\s*if(?:def|ndef)?\b(.*)', s)
        if m_if:
            expr = s
            if re.match(r'^#\s*if\s+USE_METAL\b', expr) or re.match(r'^#\s*ifdef\s+USE_METAL\b', expr):
                stack.append((True, True))
                continue
            elif re.match(r'^#\s*if\s+!\s*USE_METAL\b', expr) or re.match(r'^#\s*ifndef\s+USE_METAL\b', expr):
                stack.append((True, False))
                continue
            else:
                stack.append((False, True))
                out.append((lineno, line))
                continue
        if re.match(r'^#\s*else\b', s):
            if stack and stack[-1][0]:
                tracks, active = stack.pop()
                stack.append((tracks, not active))
                continue
        if re.match(r'^#\s*endif\b', s):
            if stack:
                tracks, _ = stack.pop()
                if tracks:
                    continue
        if all(active for _, active in stack):
            out.append((lineno, line))
    return out

bad = []
for rel in tier_b:
    raw = open(os.path.join(root, rel)).read()
    active_lines = eval_use_metal_lines(strip_comments(raw))
    for lineno, line in active_lines:
        code = re.sub(r'"(?:\\.|[^"\\])*"', '""', line)
        for tok in re.findall(r'\bqgl[A-Za-z0-9_]*\b|\bGL_[A-Z][A-Z0-9_]*\b', code):
            bad.append(f"{rel}:{lineno}: {tok}")

if bad:
    print("\n".join(bad[:20]))
    sys.exit(1)
print("OK")
PY
    ) || true
    is "Tier B files (sky, draw, surf, models) have zero qgl/GL_<ENUM> tokens under USE_METAL=1" "$tierb_out" "OK"
  fi
fi

runtime_guard_out=$(python3 - "$repo/scripts/q2-metal.zsh" <<'PY'
import re, sys

src = open(sys.argv[1], encoding="utf-8").read()
lines = src.splitlines()

for idx, line in enumerate(lines, 1):
    s = line.strip()
    if s.startswith("#"):
        continue
    for forbidden in ("steamcmd", "DepotDownloader", "wineserver"):
        if re.search(rf"\b{forbidden}\b", line, re.I):
            print(f"forbidden tool {forbidden} at line {idx}: {s}")
            sys.exit(1)
    if re.search(r"\b(perl|xxd)\b", line):
        print(f"forbidden tool perl/xxd at line {idx}: {s}")
        sys.exit(1)
    if re.search(r"(?:>|>>|\b(?:mkdir|rm|mv|cp|ln|touch)\b)[^\n]*(?:\$WORK/q2/|work/q2/)", line):
        print(f"write targeting work/q2 at line {idx}: {s}")
        sys.exit(1)

funcs = {}
cur = None
buf = []
for idx, line in enumerate(lines, 1):
    m = re.match(r"^([A-Za-z0-9_]+)\(\)\s*\{", line)
    if m:
        cur = m.group(1)
        buf = [(idx, line)]
        if line.rstrip().endswith("}") and line.count("{") == line.count("}"):
            funcs[cur] = buf
            cur = None
            buf = []
        continue
    if cur is not None:
        buf.append((idx, line))
        if line == "}":
            funcs[cur] = buf
            cur = None
            buf = []

runtime_funcs = [
    "file_size", "file_mtime", "file_mtime_human", "tree_bytes",
    "kv_get", "kv_set", "conf_get", "conf_set",
    "pak_read_exact", "pak_u32le", "pak_complete", "has_data",
    "kind_of", "data_kind_label", "data_dir", "need_data",
    "restore_swap", "fetch_demo", "dir_has_temp_files", "baseq2_has_temp_files",
    "find_baseq2", "origin_dir_from_baseq2", "source_label_for_path",
    "count_valid_base_paks", "probe_extra_dir", "list_complete_extras",
    "probe_base_paks", "probe_q2_dir", "manifest_ready_state",
    "resolve_q2_steam_depot", "depot_state", "steam_state", "steam_app_state",
    "source_dir", "busy_now", "claim_busy", "point_current", "copy_in",
    "folder_verdict", "check_folder", "copy_game", "import_folder",
    "import_extras", "use_source", "cmd_import", "depot_path_is_canonical",
    "depot_can_remove", "cmd_remove_depot_download",
    "pref_default", "pref_valid", "pref_get", "cmd_prefs", "list_configs",
    "discover_config_in_root", "discover_config", "resolve_config_dir",
    "import_config", "cmd_apply_defaults", "write_defaults", "bundle_ready", "data_status",
    "collect_report_ours", "collect_crash_list", "collect_graphics_settings",
    "collect_player_names", "collect_redact", "collect_leak_check",
    "collect_add_log", "collect_logs", "daily_check",
    "q2pro_running", "write_cfg", "prepare_home", "launch_bundle",
    "run_play", "run_debug", "stop_game", "show_status",
]

bad = []
for fn in runtime_funcs:
    if fn not in funcs:
        bad.append(f"missing runtime function: {fn}")
        continue
    for idx, line in funcs[fn]:
        if re.search(r"\b(python3?|perl|xxd|wine|wineserver|steamcmd|DepotDownloader)\b", line, re.I):
            bad.append(f"{fn}:{idx}: {line.strip()}")

if bad:
    print("\n".join(bad[:20]))
    sys.exit(1)
print("OK")
PY
) || true
is "runtime source/depot/PACK/prefs/config/collect-logs functions use zero python/perl/xxd/wine/steamcmd/DepotDownloader and zero work/q2 writes" "$runtime_guard_out" "OK"

for s in build.zsh test-handover.zsh; do
  ok "app/$s exists and passes zsh -n" eval "[[ -f '$repo/app/$s' ]] && zsh -n '$repo/app/$s'"
done

q2native_guard_out=$(python3 - "$repo/app" "$shared/kit" <<'PY'
import hashlib, os, re, sys

root = sys.argv[1]
kit_root = sys.argv[2]
required_swift = [
    "Q2NativeMain.swift",
    "Q2NativeOnboardingModel.swift",
    "Q2NativeOnboardingViews.swift",
    "Q2NativeUpdates.swift",
]

swift_files = sorted(f for f in os.listdir(root) if f.endswith(".swift"))
if swift_files != sorted(required_swift):
    print(f"unexpected swift files in app: {swift_files}")
    sys.exit(1)

expected_art = {
    "q2-background.jpg": "0814a575578bebc11a13244503a9ce23aba073f5d2fcf2111033c9e4a7075d7f",
    "q2-logo.png": "d816172ad52c601240b7d9d6146932009bebabbfb92f68502012f22c39fb62bb",
}
art_dir = os.path.join(root, "Resources", "Art")
if not os.path.isdir(art_dir):
    print("missing app/Resources/Art directory")
    sys.exit(1)
actual_art = sorted(f for f in os.listdir(art_dir) if not f.startswith("."))
if actual_art != sorted(expected_art):
    print(f"unexpected app/Resources/Art files: {actual_art}")
    sys.exit(1)
for name, want_sha in expected_art.items():
    got_sha = hashlib.sha256(open(os.path.join(art_dir, name), "rb").read()).hexdigest()
    if got_sha != want_sha:
        print(f"art checksum mismatch for {name}: got {got_sha}, expected {want_sha}")
        sys.exit(1)

forbidden = re.compile(r"(Q3Native|baseq3|cpma|missionpack|pk3|DepotDownloader|password|SecureField|LAUNCHER_PREVIEW)", re.I)
found_depot_cmd = False
for fname in required_swift:
    text = open(os.path.join(root, fname), encoding="utf-8").read()
    if "download_depot 2320 2321" in text:
        found_depot_cmd = True
    for idx, line in enumerate(text.splitlines(), 1):
        m = forbidden.search(line)
        if m:
            print(f"forbidden token {m.group(0)!r} in {fname}:{idx}")
            sys.exit(1)

if not found_depot_cmd:
    print("missing download_depot 2320 2321 in app/*.swift")
    sys.exit(1)

views_src = open(os.path.join(root, "Q2NativeOnboardingViews.swift"), encoding="utf-8").read()
for required_tok in ("Q2NativeWindowLevel", "Performance HUD"):
    if required_tok not in views_src:
        print(f"Q2NativeOnboardingViews.swift missing required token: {required_tok}")
        sys.exit(1)
if "Metal Performance HUD" in views_src:
    print("Q2NativeOnboardingViews.swift still contains redundant 'Metal Performance HUD' copy")
    sys.exit(1)

build_src = open(os.path.join(root, "build.zsh"), encoding="utf-8").read()
for flag in ("-swift-version 6", "-warnings-as-errors", "-file-prefix-map", "-debug-prefix-map"):
    if flag not in build_src:
        print(f"build.zsh missing required flag: {flag}")
        sys.exit(1)

if "Resources/Art/q2-background.jpg" not in build_src or "Resources/Art/q2-logo.png" not in build_src:
    print("build.zsh missing staged Q2 Resources/Art inputs")
    sys.exit(1)
if "docs/design-assets" in build_src or "docs/designs" in build_src:
    print("build.zsh still references docs/design-assets or docs/designs")
    sys.exit(1)
if "launcher-sources.list" not in build_src:
    print("build.zsh missing shared launcher-sources.list inclusion")
    sys.exit(1)

print("OK")
PY
) || true
is "app static hygiene, Q2 art checksums, shared shell wiring, zero Q3/credential leakage, Theme.q2 reuse, and Swift 6 build flags" "$q2native_guard_out" "OK"

brightskin_test_c="$box/test_brightskin.c"
brightskin_test_bin="$box/test_brightskin"
python3 - "$repo/q2mtl/q2m_mesh.c" "$brightskin_test_c" <<'PY'
import re, sys

src = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r'(static const char \*player_file\b.*?static bool should_use_brightskin\b.*?\n\})', src, re.S)
if not m:
    raise SystemExit("could not locate brightskin functions in q2m_mesh.c")

harness = """#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#define Q_strncasecmp strncasecmp
#define Q_stricmp strcasecmp
#define BIT(n) (1U << (n))

#define RF_VIEWERMODEL      BIT(1)
#define RF_WEAPONMODEL      BIT(2)
#define RF_TRANSLUCENT      BIT(5)
#define RF_SHELL_RED        BIT(10)
#define RF_SHELL_GREEN      BIT(11)
#define RF_SHELL_BLUE       BIT(12)
#define RF_SHELL_DOUBLE     BIT(16)
#define RF_SHELL_HALF_DAM   BIT(17)
#define RF_SHELL_LITE_GREEN BIT(19)
#define RF_SHELL_MASK       (RF_SHELL_RED | RF_SHELL_GREEN | RF_SHELL_BLUE | RF_SHELL_DOUBLE | RF_SHELL_HALF_DAM | RF_SHELL_LITE_GREEN)
#define RF_TRACKER          BIT(21)
#define RDF_NOWORLDMODEL    BIT(1)
#define RDF_IRGOGGLES       BIT(2)
#define RF_IR_VISIBLE       BIT(15)
#define RF_TEAMMATE         BIT(22)
#define RF_LOCAL_PLAYER     BIT(23)
#define RF_SKIN_PREVIEW     BIT(24)
#define RF_HELD_WEAPON      BIT(25)

typedef enum { SHADOW_NO, SHADOW_YES, SHADOW_ONLY } drawshadow_t;
typedef struct { int integer; const char *string; } cvar_t;
static struct { struct { struct { float pad_0[4]; } mesh; } u_block; } gls;
static cvar_t head = { 0, "abcDEF" }, body = { 0, "000000" }, legs = { 0, "bogus!" };
static cvar_t team = { 0, "" }, weapon = { 0, "ff8800" };
static cvar_t *gl_brightskin_head = &head, *gl_brightskin_body = &body, *gl_brightskin_legs = &legs;
static cvar_t *gl_brightskin_team = &team, *gl_brightskin_weapon = &weapon;
typedef struct { char name[64]; } model_t;
typedef struct { uint64_t flags; } entity_t;
typedef struct { struct { int rdflags; } fd; } glRefdef_t;

static cvar_t gl_brightskin_var = { 0 };
static cvar_t *gl_brightskin = &gl_brightskin_var;
static glRefdef_t glr = { { 0 } };
static drawshadow_t drawshadow = SHADOW_NO;

""" + m.group(1) + """

int main(void)
{
    int errs = 0;
    const char *good_names[] = {
        "players/male/tris.md2",
        "players/female/tris.md2",
        "PLAYERS/CYBORG/TRIS.MD3",
        "/players/crakhor/tris.md2",
        "players/a/tris.md3",
    };
    const char *bad_names[] = {
        NULL,
        "",
        "players/male/w_railgun.md2",
        "players/male/weapon.md2",
        "players/tris.md2",
        "players//tris.md2",
        "players/male/sub/tris.md2",
        "players/male/tris.md2.bak",
        "models/monsters/soldier/tris.md2",
        "models/weapons/v_blast/tris.md2",
        "models/items/armor/body/tris.md2",
        "sprites/s_explod.sp2",
    };

    for (size_t i = 0; i < sizeof(good_names) / sizeof(good_names[0]); i++) {
        if (!is_brightskin_player_model(good_names[i])) {
            fprintf(stderr, "FAIL: expected match for %s\\n", good_names[i]);
            errs++;
        }
    }
    for (size_t i = 0; i < sizeof(bad_names) / sizeof(bad_names[0]); i++) {
        if (is_brightskin_player_model(bad_names[i])) {
            fprintf(stderr, "FAIL: unexpected match for %s\\n", bad_names[i] ? bad_names[i] : "NULL");
            errs++;
        }
    }

    model_t player = { "players/male/tris.md2" };
    model_t monster = { "models/monsters/soldier/tris.md2" };
    entity_t ent = { 0 };

    gl_brightskin_var.integer = 0;
    if (should_use_brightskin(&player, &ent)) errs++;

    gl_brightskin = NULL;
    if (should_use_brightskin(&player, &ent)) errs++;

    gl_brightskin = &gl_brightskin_var;
    gl_brightskin_var.integer = 1;
    if (!should_use_brightskin(&player, &ent)) errs++;
    if (should_use_brightskin(&monster, &ent)) errs++;

    drawshadow = SHADOW_YES;
    if (!should_use_brightskin(&player, &ent)) errs++;

    drawshadow = SHADOW_ONLY;
    if (should_use_brightskin(&player, &ent)) errs++;
    drawshadow = SHADOW_NO;

    ent.flags = RF_IR_VISIBLE;
    if (!should_use_brightskin(&player, &ent)) errs++;
    glr.fd.rdflags = RDF_IRGOGGLES;
    if (should_use_brightskin(&player, &ent)) errs++;
    ent.flags = 0;
    if (!should_use_brightskin(&player, &ent)) errs++;

    glr.fd.rdflags = RDF_NOWORLDMODEL;
    if (should_use_brightskin(&player, &ent)) errs++;
    ent.flags = RF_SKIN_PREVIEW;
    if (!should_use_brightskin(&player, &ent)) errs++;
    float *rgb = gls.u_block.mesh.pad_0;
    if (rgb[0] != 0xabcdef || rgb[1] != 0 || rgb[2] != 0x00e000) errs++;
    ent.flags |= RF_TEAMMATE;
    if (should_use_brightskin(&player, &ent)) errs++;
    team.string = "00c8ff";
    if (!should_use_brightskin(&player, &ent) || rgb[0] != 0xc8ff || rgb[1] != rgb[0] || rgb[2] != rgb[0]) errs++;
    model_t held = { "players/male/weapon.md2" };
    ent.flags |= RF_HELD_WEAPON;
    if (should_use_brightskin(&held, &ent)) errs++;
    ent.flags = RF_SKIN_PREVIEW | RF_HELD_WEAPON;
    if (!should_use_brightskin(&held, &ent) || rgb[0] != 0xff8800 || rgb[2] != rgb[0]) errs++;
    glr.fd.rdflags = 0;
    gl_brightskin_var.integer = 2;
    strcpy(held.name, "/players/female/W_RAILGUN.md2");
    if (!should_use_brightskin(&held, &ent)) errs++;
    ent.flags |= RF_WEAPONMODEL;
    if (should_use_brightskin(&held, &ent)) errs++;
    ent.flags = RF_HELD_WEAPON;
    weapon.string = "";
    if (should_use_brightskin(&held, &ent)) errs++;
    if (is_held_weapon("players/male/w_/other.md2") || is_held_weapon("players/male/a_grenades.md2")) errs++;

    uint64_t excluded[] = {
        RF_LOCAL_PLAYER,
        RF_WEAPONMODEL,
        RF_VIEWERMODEL,
        RF_TRANSLUCENT,
        RF_TRACKER,
        RF_SHELL_RED,
        RF_SHELL_GREEN,
        RF_SHELL_BLUE,
        RF_SHELL_DOUBLE,
        RF_SHELL_HALF_DAM,
        RF_SHELL_LITE_GREEN,
    };
    for (size_t i = 0; i < sizeof(excluded) / sizeof(excluded[0]); i++) {
        ent.flags = excluded[i];
        if (should_use_brightskin(&player, &ent)) {
            fprintf(stderr, "FAIL: flag 0x%llx was not excluded\\n", (unsigned long long)excluded[i]);
            errs++;
        }
    }

    return errs == 0 ? 0 : 1;
}
"""

with open(sys.argv[2], "w", encoding="utf-8") as f:
    f.write(harness)
PY
ok "q2m_mesh.c brightskin player-model matcher and flag exclusions unit test compiles and passes" \
  eval 'cc -std=c11 -Wall -Wextra -Werror "$brightskin_test_c" -o "$brightskin_test_bin" && "$brightskin_test_bin"'

print -r -- "$pass checks, $failed failures"
(( failed == 0 ))
