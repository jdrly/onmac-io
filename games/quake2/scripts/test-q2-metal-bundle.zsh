#!/bin/zsh
set -uo pipefail

here="${0:A:h}"
repo="${here:h}"
shared="${repo:h}/shared"

built_q2pro="${Q2M_WORK:-${QL_WORK:-$repo/work}/q2-metal}/build/q2pro/q2pro"

unset Q2M_WORK Q2M_SRC Q2M_STORE Q2M_HOME Q2M_DATA Q2M_APP Q2M_BUNDLE Q2M_BUNDLE_ID Q2M_BUNDLE_NAME \
      Q2M_FPS Q2M_LOGS Q2M_WINDOW Q2M_MOUSE Q2M_SENS Q2M_YAW Q2M_FOV Q2M_ZOOM_FOV Q2M_ZOOM_SENS \
      Q2M_ZOOM_KEY Q2M_QL_ZOOMSENS Q2M_SIGN_IDENTITY Q2M_ENTITLEMENTS Q2M_ALLOW_EXTERNAL_SRC \
      Q2M_FIRSTSTART Q2M_FEED_URL Q2M_ED_PUBLIC_KEY Q2M_SPARKLE Q2N_SPARKLE Q2M_APP_VERSION Q2M_RELEASE \
      Q2M_FPS_IN_ARGS Q2M_LAUNCH_ARGS Q2M_STATS Q2M_FLIP_TRACE \
      Q2M_STEAM_DEPOT Q2M_STEAM_Q2_DIR Q2M_TEST_DEMO Q2M_TEST_DEMO_SHA256 Q2M_PAK0_FULL Q2M_PAK0_DEMO \
      Q2M_SCREEN_LIMIT Q2M_DIAG_DIR Q2M_COLLECT_SKIP_SYS Q2M_COLLECT_USER Q2M_COLLECT_FULLNAME Q2M_COLLECT_HOSTNAME \
      APPLAUNCHER_NO_DAILY APPLAUNCHER_DAILY_NOW APPLAUNCHER_DAILY_SECONDS \
      QOM_LOGS QL_LOGS QL_WORK QL_DOWNLOADS QOM_SHARED

portable=1
if [[ "${1:-}" == --darwin ]]; then
  [[ "$(uname -s)" == Darwin ]] || { print -u2 -r -- "--darwin runs the macOS part of this test on a Mac"; exit 1; }
  portable=0
  shift
fi

box="${1:-${TMPDIR:-/tmp}/q2-metal bundle test.$$}"
[[ "$box" == /* ]] || box="$PWD/$box"
rm -rf "$box"
mkdir -p "$box"
box="${box:A}"
[[ -n "${1:-}" ]] || trap 'rm -rf "$box"' EXIT

export HOME="$box/user home" Q2M_CACHE_DIR="$box/cache"
mkdir -p "$HOME"
export QL_WORK="$box/work dir"

q2m_work="$QL_WORK/q2-metal"
q2m_app="$q2m_work/Q2PROMetal.app"
q2_work="$QL_WORK/q2"

checks=0 failures=0
ok() {
  local what=$1; shift
  checks=$((checks + 1))
  if "$@" >/dev/null 2>&1; then
    print -r -- "ok   $what"
  else
    failures=$((failures + 1))
    print -r -- "FAIL $what"
  fi
}
is() {
  checks=$((checks + 1))
  if [[ "$2" == "$3" ]]; then
    print -r -- "ok   $1"
  else
    failures=$((failures + 1))
    print -r -- "FAIL $1: got '$2', wanted '$3'"
  fi
}
pl() { sed -n "s|.*<key>$1</key><string>\([^<]*\)</string>.*|\1|p" "$2"; }
line() { print -r -- "$1" | grep -qxF -- "$2"; }
no_host_paths() {
  LC_ALL=C grep -a -r -l -F -e "$box" -e "$repo" "$1"
  (( $? == 1 ))
}

engine_work=${built_q2pro:h:h:h}
if [[ "$(uname -s)" == Darwin && -x "$built_q2pro" ]]; then
  ok "macOS video code leaves the bundle icon alone" eval 'symbols=$(nm -u "${built_q2pro:h}/q2pro.p/src_unix_video_sdl.c.o") && [[ "$symbols" != *SDL_SetWindowIcon* ]]'
fi
if [[ -x "$built_q2pro" && -f "$engine_work/demo/baseq2/pak0.pak" ]]; then
  contents="$engine_work/Q2PROMetal.app/Contents"
  if [[ "$(uname -s)" == Darwin && -x "$contents/MacOS/q2pro" ]]; then
    ok "bundled OpenAL Soft uses embedded HRTF on headphones, survives s_restart and falls back to SDL" python3 - "$contents" "$engine_work/demo" "$box/audio" <<'PY'
import os, pathlib, shutil, subprocess, sys
app, data, home = map(pathlib.Path, sys.argv[1:])
base = home / "baseq2"
base.mkdir(parents=True)
shutil.copy(app / "Resources/q2pro.menu", base)
conf = home / "alsoft.conf"
conf.write_text("stereo-mode = headphones\n")
def run(driver, mode):
    subprocess.run([app / "MacOS/q2pro", "+set", "basedir", data, "+set", "homedir", home,
                    "+set", "libdir", app / "MacOS", "+set", "logfile", "1",
                    "+set", "s_enable", "2", "+set", "al_hrtf", mode,
                    "+pushmenu", "sound", "+wait", "4", "+s_restart", "+wait", "4", "+quit"],
                   cwd=home, timeout=30, stdin=subprocess.DEVNULL, check=True,
                   env=dict(os.environ, Q2M_OFFSCREEN="1", SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy",
                            ALSOFT_DRIVERS=driver, ALSOFT_CONF=str(conf)))
    return (base / "logs/console.log").read_text()
log = run("null", "2")
assert log.count("AL_RENDERER: OpenAL Soft") >= 2 and log.count("HRTF: on (al_hrtf 2)") >= 2
assert "HRTF: off (al_hrtf 0)" in run("null", "0")
conf.write_text("stereo-mode = speakers\n")
assert "HRTF: on (al_hrtf 1)" in run("null", "1")
log = run("missing", "2")
assert "Failed to initialize OpenAL" in log and "sound sampling rate:" in log
PY
  fi
  ok "Start Server loads a native mod then returns to baseq2 with a valid demo map" python3 - "$engine_work" "$box/startserver" <<'PY'
import os, pathlib, shutil, socket, subprocess, sys
work, home = map(pathlib.Path, sys.argv[1:])
build = work / "build/q2pro"
base = home / "baseq2"
mod = home / "3zb2"
base.mkdir(parents=True)
mod.mkdir(exist_ok=True)
shutil.copy(work / "src/q2pro/src/client/ui/q2pro.menu", base)
shutil.copy(next((build / "baseq2").glob("game*.*")), mod)
(mod / "3zbconfig.cfg").touch()
(base / "test.cfg").write_text("""set cl_beginmapcmd ""
pushmenu startserver
wait 3
forcemenuoff
echo MAP=$_ui_nextserver MOD=$_ui_startmod
set _ui_startmod 3zb2
set bot_count 3
set bot_skill 2
set maxclients 2
ui_startserver
wait 30
pushmenu startserver
wait 3
forcemenuoff
echo MOD=$_ui_startmod CLIENTS=$maxclients BOTS=$autospawn LIST=$botlist GAME=$game
set _ui_startmod baseq2
set _ui_nextserver missing
ui_startserver
wait 30
echo RETURN=$game MAP=$mapname BOTS=$bot_count SKILL=$bot_skill
quit
""")
args = ["+set", "basedir", work / "demo", "+set", "libdir", build,
        "+set", "net_ip", "127.0.0.1", "+set", "net_enable_ipv6", "0"]
with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
    sock.bind(("127.0.0.1", 0))
    port = str(sock.getsockname()[1])
with subprocess.Popen([build / "q2proded", *args, "+set", "homedir", home / "server",
                       "+set", "net_port", port, "+map", "demo1"],
                      cwd=home, stdin=subprocess.PIPE) as server:
    try:
        subprocess.run([build / "q2pro", *args, "+set", "homedir", home, "+set", "logfile", "1",
                        "+set", "vid_fullscreen", "0", "+set", "vid_geometry", "640x480",
                        "+set", "cl_beginmapcmd", "exec test.cfg", "+connect", "127.0.0.1:" + port],
                       cwd=home, timeout=30, stdin=subprocess.DEVNULL, check=True,
                       env=dict(os.environ, Q2M_OFFSCREEN="1", SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy"))
    finally:
        server.terminate()
log = (base / "logs/console.log").read_text()
assert "Connected to 127.0.0.1:" in log and "game is read-only" not in log
assert "MAP=demo1 MOD=baseq2" in log
assert f"Loaded game library from {mod}/game" in log
assert "MOD=3zb2 CLIENTS=8 BOTS=3 LIST=dm2 GAME=3zb2" in log
assert f"Loaded game library from {build}/baseq2/game" in log
assert "RETURN= MAP=demo1 BOTS=3 SKILL=2" in log
PY
  ok "skin browsers, portrait uploads and live DM bot overrides on demo1" python3 - "$engine_work" "$box/skins" "$repo/assets/q2-hud/pics/ch9.png" <<'PY'
import os, pathlib, re, shutil, subprocess, sys
work, home, override = map(pathlib.Path, sys.argv[1:])
build = work / "build/q2pro"
base = home / "baseq2"
(base / "players/male").mkdir(parents=True)
shutil.copy(override, base / "players/male/major_i.png")
shutil.copy(work / "src/q2pro/src/client/ui/q2pro.menu", base)
(base / "test.cfg").write_text("""
skin male/grunt
pushmenu players
pushmenu skins_player
wait 4
imagelist -p
popmenu
pushmenu skins_team
wait 4
popmenu
gl_brightskin 1
cl_enemyskin female/athena
pushmenu skins_enemy
wait 4
forcemenuoff
map demo1
wait 40
skins
cl_teamskin male/major
wait 3
skins
cl_teamskin ""
cl_enemyskin female/missing
wait 3
skins
cl_enemyskin ""
wait 3
skins
quit
""")
subprocess.run([build / "q2pro", "+set", "basedir", work / "demo", "+set", "homedir", home,
                "+set", "libdir", build, "+set", "logfile", "1", "+set", "vid_fullscreen", "0",
                "+set", "vid_geometry", "640x480", "+set", "deathmatch", "1", "+set", "bot_count", "1",
                "+set", "maxclients", "8", "+set", "fixedtime", "100", "+exec", "test.cfg"],
               cwd=home, timeout=30, stdin=subprocess.DEVNULL, check=True,
               env=dict(os.environ, Q2M_OFFSCREEN="1", SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy"))
console = (base / "logs/console.log").read_text()
assert re.search(r"P[ T]  +128 +128 PAL: players/male/grunt_i\.pcx", console)
assert re.search(r"P[ T]  +128 +128 RGB: players/male/major_i\.png", console)
assert re.search(r"PTS\* +24 +24 PAL: pics/w_blaster\.pcx", console)
assert "invalid=0" in console and "No player models found" not in console
assert [line.split(" --> ")[1] for line in console.splitlines() if "Bot1\\male/grunt --> " in line] == [
    "female/athena", "male/major", "male/grunt", "male/grunt"]
assert console.count("Player\\male/grunt --> male/grunt") == 4
PY
  ok "HUD styles, reload, malformed layouts and speed survive vid_restart on demo1" python3 - "$engine_work" "$box/hud" <<'PY'
import os, pathlib, shutil, subprocess, sys
work, home = map(pathlib.Path, sys.argv[1:])
build = work / "build/q2pro"
base = home / "baseq2"
base.mkdir(parents=True)
shutil.copy(work / "src/q2pro/src/client/ui/q2pro.menu", base)
layout = base / "hud.layout"
log = base / "logs/console.log"
valid = "if 1 if 2 pic 2 endif endif pic 12 stat_string 12 xv 134 yb -32 hnum"
for content in (None, "", "pic -1", "if 999 hnum endif", "num 3 65536", "stat_string -1",
                'num "3', "client 0 0 999 0 0 0", valid):
    if content is not None:
        layout.write_text(content)
    commands = ["pushmenu hud_editor", "wait 2", "forcemenuoff", "map demo1", "wait 15",
                "pushmenu hudlayout", "scr_hud_font 1", "wait 2", "pushmenu hud_editor",
                "wait 2", "scr_hud_font 4", "wait 2", "forcemenuoff",
                "set cl_allow_vid_restart 1", "scr_speed 1"]
    for style in (range(4) if content is None else [3]):
        commands += [f"scr_hud_style {style}", f"scr_weaponbar {style}", "wait 3", "hud_reload", "wait 2",
                     "vid_restart force", "wait 5", "cvarlist scr_hud_font", "cvarlist scr_hud_style", "cvarlist scr_speed", "cvarlist scr_weaponbar"]
    commands += ["status", "echo HUD_FINISHED", "quit"]
    (base / "test.cfg").write_text("\n".join(commands) + "\n")
    log.unlink(missing_ok=True)
    subprocess.run([build / "q2pro", "+set", "basedir", work / "demo", "+set", "homedir", home,
                    "+set", "libdir", build, "+set", "logfile", "1", "+set", "vid_fullscreen", "0",
                    "+set", "vid_geometry", "640x480", "+set", "fixedtime", "16", "+exec", "test.cfg"],
                   cwd=home, timeout=30, stdin=subprocess.DEVNULL, check=True,
                   env=dict(os.environ, Q2M_OFFSCREEN="1", SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy"))
    console = log.read_text()
    assert 'scr_hud_font "4"' in console, console
    assert "HUD_FINISHED" in console and "map: demo1" in console
    assert console.count("q2m: init complete") >= (5 if content is None else 2)
    if content is None:
        for style in range(4):
            assert f'scr_weaponbar "{style}"' in console
            assert f'scr_hud_style "{style}"' in console
        assert console.count('scr_speed "1"') >= 4
    message = "Loaded hud.layout" if content == valid else "invalid hud.layout"
    assert console.count(message) >= 2, content
PY
  ok "weapon settings persist across vid_restart and a fresh client" python3 - "$engine_work" "$box/weapon" "$repo" <<'PY'
import os, pathlib, shutil, subprocess, sys
work, home, repo = map(pathlib.Path, sys.argv[1:])
build = work / "build/q2pro"
base = home / "baseq2"
shutil.copytree(repo / "assets/q2-hud/pics", base / "pics")
shutil.copy(base / "pics/ch9.png", base / "pics/ch19.png")
shutil.copy(work / "src/q2pro/src/client/ui/q2pro.menu", base)
settings = dict(ch_weapon=1, ch_blaster=19, ch_shotgun=6, ch_ssg=9, ch_machinegun=-1,
                ch_chaingun=0, ch_grenades=4, ch_gl=3, ch_rl=2, ch_hb=5, ch_rail=8, ch_bfg=18,
                cl_gun=2, hand=2, cl_gun_x=-1.5, cl_gun_y=2, cl_gun_z=4, cl_gunfov=105, cl_gunalpha=0.6)
for first in (True, False):
    commands = [f"{k} {v}" for k, v in settings.items()] if first else []
    commands += ["pushmenu screen", "pushmenu gunmodel", "popmenu", "pushmenu crosshair",
                 "pushmenu crosshair_weapons", "wait 4", "forcemenuoff", "set cl_allow_vid_restart 1",
                 "vid_restart force", "wait 4", "cvarlist ch_*", "cvarlist cl_gun*", "cvarlist hand", "quit"]
    (base / "test.cfg").write_text("\n".join(commands) + "\n")
    log = base / "logs/console.log"
    log.unlink(missing_ok=True)
    subprocess.run([build / "q2pro", "+set", "basedir", work / "demo", "+set", "homedir", home,
                    "+set", "libdir", build, "+set", "logfile", "1", "+set", "vid_fullscreen", "0",
                    "+set", "vid_geometry", "640x480", "+exec", "test.cfg"], cwd=home, timeout=30,
                   stdin=subprocess.DEVNULL, check=True, env=dict(os.environ, Q2M_OFFSCREEN="1",
                   SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy"))
    console = log.read_text()
    assert console.count("q2m: init complete") >= 2 and "Couldn't load pics/ch19" not in console
    saved = (base / "config.cfg").read_text().splitlines()
    for k, v in settings.items():
        assert f'seta {k} "{v}"' in saved and f'{k} "{v}"' in console, k
PY
  ok "SVG crosshairs 19-27 load, redraw at every scale and survive vid_restart" python3 - "$engine_work" "$box/svg" "$repo" <<'PY'
import os, pathlib, re, shutil, subprocess, sys
work, home, repo = map(pathlib.Path, sys.argv[1:])
build = work / "build/q2pro"
base = home / "baseq2"
shutil.copytree(repo / "assets/q2-hud/pics", base / "pics")
shutil.copy(base / "pics/ch9.png", base / "pics/ch19.png")
shutil.copy(base / "pics/ch20.svg", base / "pics/ch1.svg")
(base / "pics/ch28.svg").write_text('<svg viewBox="0 0 0 0"/>')
shutil.copy(work / "src/q2pro/src/client/ui/q2pro.menu", base)
commands = ["cvarlist ch_scale", "map demo1", "wait 15", "set cl_allow_vid_restart 1"]
steps = [(f"ch_scale {scale}", size) for scale, size in ((1.5, 96), (0.1, 6), (1, 64), (2.5, 160), (4, 256), (99, 256))]
sizes = []
def show(width, height):
    commands.extend(["wait 3", "imagelist -p *ch19*"])
    sizes.append((width, height))
for i in range(19, 28):
    commands += [f"crosshair {i}", "ch_scale 1.5", "wait 3", f"imagelist -p *ch{i}*"]
commands += ["crosshair 1", "ch_scale 1", "wait 5", "imagelist -p *ch1.*"]
commands += ["echo SIZES", "crosshair 19"]
for command, size in steps:
    commands.append(command)
    show(size, size)
commands += ["ch_scale 1.5", "cl_aspect 1.3333", "cl_aspect_hud 1"]
show(128, 96)
commands.append("cl_aspect_hud 0")
show(96, 96)
commands += ["ch_scale 4", "pushmenu crosshair"]
show(160, 160)
commands += ["ch_scale 1.35", "popmenu", "forcemenuoff"]
show(86, 86)
commands.append("vid_restart force")
show(86, 86)
commands += ["cvarlist ch_scale", "echo BROKEN", "crosshair 28", "wait 3", "echo SVG_FINISHED", "quit"]
(base / "test.cfg").write_text("\n".join(commands) + "\n")
subprocess.run([build / "q2pro", "+set", "basedir", work / "demo", "+set", "homedir", home,
                "+set", "libdir", build, "+set", "logfile", "1", "+set", "vid_fullscreen", "0",
                "+set", "vid_geometry", "3840x2160", "+set", "fixedtime", "16", "+set", "ch_scale", "99", "+exec", "test.cfg"],
               cwd=home, timeout=60, stdin=subprocess.DEVNULL, check=True,
               env=dict(os.environ, Q2M_OFFSCREEN="1", SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy"))
console = (base / "logs/console.log").read_text()
assert "SVG_FINISHED" in console and "invalid=0" in console and "Unknown command" not in console, console
start, rest = console.split("SIZES", 1)
good, broken = rest.split("BROKEN", 1)
assert 'ch_scale "4"' in start and "Couldn't load pics/ch" not in start + good, console
assert "Couldn't load pics/ch28.svg: Invalid SVG viewBox" in broken, broken
for i in range(19, 28):
    assert re.search(rf"PT \* +96 +96 RGB: pics/ch{i}\.svg", start), (i, console)
assert re.search(r"PT \* +32 +32 RGB: pics/ch1\.svg", start), re.findall(r".*pics/ch1\..*", start)
drawn = [(int(w), int(h)) for w, h in re.findall(r"PT \* +(\d+) +(\d+) RGB: pics/ch19\.svg", good)]
assert drawn == sizes, (drawn, sizes)
assert 'ch_scale "1.35"' in good, good
PY
  ok "aspect ratio and HUD stretch toggle live, survive vid_restart and persist" python3 - "$engine_work" "$box/aspect" <<'PY'
import os, pathlib, shutil, subprocess, sys
work, home = map(pathlib.Path, sys.argv[1:])
build = work / "build/q2pro"
base = home / "baseq2"
base.mkdir(parents=True)
shutil.copy(work / "src/q2pro/src/client/ui/q2pro.menu", base)
log = base / "logs/console.log"
for hud in "01":
    commands = ["map demo1", "wait 15", "set cl_allow_vid_restart 1", "scr_weaponbar 3", "scr_speed 1", "scr_speed_x 8192"]
    for value in ("1.25", "2.3333", "0.01", "99", "0", "1.3333"):
        commands += [f"cl_aspect {value}", "wait 2", f"cl_aspect_hud {1 - int(hud)}", "wait 2", f"cl_aspect_hud {hud}"]
        for fov in (1, 160):
            for adjust in (0, 1):
                commands += [f"fov {fov}", f"cl_gunfov {fov}", f"cl_adjustfov {adjust}", "wait 3"]
        for menu in ("video", "hud_editor", "skins_player", "demos"):
            commands += [f"pushmenu {menu}", "wait 2", "forcemenuoff"]
    commands += ["vid_restart force", "wait 5", "cvarlist cl_aspect*", "echo ASPECT_FINISHED", "quit"]
    (base / "test.cfg").write_text("\n".join(commands) + "\n")
    log.unlink(missing_ok=True)
    subprocess.run([build / "q2pro", "+set", "basedir", work / "demo", "+set", "homedir", home,
                    "+set", "libdir", build, "+set", "logfile", "1", "+set", "vid_fullscreen", "0",
                    "+set", "vid_geometry", "1920x1080", "+set", "cl_aspect", "1.3333", "+set", "cl_aspect_hud", hud,
                    "+exec", "test.cfg"], cwd=home, timeout=60, stdin=subprocess.DEVNULL, check=True,
                   env=dict(os.environ, Q2M_OFFSCREEN="1", SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy"))
    console = log.read_text()
    assert "ASPECT_FINISHED" in console and console.count("q2m: init complete") >= 2, console
    assert "invalid=0" in console and "bad fov" not in console and "Unknown command" not in console, console
    saved = (base / "config.cfg").read_text().splitlines()
    assert 'seta cl_aspect "1.3333"' in saved and f'seta cl_aspect_hud "{hud}"' in saved, saved
PY
  ok "view and weapon bob start off, toggle live from menus, keep console edits and persist" python3 - "$engine_work" "$box/bob" <<'PY'
import os, pathlib, shutil, subprocess, sys
work, home = map(pathlib.Path, sys.argv[1:])
build = work / "build/q2pro"
base = home / "baseq2"
base.mkdir(parents=True)
shutil.copy(work / "src/q2pro/src/client/ui/q2pro.menu", base)
log = base / "logs/console.log"
rows = (("video", "cl_viewbob"), ("video", "cl_gunbob"), ("gunmodel", "cl_gunbob"))
for first in (True, False):
    commands = ["echo BOB_START", "cvarlist cl_*bob", "map demo1", "wait 15", "+forward", "wait 5"]
    if first:
        for menu, name in rows:
            for step, value in enumerate("101"):
                commands += [f"pushmenu {menu}", "wait 2", f"{name} {value}", "wait 2", "popmenu", "wait 2",
                             f"echo {menu}_{name}_{step}", f"cvarlist {name}"]
            commands += ["forcemenuoff", "wait 2"]
    commands += ["-forward", "cvarlist cl_*bob", "echo BOB_FINISHED", "quit"]
    (base / "test.cfg").write_text("\n".join(commands) + "\n")
    log.unlink(missing_ok=True)
    subprocess.run([build / "q2pro", "+set", "basedir", work / "demo", "+set", "homedir", home,
                    "+set", "libdir", build, "+set", "logfile", "1", "+set", "vid_fullscreen", "0",
                    "+set", "vid_geometry", "640x480", "+set", "fixedtime", "16", "+exec", "test.cfg"],
                   cwd=home, timeout=60, stdin=subprocess.DEVNULL, check=True,
                   env=dict(os.environ, Q2M_OFFSCREEN="1", SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy"))
    console = log.read_text()
    assert "BOB_FINISHED" in console and "Unknown command" not in console and "invalid=0" in console, console
    if first:
        for menu, name in rows:
            for step, value in enumerate("101"):
                assert f'{name} "{value}"' in console.split(f"{menu}_{name}_{step}", 1)[1].splitlines()[1], console
    saved = (base / "config.cfg").read_text().splitlines()
    start = console.split("BOB_START", 1)[1].split("map: demo1", 1)[0]
    for name in ("cl_viewbob", "cl_gunbob"):
        assert f'{name} "{int(not first)}"' in start, start
        assert f'seta {name} "1"' in saved, saved
PY
fi

if [[ "$(uname -s)" == Darwin && "${Q2M_CURL:-system}" == system && -x "$built_q2pro" ]]; then
  ok "built q2pro links macOS libcurl" eval 'otool -L "$built_q2pro" | grep -E "^[[:space:]]+/usr/lib/libcurl\.4\.dylib[[:space:]]"'
fi

hash_dir() {
  python3 -I - "$1" <<'PY'
import hashlib, os, sys
root = sys.argv[1]
h = hashlib.sha256()
for cur, dirs, files in os.walk(root):
    dirs.sort()
    files.sort()
    for name in files:
        full = os.path.join(cur, name)
        h.update(os.path.relpath(full, root).encode("utf-8") + b"\0")
        if os.path.islink(full):
            h.update(b"L" + os.readlink(full).encode("utf-8") + b"\0")
        else:
            fh = hashlib.sha256()
            with open(full, "rb") as f:
                fh.update(f.read())
            h.update(b"F" + fh.hexdigest().encode("ascii") + b"\0")
print(h.hexdigest())
PY
}

make_pak() {
  python3 -I - "$@" <<'PY'
import os, struct, sys

path = sys.argv[1]
kind = sys.argv[2] if len(sys.argv) > 2 else "valid"
target_size = int(sys.argv[3]) if len(sys.argv) > 3 else 0
os.makedirs(os.path.dirname(path), exist_ok=True)

payload1 = b"quake2-map-data-alpha"
payload2 = b"quake2-skin-data-beta"
data = payload1 + payload2
if target_size > 12 + len(data) + 128:
    pad_len = target_size - (12 + len(data) + 128)
    data = data + (b"Q2MD" * ((pad_len // 4) + 1))[:pad_len]

dirofs = 12 + len(data)
dirlen = 128

def mk_entry(name, pos, length):
    nb = name.encode("ascii")
    return nb + b"\x00" * (56 - len(nb)) + struct.pack("<II", pos, length)

e1 = mk_entry("maps/demo1.bsp", 12, len(payload1))
e2 = mk_entry("players/male/tris.md2", 12 + len(payload1), len(payload2))

if kind == "valid":
    blob = b"PACK" + struct.pack("<II", dirofs, dirlen) + data + e1 + e2
elif kind == "zero_dir":
    blob = b"PACK" + struct.pack("<II", dirofs, dirlen) + data + (b"\x00" * dirlen)
elif kind == "truncated":
    blob = b"PACK" + struct.pack("<II", dirofs, dirlen) + data + e1[:32]
elif kind == "wrong_magic":
    blob = b"NOPE" + struct.pack("<II", dirofs, dirlen) + data + e1 + e2
elif kind == "oob_dir":
    blob = b"PACK" + struct.pack("<II", dirofs, dirlen + 64) + data + e1 + e2
elif kind == "bad_dirlen":
    blob = b"PACK" + struct.pack("<II", dirofs, 96) + data + e1 + e2
elif kind == "oob_entry":
    bad_e2 = mk_entry("players/male/tris.md2", dirofs - 4, 32)
    blob = b"PACK" + struct.pack("<II", dirofs, dirlen) + data + e1 + bad_e2
else:
    raise SystemExit(f"unknown kind: {kind}")

with open(path, "wb") as f:
    f.write(blob)
PY
}

mkdir -p "$q2_work/Q2PRO.app/Contents/MacOS" "$q2_work/data/demo/baseq2" "$q2_work/home/baseq2"
print -r -- "glmt-q2pro-stub" >"$q2_work/Q2PRO.app/Contents/MacOS/q2pro"
print -r -- "glmt-dylib-stub" >"$q2_work/Q2PRO.app/Contents/MacOS/libglmt.dylib"
make_pak "$q2_work/data/demo/baseq2/pak0.pak" valid 512
ln -s "$q2_work/data/demo" "$q2_work/data/current"
print -r -- 'seta sensitivity "2.00"' >"$q2_work/home/baseq2/config.cfg"
q2_hash_before=$(hash_dir "$q2_work")

cat >"$box/q2pro.stand-in" <<'GAME'
#!/bin/sh
echo "SDL_SPACES=$SDL_VIDEO_MAC_FULLSCREEN_SPACES"
echo "Q2M_PRESENT=$Q2M_PRESENT"
echo "Q2M_ONE_ON_ITS_WAY=$Q2M_ONE_ON_ITS_WAY"
echo "Q2M_STATS=${Q2M_STATS-<unset>}"
echo "Q2M_FLIP_TRACE=${Q2M_FLIP_TRACE-<unset>}"
echo "Q2M_WORK=$Q2M_WORK"
echo "Q2M_STORE=$Q2M_STORE"
echo "Q2M_HOME=$Q2M_HOME"
echo "QOM_LOGS=$QOM_LOGS"
echo "FOLDER=$APPLAUNCHER_FOLDER"
prev=
for a in "$@"; do
  echo "arg=$a"
  case "$prev" in
    basedir|libdir|homedir|vid_modelist|vid_fullscreen|gl_swapinterval|r_maxfps|+exec)
      echo "kv:$prev=$a"
      ;;
  esac
  prev=$a
done
GAME
chmod +x "$box/q2pro.stand-in"

ok "checkout bundle-conf (Q2M_FIRSTSTART=0) compiles applauncher" env Q2M_FIRSTSTART=0 zsh "$here/q2-metal.zsh" bundle-conf
hud="$q2m_work/home/baseq2/pics"
print custom >"$hud/custom.png"
print custom >"$hud/num_0.png"
cp "$repo/assets/q2-hud/pics/conchars.png" "$hud/"
cp "$repo/assets/q2-hud/themes/q4/anum_minus.png" "$hud/"
print hud_font=tech >>"$q2m_work/prefs.conf"
print stale >"$hud/../sound/weapons/marker.wav"
print stale >"$hud/ch9.png"
print stale >"$hud/i_health.png"
print custom >"$hud/ch19.png"
print custom >"$hud/../custom.pkz"
ok "home refreshes stale HUD pictures and leaves other files alone" eval '
  zsh "$here/q2-metal.zsh" home && [[ "$(<"$hud/custom.png")" == custom &&
    "$(<"$hud/ch19.png")" == custom && "$(<"$hud/../custom.pkz")" == custom ]]'
check_hud() {
  python3 -I - "$repo/assets/q2-hud/pics" "$q2m_app/Contents/Resources/hud/pics" "$hud" <<'PY'
from pathlib import Path
import struct, sys, wave

source, staged, home = map(Path, sys.argv[1:])
sound = "sound/weapons/marker.wav"
wav = source.parent / sound
assert wav.read_bytes() == (staged.parent / sound).read_bytes() == (home.parent / sound).read_bytes()
with wave.open(str(wav)) as f:
    assert f.getparams()[:4] == (1, 2, 44100, 2426)
    samples = struct.unpack("<2426h", f.readframes(2426))
    assert sum(samples) == 0 and 23000 < max(map(abs, samples)) < 23500
names = {f"{prefix}_{digit}.png" for prefix in ("num", "anum") for digit in [*range(10), "minus"]}
reticles = {f"ch{i}.png" for i in range(1, 19)} | {"marker.png"}
vectors = {f"ch{i}.svg" for i in range(19, 28)}
icons = {p.name for p in source.glob("[iawp]_*.png")}
assert len(icons) == 27
fonts = names | {"conchars.png"}
names.update(reticles, icons, {"conchars.png", "inventory.png"})
assert {p.name for p in staged.iterdir()} == names | vectors == {p.name for p in source.iterdir()}
for name in vectors:
    data = (source / name).read_bytes()
    assert data == (staged / name).read_bytes() == (home / name).read_bytes()
    assert data.startswith(b"<svg ") and b'viewBox="0 0 256 256"' in data
for name in names:
    data = (source / name).read_bytes()
    dest = home / "hudfont/modern" if name in fonts else home
    assert data == (staged / name).read_bytes() == (dest / name).read_bytes()
    size = (1024, 1024) if name == "conchars.png" else (512, 384) if name == "inventory.png" else (128, 128) if name in reticles | icons else (128, 192)
    assert data.startswith(b"\x89PNG\r\n\x1a\n") and struct.unpack_from(">IIBB", data, 16) == (*size, 8, 6)
PY
}
ok "79 HUD pictures, nine of them SVG crosshairs, and the 55 ms mono hit sound match in bundle and home" check_hud
marker="$q2m_app/Contents/Resources/hud/sound/weapons/marker.wav"
mv "$marker" "$box/marker.wav"
rm "$hud/../sound/weapons/marker.wav"
ok "checkout falls back to assets for bundles predating the hit sound" eval '
  zsh "$here/q2-metal.zsh" sync-hud && cmp "$box/marker.wav" "$hud/../sound/weapons/marker.wav"'
mv "$box/marker.wav" "$marker"
mv "$q2m_app/Contents/Resources/hud/pics/ch27.svg" "$box/ch27.svg"
rm "$hud/ch27.svg"
ok "checkout falls back to assets for bundles predating the SVG crosshairs" eval '
  zsh "$here/q2-metal.zsh" sync-hud && cmp "$box/ch27.svg" "$hud/ch27.svg"'
mv "$box/ch27.svg" "$q2m_app/Contents/Resources/hud/pics/ch27.svg"
ok "legacy fonts removed only for byte matches, custom digit preserved" eval '
  [[ ! -e "$hud/conchars.png" && ! -e "$hud/anum_minus.png" && "$(<"$hud/num_0.png")" == custom ]]'
ok "stale font preference ignored" eval '[[ "$(zsh "$here/q2-metal.zsh" prefs get)" != *hud_font* ]]'
for font in q4 cpma tech; do
  ok "all $font files staged in home" diff -r "$repo/assets/q2-hud/themes/$font" "$hud/hudfont/$font"
done
ln -s "$hud/custom.png" "$hud/conchars.png"
ok "sync leaves user symlinks alone" eval '
  zsh "$here/q2-metal.zsh" sync-hud && [[ -L "$hud/conchars.png" && "$(<"$hud/custom.png")" == custom ]]'
mkdir -p "$box/link/baseq2/pics"
ln -s "$box/outside" "$box/link/baseq2/pics/hudfont"
ok "refuses symlink font folder" eval '! Q2M_HOME="$box/link" zsh "$here/q2-metal.zsh" sync-hud'
rm "$box/link/baseq2/pics/hudfont"
rm -rf "$box/link/baseq2/sound"
ln -s "$box/outside" "$box/link/baseq2/sound"
ok "refuses symlink sound folder" eval '! Q2M_HOME="$box/link" zsh "$here/q2-metal.zsh" sync-hud && [[ ! -e "$box/outside/weapons" ]]'
up="$box/upgrade/baseq2"
mkdir -p "$up"
printf 'seta sensitivity "4.5"\nseta fov "60"\n' >"$up/config.cfg"
cp "$up/config.cfg" "$box/upgrade-config.cfg"
cat >"$box/quakeonmac-1.0.0.cfg" <<'CFG'
// written by scripts/q2-metal.zsh before every start, and executed at every start: not to be edited
alias qz_none ""
alias qz_in "set qz_fov $fov; set qz_sens $sensitivity; set fov 75; set sensitivity 2.00620; alias +qzoom qz_none; alias -qzoom qz_out"
alias qz_out "set fov $qz_fov; set sensitivity $qz_sens; alias +qzoom qz_in; alias -qzoom qz_none"
alias +qzoom qz_in
alias -qzoom qz_none
alias menu_quit ""
CFG
cp "$box/quakeonmac-1.0.0.cfg" "$up/quakeonmac.cfg"
print -r -- '// outside' >"$box/outside.cfg"
ln -s "$box/outside.cfg" "$up/quakeonmac.cfg.new"
ok "sync-hud upgrades a 1.0.0 quakeonmac.cfg to tempalias at the saved fov and keeps config.cfg" eval '
  Q2M_HOME="$box/upgrade" Q2M_WINDOW=1920x1080 zsh "$here/q2-metal.zsh" sync-hud &&
  grep -qxF "tempalias +qzoom qz_in" "$up/quakeonmac.cfg" &&
  grep -qF "; set fov 41; " "$up/quakeonmac.cfg" &&
  ! grep -qE "(^|[;\" ])alias " "$up/quakeonmac.cfg" &&
  cmp "$box/upgrade-config.cfg" "$up/config.cfg"'
ok "sync-hud never writes through a symlink at quakeonmac.cfg.new" eval '
  [[ -f "$up/quakeonmac.cfg" && ! -L "$up/quakeonmac.cfg" && ! -L "$up/quakeonmac.cfg.new" && "$(<"$box/outside.cfg")" == "// outside" ]]'
print -r -- 'alias +qzoom "fov 30"' >"$up/quakeonmac.cfg"
ok "sync-hud leaves a custom quakeonmac.cfg alone" eval '
  Q2M_HOME="$box/upgrade" zsh "$here/q2-metal.zsh" sync-hud && [[ "$(<"$up/quakeonmac.cfg")" == "alias +qzoom \"fov 30\"" ]]'
cp "$box/quakeonmac-1.0.0.cfg" "$box/linked.cfg"
ln -sf "$box/linked.cfg" "$up/quakeonmac.cfg"
ok "sync-hud leaves a symlinked quakeonmac.cfg and its target alone" eval '
  Q2M_HOME="$box/upgrade" zsh "$here/q2-metal.zsh" sync-hud && [[ -L "$up/quakeonmac.cfg" ]] &&
  cmp "$box/quakeonmac-1.0.0.cfg" "$box/linked.cfg"'
rm "$up/quakeonmac.cfg"
ok "sync-hud does not create a missing quakeonmac.cfg" eval '
  Q2M_HOME="$box/upgrade" zsh "$here/q2-metal.zsh" sync-hud && [[ ! -e "$up/quakeonmac.cfg" ]]'
plist="$q2m_app/Contents/Info.plist"
conf="$q2m_app/Contents/Resources/launcher.conf"
ok "bundle has launch, Info.plist, PkgInfo, launcher.conf and no FirstStart artifacts" eval '
  [[ -x "$q2m_app/Contents/MacOS/launch" && -f "$plist" && -f "$q2m_app/Contents/PkgInfo" && -f "$conf" &&
     ! -e "$q2m_app/Contents/MacOS/FirstStart" && ! -e "$q2m_app/Contents/Resources/first-start.conf" &&
     ! -e "$q2m_app/Contents/Resources/scripts" && ! -e "$q2m_app/Contents/Resources/Fonts" &&
     ! -e "$q2m_app/Contents/Resources/Art" && ! -e "$q2m_app/Contents/Frameworks" ]]'
is "PkgInfo content" "$(<"$q2m_app/Contents/PkgInfo")" "APPL????"
is "Info.plist CFBundleIdentifier" "$(pl CFBundleIdentifier "$plist")" "cz.jandrly.quakeonmac.q2pro.metal"
is "Info.plist CFBundleExecutable" "$(pl CFBundleExecutable "$plist")" "launch"
is "Info.plist CFBundleShortVersionString" "$(pl CFBundleShortVersionString "$plist")" "r3834-dev"
is "Info.plist LSApplicationCategoryType" "$(pl LSApplicationCategoryType "$plist")" "public.app-category.action-games"
is "Info.plist LSMinimumSystemVersion" "$(pl LSMinimumSystemVersion "$plist")" "15.0"
is "Info.plist NSDesktopFolderUsageDescription" "$(pl NSDesktopFolderUsageDescription "$plist")" "Collect Logs saves its zip file to your Desktop."
ok "Info.plist has LSSupportsGameMode, NSHighResolutionCapable, and no Sparkle feed keys" eval '
  grep -q "<key>LSSupportsGameMode</key><true/>" "$plist" &&
  grep -q "<key>NSHighResolutionCapable</key><true/>" "$plist" &&
  ! grep -q "<key>SUFeedURL</key>" "$plist" &&
  ! grep -q "<key>SUPublicEDKey</key>" "$plist"'

expected_headless_conf=$(cat <<'CONF'
# written by scripts/q2-metal.zsh
run q2pro
env SDL_VIDEO_MAC_FULLSCREEN_SPACES=1
env Q2M_PRESENT=async
env Q2M_ONE_ON_ITS_WAY=1
env Q2M_FPS=240
env Q2M_WORK=${APPLAUNCHER_FOLDER}/../../..
env QL_WORK=${Q2M_WORK}/..
env QL_DOWNLOADS=${Q2M_WORK}/../downloads
env Q2M_STORE=${Q2M_WORK}/data
env Q2M_HOME=${Q2M_WORK}/home
env QOM_LOGS=${Q2M_WORK}/../logs
env Q2M_APP=${APPLAUNCHER_FOLDER}/../..
log ${QOM_LOGS}/q2-metal.log
arg +set
arg basedir
arg-folder-with baseq2/pak0.pak|${Q2M_DATA:-}|${Q2M_STORE}/current|${Q2M_STORE}|${Q2M_WORK}/demo|${Q2M_WORK}/../q2/data/current
arg +set
arg libdir
arg ${APPLAUNCHER_FOLDER}
arg +set
arg homedir
arg ${Q2M_HOME}
arg +set
arg logfile
arg 1
arg +set
arg logfile_flush
arg 1
arg +set
arg logfile_name
arg console
arg +set
arg vid_modelist
arg desktop
arg +set
arg vid_fullscreen
arg 1
arg +set
arg gl_swapinterval
arg 0
arg-unless Q2M_FPS_IN_ARGS +set
arg-unless Q2M_FPS_IN_ARGS r_maxfps
arg-unless Q2M_FPS_IN_ARGS ${Q2M_FPS}
args-env Q2M_LAUNCH_ARGS
arg +exec
arg quakeonmac.cfg
CONF
)
is "Q2M_FIRSTSTART=0 launcher.conf exact line order with +exec quakeonmac.cfg strictly last" "$(<"$conf")" "$expected_headless_conf"

ok "checkout bundle has zero build-host paths in any file" no_host_paths "$q2m_app"

fps_app="$box/fps125/Q2PROMetal.app"
ok "Q2M_FPS=125 bundle-conf" env Q2M_FIRSTSTART=0 Q2M_FPS=125 Q2M_APP="$fps_app" zsh "$here/q2-metal.zsh" bundle-conf
ok "Q2M_FPS=125 sets env Q2M_FPS=125 and arg-unless r_maxfps" eval '
  grep -qxF "env Q2M_FPS=125" "$fps_app/Contents/Resources/launcher.conf" &&
  grep -qxF "arg-unless Q2M_FPS_IN_ARGS \${Q2M_FPS}" "$fps_app/Contents/Resources/launcher.conf"'
ok "non-numeric Q2M_FPS is rejected" eval '! env Q2M_FIRSTSTART=0 Q2M_FPS=abc Q2M_APP="$box/badfps.app" zsh "$here/q2-metal.zsh" bundle-conf'
ok "invalid Q2M_BUNDLE is rejected" eval '! env Q2M_FIRSTSTART=0 Q2M_BUNDLE=bogus Q2M_APP="$box/badmode.app" zsh "$here/q2-metal.zsh" bundle-conf'

shared_app="$box/shared/Q2PROMetal.app"
ok "shared bundle-conf succeeds" env Q2M_FIRSTSTART=0 Q2M_BUNDLE=shared Q2M_APP="$shared_app" zsh "$here/q2-metal.zsh" bundle-conf
ok "shared bundle uses \${HOME} paths and zero host paths" eval '
  grep -qF "env Q2M_WORK=\${HOME}/Library/Application Support/Quakes on Mac/games/quake2-metal" "$shared_app/Contents/Resources/launcher.conf" &&
  grep -qF "env QL_WORK=\${HOME}/Library/Application Support/Quakes on Mac" "$shared_app/Contents/Resources/launcher.conf" &&
  grep -qF "env QL_DOWNLOADS=\${HOME}/Library/Caches/Quakes on Mac/downloads" "$shared_app/Contents/Resources/launcher.conf" &&
  no_host_paths "$shared_app"'

fake_fs="$box/fake-firststart"
mkdir -p "$fake_fs/Resources/Fonts" "$fake_fs/Resources/Art"
cat >"$fake_fs/FirstStart" <<'FSSTUB'
#!/bin/sh
echo "WINDOW=1"
echo "APPLAUNCHER_EXECUTABLE=$APPLAUNCHER_EXECUTABLE"
echo "HOME=$HOME"
echo "Q2M_WORK=$Q2M_WORK"
echo "QL_WORK=$QL_WORK"
echo "QL_DOWNLOADS=$QL_DOWNLOADS"
echo "Q2M_STORE=$Q2M_STORE"
echo "Q2M_HOME=$Q2M_HOME"
echo "QOM_LOGS=$QOM_LOGS"
echo "Q2M_FPS=$Q2M_FPS"
FSSTUB
chmod +x "$fake_fs/FirstStart"
print -r -- "font-bytes" >"$fake_fs/Resources/Fonts/BarlowCondensed-Bold.ttf"
print -r -- "bg-bytes" >"$fake_fs/Resources/Art/q2-background.jpg"
print -r -- "logo-bytes" >"$fake_fs/Resources/Art/q2-logo.png"
print -r -- "stray-bytes" >"$fake_fs/Resources/Art/q2-steam-library-hero.jpg"

fs_app="$box/fs-checkout/q2-metal/Q2PROMetal.app"
mkdir -p "$box/fs-checkout/q2-metal/data/own/baseq2"
make_pak "$box/fs-checkout/q2-metal/data/own/baseq2/pak0.pak" valid 512
ln -s "$box/fs-checkout/q2-metal/data/own" "$box/fs-checkout/q2-metal/data/current"
ok "fake Q2M_FIRSTSTART bundle-conf stages FirstStart, Fonts, Art, scripts, and first-start.conf" \
  env Q2M_WORK="$box/fs-checkout/q2-metal" Q2M_APP="$fs_app" Q2M_FIRSTSTART="$fake_fs" zsh "$here/q2-metal.zsh" bundle-conf
fs_plist="$fs_app/Contents/Info.plist"
fs_conf="$fs_app/Contents/Resources/launcher.conf"
ok "put_firststart copied FirstStart, Fonts, exact Q2 Art pair, byte-identical scripts, and first-start.conf" eval '
  art_files=("$fs_app"/Contents/Resources/Art/*(N.:t))
  [[ -x "$fs_app/Contents/MacOS/FirstStart" &&
     -f "$fs_app/Contents/Resources/Fonts/BarlowCondensed-Bold.ttf" &&
     -f "$fs_app/Contents/Resources/Art/q2-background.jpg" &&
     -f "$fs_app/Contents/Resources/Art/q2-logo.png" &&
     "${(j:,:)${(@o)art_files}}" == "q2-background.jpg,q2-logo.png" &&
     -f "$fs_app/Contents/Resources/first-start.conf" ]] &&
  cmp -s "$repo/scripts/q2-metal.zsh" "$fs_app/Contents/Resources/scripts/q2-metal.zsh" &&
  cmp -s "$shared/scripts/common.zsh" "$fs_app/Contents/Resources/scripts/common.zsh" &&
  cmp -s "$shared/scripts/platform.zsh" "$fs_app/Contents/Resources/scripts/platform.zsh" &&
  [[ "$(<"$fs_app/Contents/Resources/first-start.conf")" == $'\''game=quake2-native\nscript=scripts/q2-metal.zsh'\'' ]]'
if (( portable )); then
ok "launcher_stamp invalidates when Q2 launcher artwork changes" eval '
  stamp_root="$box/stamp-tree/quake2"
  mkdir -p "$stamp_root/app/Resources/Art" "$stamp_root/assets/q2-hud/fonts" "$stamp_root/release/AppIcon.icon" "$stamp_root/scripts"
  ln -s "$shared" "$box/stamp-tree/shared"
  cp "$repo/app/build.zsh" "$stamp_root/app/"
  cp "$repo/app"/*.swift "$stamp_root/app/"
  cp "$repo/app/Resources/Art/q2-background.jpg" "$repo/app/Resources/Art/q2-logo.png" "$stamp_root/app/Resources/Art/"
  cp "$repo/assets/q2-hud/fonts"/*OFL.txt "$stamp_root/assets/q2-hud/fonts/"
  cp "$repo/scripts/q2-metal.zsh" "$stamp_root/scripts/"
  stamp_fn() {
    zsh -c "
      set -euo pipefail
      ROOT=\$1
      Q2M_BUNDLE=checkout Q2M_RELEASE=0 Q2M_APP_VERSION=1.0.0 Q2M_BUNDLE_NAME=Q2 Q2M_BUNDLE_ID=test
      Q2PRO_COMMIT=dev SDL2_SHA256=s OPENAL_SHA256=o MACOSX_DEPLOYMENT_TARGET=15.0 Q2N_SWIFT6=1
      write_bundle() { :; }
      put_icon() { :; }
      put_licenses() { :; }
      launcher_conf() { print conf; }
      sha256_of() { shasum -a 256 \"\$@\" | awk \"{print \\\$1}\"; }
      eval \"\$(sed -n \"/^launcher_stamp() ($/,/^)$/p\" \"\$1/scripts/q2-metal.zsh\")\"
      launcher_stamp
    " _ "$stamp_root"
  }
  s1=$(stamp_fn)
  print -n "x" >>"$stamp_root/app/Resources/Art/q2-background.jpg"
  s2=$(stamp_fn)
  [[ -n "$s1" && -n "$s2" && "$s1" != "$s2" ]]'
fi

is "FirstStart bundle Info.plist sets LSMinimumSystemVersion to 15.0" "$(pl LSMinimumSystemVersion "$fs_plist")" "15.0"
is "no icon keys without staged assets" "$(grep -c CFBundleIcon "$fs_plist")" 0
touch "$fs_app/Contents/Resources/"{AppIcon.icns,Assets.car}
ok "bundle-conf with staged icon" env Q2M_WORK="$box/fs-checkout/q2-metal" Q2M_APP="$fs_app" Q2M_FIRSTSTART="$fake_fs" zsh "$here/q2-metal.zsh" bundle-conf
is "FirstStart bundle Info.plist sets CFBundleIconFile" "$(pl CFBundleIconFile "$fs_plist")" "AppIcon"
is "FirstStart bundle Info.plist sets CFBundleIconName" "$(pl CFBundleIconName "$fs_plist")" "AppIcon"
ok "FirstStart bundle without feed omits SUFeedURL/SUPublicEDKey and feed lines in launcher.conf" eval '
  ! grep -q "<key>SUFeedURL</key>" "$fs_plist" &&
  ! grep -q "<key>SUPublicEDKey</key>" "$fs_plist" &&
  grep -qxF "window FirstStart" "$fs_conf" &&
  grep -qxF "env APPLAUNCHER_WINDOW=1" "$fs_conf" &&
  ! grep -q "^window-if " "$fs_conf" &&
  ! grep -q "^daily " "$fs_conf" &&
  ! grep -q "^before .*|daily-check|" "$fs_conf" &&
  [[ "$(tail -2 "$fs_conf")" == $'\''arg +exec\narg quakeonmac.cfg'\'' ]]'

cp "$box/q2pro.stand-in" "$fs_app/Contents/MacOS/q2pro"
chmod +x "$fs_app/Contents/MacOS/q2pro"

rm -f "$box/fs-checkout/logs/q2-metal.log"
env -i PATH="$PATH" HOME="$HOME" APPLAUNCHER_NO_ALERT=1 "$fs_app/Contents/MacOS/launch" >/dev/null 2>&1
fs_win_out=$(cat "$box/fs-checkout/logs/q2-metal.log" 2>/dev/null || true)
ok "compiled applauncher (a): FirstStart window gets APPLAUNCHER_EXECUTABLE, env lines, and user HOME" eval '
  fs_store=$(print -r -- "$fs_win_out" | sed -n "s/^Q2M_STORE=//p" | tail -1) &&
  fs_home=$(print -r -- "$fs_win_out" | sed -n "s/^Q2M_HOME=//p" | tail -1) &&
  fs_logs=$(print -r -- "$fs_win_out" | sed -n "s/^QOM_LOGS=//p" | tail -1) &&
  fs_qlw=$(print -r -- "$fs_win_out" | sed -n "s/^QL_WORK=//p" | tail -1) &&
  fs_qld=$(print -r -- "$fs_win_out" | sed -n "s/^QL_DOWNLOADS=//p" | tail -1) &&
  line "$fs_win_out" "WINDOW=1" &&
  line "$fs_win_out" "APPLAUNCHER_EXECUTABLE=$fs_app/Contents/MacOS/launch" &&
  line "$fs_win_out" "HOME=$HOME" &&
  line "$fs_win_out" "Q2M_FPS=240" &&
  [[ "${fs_store:A}" == "${box:A}/fs-checkout/q2-metal/data" ]] &&
  [[ "${fs_home:A}" == "${box:A}/fs-checkout/q2-metal/home" ]] &&
  [[ "${fs_logs:A}" == "${box:A}/fs-checkout/logs" ]] &&
  [[ "${fs_qlw:A}" == "${box:A}/fs-checkout" ]] &&
  [[ "${fs_qld:A}" == "${box:A}/fs-checkout/downloads" ]]'

print stale >"$box/fs-checkout/q2-metal/home/baseq2/q2pro.menu"
print updated >"$fs_app/Contents/Resources/q2pro.menu"
rm -f "$box/fs-checkout/logs/q2-metal.log" "$box/fs-checkout/q2-metal/home/baseq2/pics/hudfont/modern/conchars.png"
env -i PATH="$PATH" HOME="$HOME" APPLAUNCHER_NO_ALERT=1 APPLAUNCHER_PLAY=1 \
  Q2M_LAUNCH_ARGS="+set r_maxfps 125" Q2M_FPS_IN_ARGS=1 \
  "$fs_app/Contents/MacOS/launch" >/dev/null 2>&1
fs_play_125=$(cat "$box/fs-checkout/logs/q2-metal.log" 2>/dev/null || true)
ok "compiled applauncher leaves diagnostics off on normal handover" eval '
  line "$fs_play_125" "Q2M_STATS=<unset>" &&
  line "$fs_play_125" "Q2M_FLIP_TRACE=<unset>" &&
  ! line "$fs_play_125" "arg=developer"'
ok "play refreshes the menu for existing installs" cmp "$fs_app/Contents/Resources/q2pro.menu" "$box/fs-checkout/q2-metal/home/baseq2/q2pro.menu"
ok "play refreshes the HUD for existing installs" cmp "$fs_app/Contents/Resources/hud/pics/conchars.png" "$box/fs-checkout/q2-metal/home/baseq2/pics/hudfont/modern/conchars.png"
ok "compiled applauncher (b): APPLAUNCHER_PLAY=1 + Q2M_LAUNCH_ARGS=+set r_maxfps 125 + Q2M_FPS_IN_ARGS=1 passes 125 once before +exec quakeonmac.cfg" eval '
  bd=$(print -r -- "$fs_play_125" | sed -n "s/^kv:basedir=//p" | tail -1) &&
  [[ -n "$bd" && "${bd:A}" == "${box:A}/fs-checkout/q2-metal/data/own" ]] &&
  [[ "$(print -r -- "$fs_play_125" | grep -c "^arg=r_maxfps$")" == 1 ]] &&
  line "$fs_play_125" "kv:r_maxfps=125" &&
  [[ "$(print -r -- "$fs_play_125" | grep "^arg=" | tail -2)" == $'\''arg=+exec\narg=quakeonmac.cfg'\'' ]] &&
  [[ "$(grep "^=== " "$box/fs-checkout/logs/q2-metal.log" | tail -1)" == *" +set r_maxfps 125 +exec quakeonmac.cfg" ]]'

rm -f "$box/fs-checkout/logs/q2-metal.log"
env -i PATH="$PATH" HOME="$HOME" APPLAUNCHER_NO_ALERT=1 APPLAUNCHER_PLAY=1 \
  "$fs_app/Contents/MacOS/launch" >/dev/null 2>&1
fs_play_def=$(cat "$box/fs-checkout/logs/q2-metal.log" 2>/dev/null || true)
ok "compiled applauncher (c): without Q2M_FPS_IN_ARGS default 240 appears exactly once before +exec quakeonmac.cfg" eval '
  [[ "$(print -r -- "$fs_play_def" | grep -c "^arg=r_maxfps$")" == 1 ]] &&
  line "$fs_play_def" "kv:r_maxfps=240" &&
  [[ "$(print -r -- "$fs_play_def" | grep "^arg=" | tail -2)" == $'\''arg=+exec\narg=quakeonmac.cfg'\'' ]] &&
  [[ "$(grep "^=== " "$box/fs-checkout/logs/q2-metal.log" | tail -1)" == *" +set r_maxfps 240 +exec quakeonmac.cfg" ]]'

if (( portable )); then
feed_url="https://quake2.onmac.io/appcast.xml"
feed_key="AAAAbbbbCCCCdddd1234567890+/="
feed_app="$box/feed/Q2PROMetal.app"
ok "FirstStart bundle with feed + key writes Sparkle plist keys and feed lines" \
  env Q2M_APP="$feed_app" Q2M_FIRSTSTART="$fake_fs" Q2M_FEED_URL="$feed_url" Q2M_ED_PUBLIC_KEY="$feed_key" \
    zsh "$here/q2-metal.zsh" bundle-conf
feed_plist="$feed_app/Contents/Info.plist"
feed_conf="$feed_app/Contents/Resources/launcher.conf"
ok "feed Info.plist has all 6 Sparkle keys with automatic checks disabled" eval '
  [[ "$(pl SUFeedURL "$feed_plist")" == "$feed_url" ]] &&
  [[ "$(pl SUPublicEDKey "$feed_plist")" == "$feed_key" ]] &&
  grep -q "<key>SUEnableAutomaticChecks</key><false/>" "$feed_plist" &&
  grep -q "<key>SUVerifyUpdateBeforeExtraction</key><true/>" "$feed_plist" &&
  grep -q "<key>SUAllowsAutomaticUpdates</key><false/>" "$feed_plist" &&
  grep -q "<key>SUAutomaticallyUpdate</key><false/>" "$feed_plist"'
ok "feed launcher.conf has QOM_UPDATE_AVAILABLE, window-if, daily, and before daily-check" eval '
  grep -qxF "env QOM_UPDATE_AVAILABLE=\${Q2M_WORK}/../updates/quake2-native.available" "$feed_conf" &&
  grep -qxF "window-if \${QOM_UPDATE_AVAILABLE}" "$feed_conf" &&
  grep -qxF "daily \${Q2M_WORK}/../updates/quake2-native.checked|FirstStart --check-updates" "$feed_conf" &&
  grep -qxF "before \${APPLAUNCHER_FOLDER}/../Resources/scripts/q2-metal.zsh|daily-check|\${Q2M_WORK}/../updates/quake2-native.checked|\${APPLAUNCHER_FOLDER}/FirstStart" "$feed_conf"'
ok "feed without Q2M_ED_PUBLIC_KEY is rejected" eval '! env Q2M_APP="$box/badfeed1.app" Q2M_FIRSTSTART="$fake_fs" Q2M_FEED_URL="$feed_url" zsh "$here/q2-metal.zsh" bundle-conf'
ok "non-https Q2M_FEED_URL is rejected" eval '! env Q2M_APP="$box/badfeed2.app" Q2M_FIRSTSTART="$fake_fs" Q2M_FEED_URL="http://example.com/appcast.xml" Q2M_ED_PUBLIC_KEY="$feed_key" zsh "$here/q2-metal.zsh" bundle-conf'
ok "Q2M_FEED_URL with Q2M_FIRSTSTART=0 is rejected" eval '! env Q2M_APP="$box/badfeed3.app" Q2M_FIRSTSTART=0 Q2M_FEED_URL="$feed_url" Q2M_ED_PUBLIC_KEY="$feed_key" zsh "$here/q2-metal.zsh" bundle-conf'

app_mode_work="$box/app-mode-work"
app_mode_bundle="$app_mode_work/dist/Quake II Native.app"
ok "Q2M_BUNDLE=app uses the release identity (Quake II Native / cz.jandrly.quake2onmac)" \
  env Q2M_WORK="$app_mode_work" Q2M_BUNDLE=app Q2M_FIRSTSTART="$fake_fs" Q2M_FEED_URL="$feed_url" Q2M_ED_PUBLIC_KEY="$feed_key" \
    zsh "$here/q2-metal.zsh" bundle-conf
app_plist="$app_mode_bundle/Contents/Info.plist"
app_conf="$app_mode_bundle/Contents/Resources/launcher.conf"
ok "Q2M_BUNDLE=app writes dist/Quake II Native.app with release Info.plist keys, shared updates path, and zero host paths" eval '
  [[ -f "$app_plist" && -f "$app_conf" ]] &&
  [[ "$(pl CFBundleName "$app_plist")" == "Quake II Native" ]] &&
  [[ "$(pl CFBundleDisplayName "$app_plist")" == "Quake II Native" ]] &&
  [[ "$(pl CFBundleIdentifier "$app_plist")" == "cz.jandrly.quake2onmac" ]] &&
  [[ "$(pl CFBundleShortVersionString "$app_plist")" == "1.1.0" ]] &&
  [[ "$(pl CFBundleVersion "$app_plist")" == "1.1.0" ]] &&
  [[ "$(pl LSMinimumSystemVersion "$app_plist")" == "15.0" ]] &&
  [[ "$(pl CFBundleDevelopmentRegion "$app_plist")" == "en" ]] &&
  grep -q "<key>LSArchitecturePriority</key><array><string>arm64</string></array>" "$app_plist" &&
  grep -q "<key>NSHumanReadableCopyright</key>" "$app_plist" &&
  grep -qxF "env QOM_UPDATE_AVAILABLE=\${HOME}/Library/Caches/Quakes on Mac/updates/quake2-native.available" "$app_conf" &&
  no_host_paths "$app_mode_bundle"'

ok "scripts/release/quake2-native.zsh sources cleanly and matches the release identity and release_check contract" \
  zsh -c '
    set -euo pipefail
    repo=$1 mock_app=$2
    ROOT="$repo"
    source "$repo/scripts/release/quake2-native.zsh"
    [[ "$GAME" == "quake2-native" ]]
    [[ "$REPO" == "jdrly/onmac-io" ]]
    [[ "$TAG_PREFIX" == "quake2-v" ]]
    [[ "$APP_NAME" == "Quake II Native" ]]
    [[ "$BUNDLE_ID" == "cz.jandrly.quake2onmac" ]]
    [[ "$APP_VERSION" == "1.1.0" ]]
    [[ "$FEED_URL" == "https://quake2.onmac.io/appcast.xml" ]]
    [[ "$MACOS_MIN" == "15.0" ]]
    [[ "$NEEDS_COMPONENTS" == "0" ]]
    [[ "$ENTITLEMENTS_APP" == "0" ]]
    for fn in release_build release_commit release_macho release_check release_verify_signed; do
      (( $+functions[$fn] ))
    done
    mkdir -p "$mock_app/Contents/MacOS/baseq2" "$mock_app/Contents/Resources"
    print -r -- "stub" >"$mock_app/Contents/MacOS/q2pro"
    print -r -- "stub" >"$mock_app/Contents/MacOS/baseq2/gamearm64.dylib"
    print -r -- "MTLB" >"$mock_app/Contents/Resources/q2pro.metallib"
    print -r -- "menu" >"$mock_app/Contents/Resources/q2pro.menu"
    print -r -- "car" >"$mock_app/Contents/Resources/Assets.car"
    print -r -- "icns" >"$mock_app/Contents/Resources/AppIcon.icns"
    print -r -- "q2pro r3834" >"$mock_app/Contents/Resources/VERSION"
    print -r -- "commit deadbeef" >>"$mock_app/Contents/Resources/VERSION"
    [[ "$(release_commit "$mock_app")" == "deadbeef" ]]
    machos=("${(@f)$(release_macho "$mock_app")}")
    [[ "${machos[*]}" == "Contents/MacOS/baseq2/gamearm64.dylib Contents/MacOS/q2pro Contents/MacOS/FirstStart Contents/Frameworks/libopenal.1.dylib" ]]
    licences="$mock_app/Contents/Resources/Licenses"
    mkdir -p "$licences"
    for f in $LICENSES; do print stub >"$licences/$f"; done
    audio="$mock_app/Contents/Frameworks/libopenal.1.dylib"
    mkdir -p "${audio:h}"
    print stub >"$audio"
    arch=arm64 dep=/usr/lib/libSystem.B.dylib
    lipo() { [[ -s "$2" ]] && print "$arch"; }
    otool() {
      if [[ "$2" == "$audio" ]]; then
        print -rl -- "$audio:" "@rpath/libopenal.1.dylib"
        [[ "$1" != -L ]] || print " $dep (compatibility version 1.0.0)"
      else
        print " /usr/lib/libcurl.4.dylib (compatibility version 7.0.0)"
      fi
    }
    wrong=$(release_check "$mock_app")
    [[ -z "$wrong" ]]
    dep=/opt/homebrew/lib/libother.dylib
    [[ "$(release_check "$mock_app")" == *"invalid or missing Contents/Frameworks/libopenal.1.dylib"* ]]
    dep=/usr/lib/libSystem.B.dylib arch="x86_64 arm64"
    [[ "$(release_check "$mock_app")" == *"invalid or missing Contents/Frameworks/libopenal.1.dylib"* ]]
    rm "$audio" "$licences/OpenAL-Soft-LGPL.txt"
    wrong=$(release_check "$mock_app")
    [[ "$wrong" == *"Frameworks/libopenal.1.dylib"* && "$wrong" == *"Licenses/OpenAL-Soft-LGPL.txt"* ]]
    otool() { print " /opt/homebrew/lib/libcurl.4.dylib (compatibility version 7.0.0)"; }
    rm "$licences/RussoOne-OFL.txt" "$mock_app/Contents/Resources/hud/themes/tech/num_5.png"
    rm "$mock_app/Contents/Resources/hud/sound/weapons/marker.wav"
    rm "$licences/SDL2-LICENSE.txt" "$mock_app/Contents/Resources/hud/pics"/{anum_minus.png,ch18.png,ch27.svg,marker.png,w_bfg.png,inventory.png}
    wrong=$(release_check "$mock_app")
    [[ "$wrong" == *"hud/pics/anum_minus.png"* && "$wrong" == *"Licenses/SDL2-LICENSE.txt"* && "$wrong" == *"/usr/lib/libcurl.4.dylib"* &&
       "$wrong" == *"hud/themes/tech/num_5.png"* && "$wrong" == *"Licenses/RussoOne-OFL.txt"* &&
       "$wrong" == *"hud/sound/weapons/marker.wav"* &&
       "$wrong" == *"hud/pics/ch18.png"* && "$wrong" == *"hud/pics/ch27.svg"* && "$wrong" == *"hud/pics/marker.png"* &&
       "$wrong" == *"hud/pics/w_bfg.png"* && "$wrong" == *"hud/pics/inventory.png"* ]]
    print -r -- "bad" >"$mock_app/Contents/MacOS/libglmt.dylib"
    bad_wrong=$(release_check "$mock_app")
    [[ "$bad_wrong" == *"forbidden glmt"* ]]
    rm -f "$mock_app/Contents/MacOS/libglmt.dylib"
  ' _ "$repo" "$app_mode_bundle"

ok "release_build takes Sparkle from the shared cache and ignores an ambient Q2M_WORK" zsh -c '
  set -euo pipefail
  source "$1/scripts/release/quake2-native.zsh"
  ROOT="$2/root" SHARED="$2/shared"
  export Q2M_WORK="$2/ambient"
  mkdir -p "$ROOT/scripts"
  print -rl -- "#!/bin/sh" "echo \"\$Q2M_WORK|\$Q2M_SPARKLE|\$*\"" >"$ROOT/scripts/q2-metal.zsh"
  chmod +x "$ROOT/scripts/q2-metal.zsh"
  sparkle_dir() { print -r -- "$1/Sparkle"; }
  [[ "$(release_build "$2/Test.app" "$2/work")" == "$2/work/q2-metal|$2/shared/.cache/Sparkle|build" ]]
' _ "$repo" "$box/release-build"

ok "release_verify_signed rejects codesign failures, unreadable output and entitlements" zsh -c '
  set -euo pipefail
  source "$1/scripts/release/quake2-native.zsh"
  app="$2/Signed.app/Contents"
  mkdir -p "$app/MacOS/baseq2" "$app/Frameworks"
  touch "$app/MacOS"/{q2pro,launch,FirstStart} "$app/MacOS/baseq2/gamearm64.dylib" "$app/Frameworks/libopenal.1.dylib"
  signed="" rc=0
  codesign() { [[ "$1" == --verify ]] || { print -rn -- "$signed"; return $rc; }; }
  release_verify_signed "${app:h}"
  signed="<?xml version=\"1.0\"?><plist version=\"1.0\"><dict/></plist>"
  release_verify_signed "${app:h}"
  signed="<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>com.apple.security.get-task-allow</key><true/></dict></plist>"
  ! release_verify_signed "${app:h}"
  signed="unexpected output"
  ! release_verify_signed "${app:h}"
  signed="" rc=1
  ! release_verify_signed "${app:h}"
' _ "$repo" "$box/release-signed"

ok "release-native.zsh validates feeds, TAG_PREFIX defaults, URL_PREFIX, and prefix-scoped draft version checks" \
  zsh -c '
    set -euo pipefail
    rel_script=$1 scratch=$2
    zsh -n "$rel_script"
    for fn in release_valid_feed_url release_tag_name release_url_prefix release_latest_for_prefix release_version_newer; do
      eval "$(sed -n "/^${fn}()/,/^}/p" "$rel_script")"
    done

    release_valid_feed_url "https://quake2.onmac.io/appcast.xml" "jdrly/onmac-io" "quake2-v"
    release_valid_feed_url "https://quake-live.onmac.io/appcast.xml" "jdrly/onmac-io" "quake-live-v"
    release_valid_feed_url "https://q.onmac.io/appcast.xml" "jdrly/onmac-io" "q-v"
    release_valid_feed_url "https://github.com/jdrly/quake3-on-mac/releases/latest/download/appcast.xml" "jdrly/quake3-on-mac" "v"
    ! release_valid_feed_url "https://github.com/jdrly/onmac-io/releases/latest/download/appcast.xml" "jdrly/onmac-io" "quake2-v"
    ! release_valid_feed_url "https://quake3.onmac.io/appcast.xml" "jdrly/onmac-io" "quake2-v"
    ! release_valid_feed_url "https://quake2.onmac.io/appcast.xml" "jdrly/onmac-io" "v"
    ! release_valid_feed_url "https://quake2.onmac.io/appcast.xml" "jdrly/onmac-io" "quake2"
    for bad_feed in \
      "http://quake2.onmac.io/appcast.xml" \
      "https://github.com/other/repo/releases/latest/download/appcast.xml" \
      "https://evil.example/appcast.xml" \
      "https://quake2.onmac.io.evil.example/appcast.xml" \
      "https://a.b.onmac.io/appcast.xml" \
      "https://-quake2.onmac.io/appcast.xml" \
      "https://quake2-.onmac.io/appcast.xml" \
      "https://.onmac.io/appcast.xml" \
      "https://QUAKE2.onmac.io/appcast.xml" \
      "https://quake2.onmac.io/other.xml" \
      "https://quake2.onmac.io/appcast.xml?x=1"; do
      ! release_valid_feed_url "$bad_feed" "jdrly/onmac-io" "quake2-v"
      ! release_valid_feed_url "$bad_feed" "jdrly/onmac-io" "v"
    done

    [[ "$(release_tag_name "v" "1.0.0")" == "v1.0.0" ]]
    [[ "$(release_url_prefix "jdrly/quake3-on-mac" "v" "1.0.0")" == "https://github.com/jdrly/quake3-on-mac/releases/download/v1.0.0/" ]]
    [[ "$(release_tag_name "quake2-v" "1.0.0")" == "quake2-v1.0.0" ]]
    [[ "$(release_url_prefix "jdrly/onmac-io" "quake2-v" "1.0.0")" == "https://github.com/jdrly/onmac-io/releases/download/quake2-v1.0.0/" ]]

    mkdir -p "$scratch/bin"
    cat >"$scratch/bin/gh" <<'\''GH'\''
#!/bin/sh
if [ "${MOCK_GH_FAIL:-0}" = 1 ]; then
  echo "network error" >&2
  exit 1
fi
cat <<'\''JSON'\''
[
  {"tagName":"quake1-v2.0.0","isDraft":false,"isPrerelease":false},
  {"tagName":"quake2-v9.0.0","isDraft":true,"isPrerelease":false},
  {"tagName":"quake2-v8.0.0","isDraft":false,"isPrerelease":true},
  {"tagName":"quake2-v1.9.0","isDraft":false,"isPrerelease":false},
  {"tagName":"quake2-v1.10.0","isDraft":false,"isPrerelease":false},
  {"tagName":"quake2-v1.2.0","isDraft":false,"isPrerelease":false},
  {"tagName":"quake2-v-notes","isDraft":false,"isPrerelease":false},
  {"tagName":"v1.2.0","isDraft":false,"isPrerelease":false}
]
JSON
GH
    chmod +x "$scratch/bin/gh"
    PATH="$scratch/bin:$PATH"

    latest_q2=$(release_latest_for_prefix "jdrly/onmac-io" "quake2-v")
    [[ "$latest_q2" == "quake2-v1.10.0" ]]
    release_version_newer "$latest_q2" "quake2-v" "1.10.1"
    release_version_newer "$latest_q2" "quake2-v" "2.0.0"
    ! release_version_newer "$latest_q2" "quake2-v" "1.10.0"
    ! release_version_newer "$latest_q2" "quake2-v" "1.9.0"

    latest_legacy=$(release_latest_for_prefix "jdrly/quake3-on-mac" "v")
    [[ "$latest_legacy" == "v1.2.0" ]]
    release_version_newer "$latest_legacy" "v" "1.2.1"
    ! release_version_newer "$latest_legacy" "v" "1.2.0"
    ! release_version_newer "$latest_legacy" "v" "1.1.0"

    latest_empty=$(release_latest_for_prefix "jdrly/onmac-io" "quake3-v")
    [[ -z "$latest_empty" ]]
    release_version_newer "$latest_empty" "quake3-v" "1.0.0"

    ! MOCK_GH_FAIL=1 release_latest_for_prefix "jdrly/onmac-io" "quake2-v"
  ' _ "$shared/scripts/release-native.zsh" "$box/release-native-unit"

ok "release-native.zsh accepts Q2 monorepo config, Q3/QL legacy configs, and rejects bad feed/tag configs" \
  zsh -c '
    set -euo pipefail
    rel_script=$1 q2_root=$2 scratch=$3
    mkdir -p "$scratch/bin"
    cat >"$scratch/bin/uname" <<'\''UNAME'\''
#!/bin/sh
if [ "$1" = "-m" ]; then echo x86_64; else echo Linux; fi
UNAME
    chmod +x "$scratch/bin/uname"

    out=$(PATH="$scratch/bin:$PATH" RELEASE_ROOT="$q2_root" zsh "$rel_script" quake2-native 2>&1 || true)
    [[ "$out" == *"Apple Silicon Mac"* ]]

    q3_root="${q2_root:h}/quake3"
    if [[ -f "$q3_root/scripts/release/quake3-native.zsh" ]]; then
      out=$(PATH="$scratch/bin:$PATH" RELEASE_ROOT="$q3_root" zsh "$rel_script" quake3-native 2>&1 || true)
      [[ "$out" == *"Apple Silicon Mac"* ]]
    fi
    ql_root="${q2_root:h}/quake-live"
    if [[ -f "$ql_root/scripts/release/quakelive-native.zsh" ]]; then
      out=$(PATH="$scratch/bin:$PATH" RELEASE_ROOT="$ql_root" zsh "$rel_script" quakelive-native 2>&1 || true)
      [[ "$out" == *"Apple Silicon Mac"* ]]
    fi

    bad_root="$scratch/bad-root"
    mkdir -p "$bad_root/scripts/release" "$bad_root/release"
    print -r -- "## Test 1.0.0" >"$bad_root/release/notes.md"
    cat >"$bad_root/scripts/release/badfeed.zsh" <<'\''CFG'\''
REPO=jdrly/onmac-io
TAG_PREFIX=quake2-v
APP_NAME="Test App"
BUNDLE_ID=cz.jandrly.test
APP_VERSION=1.0.0
FEED_URL=https://evil.example/appcast.xml
NOTES=release/notes.md
release_build() { :; }
release_commit() { :; }
release_macho() { :; }
release_check() { :; }
CFG
    out=$(PATH="$scratch/bin:$PATH" RELEASE_ROOT="$bad_root" zsh "$rel_script" badfeed 2>&1 || true)
    [[ "$out" == *"the feed (https://evil.example/appcast.xml)"* ]]

    sed "s|https://evil.example/appcast.xml|https://quake3.onmac.io/appcast.xml|" "$bad_root/scripts/release/badfeed.zsh" >"$bad_root/scripts/release/wronggame.zsh"
    out=$(PATH="$scratch/bin:$PATH" RELEASE_ROOT="$bad_root" zsh "$rel_script" wronggame 2>&1 || true)
    [[ "$out" == *"the feed (https://quake3.onmac.io/appcast.xml)"* ]]

    sed "s|https://evil.example/appcast.xml|https://github.com/jdrly/onmac-io/releases/latest/download/appcast.xml|" "$bad_root/scripts/release/badfeed.zsh" >"$bad_root/scripts/release/latestmono.zsh"
    out=$(PATH="$scratch/bin:$PATH" RELEASE_ROOT="$bad_root" zsh "$rel_script" latestmono 2>&1 || true)
    [[ "$out" == *"the feed (https://github.com/jdrly/onmac-io/releases/latest/download/appcast.xml)"* ]]

    cat >"$bad_root/scripts/release/badtag.zsh" <<'\''CFG'\''
REPO=jdrly/onmac-io
TAG_PREFIX="bad/prefix"
APP_NAME="Test App"
BUNDLE_ID=cz.jandrly.test
APP_VERSION=1.0.0
FEED_URL=https://quake2.onmac.io/appcast.xml
NOTES=release/notes.md
release_build() { :; }
release_commit() { :; }
release_macho() { :; }
release_check() { :; }
CFG
    out=$(PATH="$scratch/bin:$PATH" RELEASE_ROOT="$bad_root" zsh "$rel_script" badtag 2>&1 || true)
    [[ "$out" == *"TAG_PREFIX is invalid"* ]]

    sed "s|bad/prefix|-bad|" "$bad_root/scripts/release/badtag.zsh" >"$bad_root/scripts/release/dashtag.zsh"
    out=$(PATH="$scratch/bin:$PATH" RELEASE_ROOT="$bad_root" zsh "$rel_script" dashtag 2>&1 || true)
    [[ "$out" == *"TAG_PREFIX is invalid"* ]]
  ' _ "$shared/scripts/release-native.zsh" "$repo" "$box/release-native-e2e"

ok "VERSION uses staged Sparkle version ahead of the release pin" zsh -ec '
  Q2M_APP=$1 Q2M_APP_RES="$1/Contents/Resources" ROOT=$2
  Q2M_RELEASE=0 Q2PRO_COMMIT=dev SDL2_VERSION=test
  fw="$1/Contents/Frameworks/Sparkle.framework/Resources"
  mkdir -p "$fw"
  print -r -- "<plist version=\"1.0\"><dict><key>CFBundleShortVersionString</key><string>9.8.7</string></dict></plist>" >"$fw/Info.plist"
  eval "$(sed -n "/^write_version()/,/^}/p" "$ROOT/scripts/q2-metal.zsh")"
  write_version
  grep -qx "sparkle 9.8.7" "$Q2M_APP_RES/VERSION"
' _ "$fs_app" "$repo"
fi

cp "$box/q2pro.stand-in" "$q2m_app/Contents/MacOS/q2pro"
chmod +x "$q2m_app/Contents/MacOS/q2pro"

nodata_app="$box/nodata/q2-metal/Q2PROMetal.app"
Q2M_FIRSTSTART=0 Q2M_WORK="$box/nodata/q2-metal" Q2M_APP="$nodata_app" zsh "$here/q2-metal.zsh" bundle-conf >/dev/null
cp "$box/q2pro.stand-in" "$nodata_app/Contents/MacOS/q2pro"
chmod +x "$nodata_app/Contents/MacOS/q2pro"
out=$(env -i PATH="$PATH" HOME="$HOME" APPLAUNCHER_NO_ALERT=1 "$nodata_app/Contents/MacOS/launch" 2>&1); rc=$?
ok "missing pak0.pak refuses start with exit 1" eval '(( rc == 1 )) && [[ "$out" == *"baseq2/pak0.pak"* ]]'

rm -rf "$QL_WORK/logs"
env -i PATH="$PATH" HOME="$HOME" APPLAUNCHER_NO_ALERT=1 "$q2m_app/Contents/MacOS/launch" >/dev/null 2>&1
lout=$(cat "$QL_WORK/logs/q2-metal.log" 2>/dev/null || true)
ok "launch fallback: Q2M_PRESENT=async" line "$lout" "Q2M_PRESENT=async"
ok "launch fallback: Q2M_ONE_ON_ITS_WAY=1" line "$lout" "Q2M_ONE_ON_ITS_WAY=1"
ok "launch fallback: SDL_VIDEO_MAC_FULLSCREEN_SPACES=1" line "$lout" "SDL_SPACES=1"
ok "launch fallback: basedir resolves to work/q2/data/current" eval '
  bd=$(print -r -- "$lout" | sed -n "s/^kv:basedir=//p" | tail -1)
  [[ -n "$bd" && "${bd:A}" == "${q2_work:A}/data/demo" ]]'
ok "launch fallback: vid_modelist desktop, fullscreen 1, swapinterval 0, maxfps 240, exec quakeonmac.cfg" eval '
  line "$lout" "kv:vid_modelist=desktop" &&
  line "$lout" "kv:vid_fullscreen=1" &&
  line "$lout" "kv:gl_swapinterval=0" &&
  line "$lout" "kv:r_maxfps=240" &&
  line "$lout" "kv:+exec=quakeonmac.cfg"'

mkdir -p "$q2m_work/data/own/baseq2"
make_pak "$q2m_work/data/own/baseq2/pak0.pak" valid 512
ln -s "$q2m_work/data/own" "$q2m_work/data/current"
rm -f "$QL_WORK/logs/q2-metal.log"
env -i PATH="$PATH" HOME="$HOME" APPLAUNCHER_NO_ALERT=1 "$q2m_app/Contents/MacOS/launch" >/dev/null 2>&1
sout=$(cat "$QL_WORK/logs/q2-metal.log" 2>/dev/null || true)
ok "Q2M_STORE/current wins over work/q2 fallback" eval '
  bd=$(print -r -- "$sout" | sed -n "s/^kv:basedir=//p" | tail -1)
  [[ -n "$bd" && "${bd:A}" == "${q2m_work:A}/data/own" ]]'

handed="$box/handed folder"
mkdir -p "$handed/data dir/baseq2" "$handed/log dir"
make_pak "$handed/data dir/baseq2/pak0.pak" valid 512
env -i PATH="$PATH" HOME="$HOME" APPLAUNCHER_NO_ALERT=1 \
  "Q2M_DATA=$handed/data dir" "Q2M_HOME=$handed/home dir" "QOM_LOGS=$handed/log dir" \
  "$q2m_app/Contents/MacOS/launch" +connect 192.0.2.1:27910 >/dev/null 2>&1
hout=$(cat "$handed/log dir/q2-metal.log" 2>/dev/null || true)
ok "handed over Q2M_DATA wins" line "$hout" "kv:basedir=$handed/data dir"
ok "handed over Q2M_HOME wins" line "$hout" "kv:homedir=$handed/home dir"
ok "caller args appended last" eval '[[ "$(grep "^=== " "$handed/log dir/q2-metal.log" | tail -1)" == *" +exec quakeonmac.cfg +connect 192.0.2.1:27910" ]]'

if (( portable )); then
q2m_par="$box/parity-q2m"
ok "q2-metal.zsh home runs in sandbox Q2M_WORK" env Q2M_WORK="$q2m_par" Q2M_WINDOW=1920x1080 QOM_LOGS="$box/parity-logs" zsh "$here/q2-metal.zsh" home

seed="$q2m_par/home/baseq2/config.cfg"
is "seed records Starter" "$(Q2M_WORK="$q2m_par" zsh "$here/q2-metal.zsh" prefs get config_preset)" starter
for setting in 'ch_red "1"' 'ch_green "1"' 'ch_blue "1"' 'crosshair "1"' 'cl_railtrail_type "2"' 's_mixahead "0.08"' \
               'gl_brightness "0.15"' 'vid_gamma "0.80"' 'gl_brightskin "1"' 'gl_anisotropy "16"' 'gl_multisamples "4"' \
               's_enable "2"' 'al_hrtf "2"' 's_ambient "2"' 'ui_colorservers "1"' 'ui_hide_bots "1"' \
               'cl_maxfps "125"' 'cl_maxpackets "125"' 'rate "25000"' 'cl_http_downloads "1"' 'allow_download "1"' 'sensitivity "2.60"' 'fov "110"'; do
  ok "fresh home seeds $setting" grep -qxF "seta $setting" "$seed"
done
ok "fresh home seeds weapon and zoom binds" eval 'grep -qxF "bind r \"use Railgun\"" "$seed" && grep -qxF "bind MOUSE2 \"+qzoom\"" "$seed"'
cfg_q2m=$(grep -v '^//' "$q2m_par/home/baseq2/quakeonmac.cfg")
ok "first-start quakeonmac.cfg has sensitivity 2.60, m_yaw/m_pitch 0.022, fov 110, zoom alias" eval '
  print -r -- "$cfg_q2m" | grep -qxF "set sensitivity 2.60" &&
  print -r -- "$cfg_q2m" | grep -qxF "set m_yaw 0.022" &&
  print -r -- "$cfg_q2m" | grep -qxF "set m_pitch 0.022" &&
  print -r -- "$cfg_q2m" | grep -qxF "set fov 110" &&
  print -r -- "$cfg_q2m" | grep -qxF "tempalias +qzoom qz_in" &&
  print -r -- "$cfg_q2m" | grep -qxF "bind MOUSE2 +qzoom"'

ok "quakeonmac.cfg defines every launcher alias with tempalias" eval '
  ! print -r -- "$cfg_q2m" | grep -qE "(^|[;\" ])alias " &&
  [[ "$(print -r -- "$cfg_q2m" | awk "/^tempalias / {print \$2}" | paste -sd" " -)" \
    == "qz_none qz_in qz_out +qzoom -qzoom menu_savegame menu_loadgame menu_keys menu_startserver menu_quit" ]] &&
  print -r -- "$cfg_q2m" | grep -qF "; tempalias +qzoom qz_none; tempalias -qzoom qz_out\"" &&
  print -r -- "$cfg_q2m" | grep -qF "; tempalias +qzoom qz_in; tempalias -qzoom qz_none\""'

ok "fresh FirstStart launch keeps Default FOV after +exec quakeonmac.cfg" eval '
  Q2M_WORK="$q2m_par" Q2M_WINDOW=1920x1080 zsh "$here/q2-metal.zsh" apply-defaults default &&
  grep -qxF "seta fov \"90\"" "$seed" &&
  ! grep -q "^set fov " "$q2m_par/home/baseq2/quakeonmac.cfg"'

printf 'seta sensitivity "3.5"\nseta fov "100"\n' >"$box/parity-config.cfg"
cp "$box/parity-config.cfg" "$seed"
env Q2M_WORK="$q2m_par" Q2M_WINDOW=1920x1080 QOM_LOGS="$box/parity-logs" zsh "$here/q2-metal.zsh" home >/dev/null
ok "home preserves existing config byte for byte" cmp -s "$seed" "$box/parity-config.cfg"
cfg_q2m_next=$(grep -v '^//' "$q2m_par/home/baseq2/quakeonmac.cfg")
ok "subsequent-start quakeonmac.cfg does not reset user sensitivity or fov" eval '! print -r -- "$cfg_q2m_next" | grep -qE "^set (sensitivity|fov) "'
ok "patch 0002 defaults m_raw to 1" grep -qF 'Cvar_Get("m_raw", "1", CVAR_ARCHIVE)' "$repo/patches/q2pro-metal/0002-sdl-raw-mouse-macos.patch"

ext_src="$box/external-src"
mkdir -p "$ext_src"
git -C "$ext_src" init --quiet
print -r -- "do-not-wipe" >"$ext_src/sentinel.txt"
ext_out=$(Q2M_SRC="$ext_src" zsh "$here/q2-metal.zsh" fetch 2>&1); ext_rc=$?
ok "Q2M_SRC outside Q2M_WORK is refused without Q2M_ALLOW_EXTERNAL_SRC=1" eval '
  (( ext_rc != 0 )) &&
  [[ "$ext_out" == *"Q2M_ALLOW_EXTERNAL_SRC=1"* ]] &&
  [[ "$(<"$ext_src/sentinel.txt")" == "do-not-wipe" ]]'

rm -rf "$ext_src/.git"
ok "external override still protects a non-repository" eval '
  ! env Q2M_ALLOW_EXTERNAL_SRC=1 Q2M_SRC="$ext_src" GIT_ALLOW_PROTOCOL=file zsh "$here/q2-metal.zsh" fetch &&
  [[ "$(<"$ext_src/sentinel.txt")" == "do-not-wipe" ]]'

verify_scopes() (
  set -e
  mkdir -p "$box/scopes"/{scripts,docs,app,q2mtl}
  cd "$box/scopes"
  cp "$here/q2-metal.zsh" scripts/ && cp "$shared/scripts"/{common,platform}.zsh scripts/
  git init -q
  git add scripts
  git -c user.name=test -c user.email=test@example.com commit -qm base
  touch docs/test.md
  git add docs
  git -c user.name=test -c user.email=test@example.com commit -qm docs
  plan() { zsh scripts/q2-metal.zsh verify --scope auto --base HEAD~ --dry-run; }
  local out
  out=$(plan)
  [[ "$out" == *"scopes: docs"* && "$out" != *" build"* ]] || exit 1
  sed 's/dm=0 cooperative=0 count=4/dm=0 cooperative=0 count=3/' "$here/q2-metal.zsh" >scripts/q2-metal.zsh
  out=$(plan)
  [[ "$out" == *"scripts/q2-metal.zsh bot-check"* ]] || exit 1
  git restore scripts/q2-metal.zsh
  touch app/test.swift
  git add app
  out=$(plan)
  [[ "$out" == *"scopes: launcher"* && "$out" != *"build --no-install"* ]] || exit 1
  git reset -q HEAD -- app
  rm app/test.swift
  touch q2mtl/test.c
  out=$(plan)
  [[ "$out" == *"build --no-install"* && "$out" == *bot-check* && "$out" != *q2native* ]] || exit 1
  touch app/test.swift
  out=$(plan)
  [[ "$out" == *"scopes:"*launcher* && "$out" == *bot-check* && ! -d work ]]
)
ok "auto dry-run combines committed docs, staged launcher and untracked renderer changes" verify_scopes

nested_scopes() (
  set -e
  root="$box/nested scopes"
  mkdir -p "$root/games"/{quake2/{scripts,docs,q2mtl},shared/scripts,quake/scripts}
  cd "$root/games/quake2"
  cp "$here/q2-metal.zsh" scripts/ && cp "$shared/scripts"/{common,platform}.zsh ../shared/scripts/
  git init -q "$root"
  git add ..
  git -c user.name=test -c user.email=test@example.com commit -qm base
  git update-ref refs/remotes/origin/main HEAD
  plan() { zsh scripts/q2-metal.zsh verify --scope auto --dry-run; }
  local out
  touch ../quake/scripts/other.zsh docs/test.md
  git add ..
  git -c user.name=test -c user.email=test@example.com commit -qm docs
  out=$(plan)
  [[ "$out" == *"scopes: docs"* && "$out" != *" build"* ]] || exit 1
  touch q2mtl/test.c
  out=$(plan)
  [[ "$out" == *"build --no-install"* && "$out" == *bot-check* ]] || exit 1
  rm q2mtl/test.c
  touch ../shared/scripts/sparkle.zsh
  out=$(plan)
  [[ "$out" == *"scopes:"*release* ]]
)
ok "auto dry-run defaults to origin/main and maps monorepo paths to scopes" nested_scopes

ok "display_shape reads the main display once and keeps it" zsh -ec '
  eval "$(sed -n -e "/^native_resolution()/,/^}/p" -e "/^display_shape()/,/^}/p" "$1/q2-metal.zsh")"
  mkdir -p "$2/baseq2"
  system_profiler() {
    print -rl -- "  Built-in:" "    Resolution: 3456 x 2234 Retina" \
      "  Studio:" "    Resolution: 5120 x 2880 Retina" "    UI Looks like: 2560 x 1440 @ 60.00Hz" "    Main Display: Yes"
  }
  [[ "$(display_shape "$2")" == 5120x2880 ]]
  system_profiler() { return 1; }
  [[ "$(display_shape "$2")" == 5120x2880 ]]
' _ "$here" "$box/display"

ok "ab releases the build lock when a run dies" zsh -c '
  eval "$(sed -n -e "/^AB_LOCK_HELD=/p" -e "/^cleanup_ab_lock()/,/^}/p" -e "/^run_ab()/,/^}\$/p" "$1/q2-metal.zsh")"
  mkdir -p "$2/glmt.app/Contents/MacOS"
  touch "$2/glmt.app/Contents/MacOS"/{q2pro,libglmt.dylib}
  chmod +x "$2/glmt.app/Contents/MacOS/q2pro"
  WORK="$2" Q2M_WORK="$2" Q2M_BUILD_LOCK="$2/lock"
  die() { exit 1; }
  mac_only() { :; }; need_bundle() { :; }; need_data() { :; }; no_game_running() { :; }; hash_tree() { :; }
  say() { [[ -d "$Q2M_BUILD_LOCK" ]] && touch "$WORK/locked"; exit 1; }
  set -euo pipefail
  ( run_ab --glmt-app "$2/glmt.app" ) && exit 1
  [[ -e "$2/locked" && ! -e "$2/lock" ]]
' _ "$here" "$box/ab-lock"

restart_err=$(Q2M_WORK="$box/restart" zsh "$here/q2-metal.zsh" restart-test 1 2>&1)
ok "restart-test refuses fewer than 2 restarts" eval '[[ "$restart_err" == *"at least 2 restarts"* ]]'

ab_box="$box/ab-fixture"
mkdir -p "$ab_box"
for r in 1 2 3 4 5; do
  cat >"$ab_box/run_${r}_q2_metal.log" <<EOF
q2m: stats fps=1800.0 frame_p99=0.6${r}ms gpu_avg=0.4${r}ms gpu_p99=0.8${r}ms alloc=134217728
631 frames, 0.3 seconds: 185${r}.0 fps
q2m: shutdown complete threads=0 alloc=134217728 frames=631 pso_after_frame1=0 invalid=0
EOF
  cat >"$ab_box/run_${r}_glmt.log" <<EOF
631 frames, 0.5 seconds: 120${r}.0 fps
EOF
  cat >"$ab_box/run_${r}_glmt_driver.log" <<EOF
glmt: frame ms: median 0.8${r}, 99% 1.6${r}, worst 2.10
EOF
done
print -r -- "q2m: init complete alloc=209715200" >"$ab_box/probe_memoryless_0.log"
print -r -- "q2m: init complete alloc=166000000" >"$ab_box/probe_memoryless_1.log"
print -r -- "q2m: pso core=166 ms=180.50 created=166 cached=0 failed=0 samples=1 archive=off" >"$ab_box/probe_archive_off.log"
print -r -- "q2m: pso core=166 ms=195.20 created=166 cached=0 failed=0 samples=1 archive=saved" >"$ab_box/probe_archive_cold.log"
print -r -- "q2m: pso core=166 ms=14.10 created=166 cached=0 failed=0 samples=1 archive=hit" >"$ab_box/probe_archive_warm.log"
cat >"$ab_box/meta.json" <<EOF
{
  "demo": "q2demo1",
  "size": "3840x2160",
  "runs": 5,
  "arms": ["q2_metal", "glmt"],
  "glmt_sha256_before": "$q2_hash_before",
  "glmt_sha256_after": "$q2_hash_before"
}
EOF

ab_out=$(zsh "$here/q2-metal.zsh" ab --parse-dir "$ab_box" 2>&1); ab_rc=$?
ok "ab --parse-dir succeeds and writes summary.json" eval '
  (( ab_rc == 0 )) &&
  [[ -f "$ab_box/summary.json" ]] &&
  [[ "$ab_out" == *"Frame p99"* ]] &&
  [[ "$ab_out" == *"Memoryless depth:"* ]] &&
  [[ "$ab_out" == *"Binary archive PSO core:"* ]] &&
  [[ "$ab_out" == *"glmt Q2PRO.app SHA-256 unchanged: $q2_hash_before"* ]]'
ok "ab --parse-dir keeps glmt frame_p99 separate from GPU columns" python3 -I -c '
import json, sys
s = json.load(open(sys.argv[1]))
assert s["arms"]["q2_metal"]["frame_p99_ms_median"] == 0.63
assert s["arms"]["q2_metal"]["gpu_avg_ms_median"] == 0.43
assert s["arms"]["glmt"]["frame_p99_ms_median"] == 1.63
assert s["arms"]["glmt"]["gpu_avg_ms_median"] is None
assert s["arms"]["glmt"]["gpu_p99_ms_median"] is None
' "$ab_box/summary.json"

cat >"$ab_box/meta.json" <<EOF
{
  "demo": "q2demo1",
  "size": "3840x2160",
  "runs": 5,
  "arms": ["q2_metal", "glmt"],
  "glmt_sha256_before": "$q2_hash_before",
  "glmt_sha256_after": "0000000000000000000000000000000000000000000000000000000000000000"
}
EOF
ok "ab --parse-dir fails on glmt SHA-256 mismatch" eval '! zsh "$here/q2-metal.zsh" ab --parse-dir "$ab_box"'
fi

if [[ "$(uname -s)" == Darwin ]]; then
  open_log="$box/open.args"
  cat >"$box/fake-open" <<'OPEN'
#!/bin/sh
printf '%s\n' "$@" >"$OPEN_LOG"
OPEN
  chmod +x "$box/fake-open"
  ok "macOS play invokes open -n -a Q2PROMetal.app with Launch Services env" env OPEN_LOG="$open_log" Q2M_TEST_OPEN="$box/fake-open" Q2M_STATS=500 Q2M_FLIP_TRACE=stale zsh "$here/q2-metal.zsh" play +map demo1
  open_out=$(cat "$open_log" 2>/dev/null || true)
  ok "macOS play passes -n -a bundle, Q2M_PRESENT=async, and caller args" eval '
    line "$open_out" "-n" &&
    line "$open_out" "-a" &&
    line "$open_out" "$q2m_app" &&
    line "$open_out" "Q2M_PRESENT=async" &&
    line "$open_out" "+map" &&
    line "$open_out" "demo1"'
  ok "macOS play excludes inherited diagnostics" eval '
    [[ "$open_out" != *Q2M_STATS=* && "$open_out" != *Q2M_FLIP_TRACE=* ]] &&
    ! line "$open_out" "developer"'
  ok "macOS debug enables stats, flip trace, Metal HUD and developer mode" eval '
    env OPEN_LOG="$open_log" Q2M_TEST_OPEN="$box/fake-open" zsh "$here/q2-metal.zsh" debug &&
    dbg_out=$(cat "$open_log") &&
    line "$dbg_out" "MTL_HUD_ENABLED=1" &&
    line "$dbg_out" "Q2M_STATS=250" &&
    line "$dbg_out" "Q2M_FLIP_TRACE=$QL_WORK/logs/q2-flip-trace.log" &&
    line "$dbg_out" "developer"'
fi

status_out=$(zsh "$here/q2-metal.zsh" status)
is "status prints key=value lines only" "$(print -r -- "$status_out" | grep -c -v '^[a-z0-9_]*=')" 0
is "status reports bundled=1" "$(print -r -- "$status_out" | sed -n 's/^bundled=//p')" 1
is "status resolves data to Q2M_STORE/current" "$(print -r -- "$status_out" | sed -n 's/^data=//p')" "$q2m_work/data/current"

mkdir -p "$box/no-runtimes"
for t in python python3 perl xxd wine wineserver steamcmd DepotDownloader; do
  printf '#!/bin/sh\necho "$0 $*" >>"%s"\nexit 97\n' "$box/runtime.calls" >"$box/no-runtimes/$t"
  chmod +x "$box/no-runtimes/$t"
done
clean_path="$box/no-runtimes:$PATH"

pak_dir="$box/pak-unit"
make_pak "$pak_dir/valid.pak" valid 4096
make_pak "$pak_dir/zero_dir.pak" zero_dir 4096
make_pak "$pak_dir/truncated.pak" truncated 4096
make_pak "$pak_dir/wrong_magic.pak" wrong_magic 4096
make_pak "$pak_dir/oob_dir.pak" oob_dir 4096
make_pak "$pak_dir/bad_dirlen.pak" bad_dirlen 4096
make_pak "$pak_dir/oob_entry.pak" oob_entry 4096

ok "pak_complete validates good PACK and rejects zero-dir, truncated, wrong-magic, oob, bad-dirlen, oob-entry, and wrong size (pure zsh)" \
  env PATH="$clean_path" zsh -c '
    set -euo pipefail
    here=$1 pd=$2
    zmodload -F zsh/stat b:zstat 2>/dev/null || true
    zmodload zsh/system
    eval "$(sed -n "/^file_size()/,/^}/p" "$here/q2-metal.zsh")"
    eval "$(sed -n "/^pak_read_exact()/,/^}/p" "$here/q2-metal.zsh")"
    eval "$(sed -n "/^pak_u32le()/,/^}/p" "$here/q2-metal.zsh")"
    eval "$(sed -n "/^pak_complete()/,/^}/p" "$here/q2-metal.zsh")"
    pak_complete "$pd/valid.pak"
    pak_complete "$pd/valid.pak" 4096
    ! pak_complete "$pd/valid.pak" 4095
    ! pak_complete "$pd/zero_dir.pak"
    ! pak_complete "$pd/truncated.pak"
    ! pak_complete "$pd/wrong_magic.pak"
    ! pak_complete "$pd/oob_dir.pak"
    ! pak_complete "$pd/bad_dirlen.pak"
    ! pak_complete "$pd/oob_entry.pak"
  ' _ "$here" "$pak_dir"

sb="$box/launcher-sb"
sb_home="$sb/home"
sb_work="$sb/work"
sb_q2m="$sb_work/q2-metal"
sb_store="$sb_q2m/data"
sb_game_home="$sb_q2m/home"
sb_logs="$sb_work/logs"
mkdir -p "$sb_home" "$sb_work"
sbq() {
  local -a vars=()
  while [[ "${1:-}" == [A-Z]*=* ]]; do vars+=("$1"); shift; done
  env PATH="$clean_path" HOME="$sb_home" QL_WORK="$sb_work" Q2M_WORK="$sb_q2m" \
    Q2M_STORE="$sb_store" Q2M_HOME="$sb_game_home" Q2M_LOGS="$sb_logs" QOM_LOGS="$sb_logs" \
    Q2M_PAK0_FULL=4096 Q2M_PAK0_DEMO=2048 "${vars[@]}" zsh "$here/q2-metal.zsh" "$@"
}
sbval() {
  local key=$1; shift
  sbq "$@" source | sed -n "s/^${key}=//p"
}

empty_src=$(sbq source)
is "empty source prints key=value lines only" "$(print -r -- "$empty_src" | grep -c -v '^[a-z0-9_]*=')" 0
expected_keys=(
  ready source data data_kind baseq2_ready baseq2_paks extras in_use_path in_use_label
  depot depot_dir depot_paks depot_bytes depot_total depot_copied depot_message depot_extras depot_extras_pending depot_removable
  steam steam_dir steam_label steam_paks steam_copied steam_message steam_app
  folder folder_state folder_message folder_extras imported_from
  free free_bytes free_total free_message
  import_bytes import_total
  home_dir home_config_present home_config_dir detected_config_dir detected_config_label detected_config_count imported_config_from
  pref_fps pref_metal_hud pref_skip_launcher pref_debug_logging pref_config_preset
  bundle_dir bundle_ready busy
)
actual_keys=$(print -r -- "$empty_src" | cut -d= -f1)
is "empty source has exact 52 contract keys once each" "$actual_keys" "${(F)expected_keys}"
ok "source before home reports no config" line "$empty_src" "home_config_present=no"
is "empty source defaults" \
  "$(print -r -- "$empty_src" | grep -E '^(ready|depot|steam|free|folder_state|pref_fps|pref_metal_hud|pref_skip_launcher|pref_debug_logging|baseq2_ready|baseq2_paks|depot_removable)=' | tr '\n' ' ')" \
  "ready=0 baseq2_ready=0 baseq2_paks=0 depot=absent depot_removable=0 steam=absent folder_state=none free=absent pref_fps=240 pref_metal_hud=0 pref_skip_launcher=0 pref_debug_logging=0 "

flat_depot="$sb_home/Library/Application Support/Steam/steamapps/content/app_2320/depot_2321"
appbundle_depot="$sb_home/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_2320/depot_2321"
make_pak "$flat_depot/baseq2/pak0.pak" valid 4096
make_pak "$flat_depot/baseq2/pak1.pak" valid 1024
is "partial depot (pak0..pak1) reports downloading and depot_paks=2" "$(sbval depot):$(sbval depot_paks)" "downloading:2"
ok "partial depot refuses use depot" eval '! sbq use depot'

make_pak "$flat_depot/baseq2/pak2.pak" valid 1024
print -r -- "tmp" >"$flat_depot/baseq2/pak2.pak.downloading"
is "depot with baseq2/.downloading blocks readiness" "$(sbval depot)" "downloading"
ok "depot with baseq2/.downloading refuses use depot" eval '! sbq use depot'
rm -f "$flat_depot/baseq2/pak2.pak.downloading"

mkdir -p "$flat_depot/rerelease" "$flat_depot/baseq2/players/male"
print -r -- "remaster-in-progress" >"$flat_depot/rerelease/remaster.downloading"
make_pak "$flat_depot/rerelease/big.pak" valid 8192
print -r -- "q2dm1 \"The Edge\"" >"$flat_depot/baseq2/maps.lst"
print -r -- "md2-data" >"$flat_depot/baseq2/players/male/tris.md2"
make_pak "$flat_depot/rogue/pak0.pak" valid 1024
make_pak "$flat_depot/xatrix/pak0.pak" truncated 1024
is "temp file in rerelease/ does NOT block depot=found" "$(sbval depot):$(sbval depot_paks)" "found:3"
is "complete rogue and truncated xatrix reported in depot_extras / depot_extras_pending" \
  "$(sbval depot_extras)|$(sbval depot_extras_pending)" "rogue|xatrix"

depot_hash_before=$(hash_dir "$flat_depot")
ok "use depot succeeds (pure zsh)" sbq use depot
is "after use depot: source, ready, data_kind, label, extras, removable" \
  "$(sbval source)|$(sbval ready)|$(sbval data_kind)|$(sbval in_use_label)|$(sbval extras)|$(sbval depot_removable)" \
  "depot|1|full|Steam (macOS)|rogue|1"
ok "use depot copied baseq2 + rogue and NEVER copied rerelease/ or incomplete xatrix/" eval '
  [[ -L "$sb_store/current" && "$(readlink "$sb_store/current")" == "$sb_store/depot" &&
     -f "$sb_store/depot/baseq2/pak0.pak" && -f "$sb_store/depot/baseq2/pak1.pak" && -f "$sb_store/depot/baseq2/pak2.pak" &&
     -f "$sb_store/depot/baseq2/maps.lst" && -f "$sb_store/depot/baseq2/players/male/tris.md2" &&
     -f "$sb_store/depot/rogue/pak0.pak" && ! -e "$sb_store/depot/rerelease" && ! -e "$sb_store/depot/xatrix" ]]'
is "depot source tree hash unchanged after use depot" "$(hash_dir "$flat_depot")" "$depot_hash_before"

make_pak "$flat_depot/xatrix/pak0.pak" valid 1024
is "completed xatrix moves to depot_extras" "$(sbval depot_extras)|$(sbval depot_extras_pending)" "rogue xatrix|"
ok "import extras copies newly completed xatrix into current store copy" sbq import extras
is "after import extras: extras lists rogue xatrix" "$(sbval extras)" "rogue xatrix"
mv "$sb_store/depot/rogue" "$sb_store/depot/rogue.old"
ok "import extras restores interrupted expansion before a failed retry" eval '! sbq import extras "$sb" && [[ -f "$sb_store/depot/rogue/pak0.pak" ]]'
ok "import extras refuses while q2pro is running" eval '
  out=$(zsh -c "
    set -euo pipefail
    die() { print -u2 -r -- \"DIE:\$*\"; exit 1; }
    q2pro_running() { return 0; }
    eval \"\$(sed -n \"/^import_extras()/,/^}/p\" \"$here/q2-metal.zsh\")\"
    import_extras
  " 2>&1 || true)
  [[ "$out" == *"Q2PROMetal is running"* ]]'

make_pak "$appbundle_depot/baseq2/pak0.pak" valid 4096
make_pak "$appbundle_depot/baseq2/pak1.pak" valid 1024
make_pak "$appbundle_depot/baseq2/pak2.pak" valid 1024
touch -t 202601010000 "$flat_depot/baseq2"/pak*.pak "$flat_depot/rogue"/pak*.pak "$flat_depot/xatrix"/pak*.pak
touch -t 202601020000 "$appbundle_depot/baseq2"/pak*.pak
is "newer AppBundle depot wins mtime ranking" "$(sbval depot_dir)" "$appbundle_depot"
is "explicit Q2M_STEAM_DEPOT isolates from HOME depots" "$(sbval depot Q2M_STEAM_DEPOT="$sb/empty-depot")|$(sbval depot_dir Q2M_STEAM_DEPOT="$sb/empty-depot")" "absent|$sb/empty-depot"
rm -rf "$appbundle_depot"

decoy_dir="$sb/decoy-target"
mkdir -p "$decoy_dir"
print -r -- "precious" >"$decoy_dir/keep.txt"
sym_depot="$sb/sym/steamapps/content/app_2320/depot_2321"
mkdir -p "${sym_depot:h}"
ln -s "$decoy_dir" "$sym_depot"
ok "remove-depot-download rejects non-canonical path" eval '
  ! sbq Q2M_STEAM_DEPOT="$decoy_dir" remove-depot-download &&
  [[ -f "$decoy_dir/keep.txt" ]]'
ok "remove-depot-download rejects symlinked depot_2321 path" eval '
  ! sbq Q2M_STEAM_DEPOT="$sym_depot" remove-depot-download &&
  [[ -f "$decoy_dir/keep.txt" ]]'
sym_parent_app="$sb/sym-parent/steamapps/content/app_2320"
mkdir -p "${sym_parent_app:h}" "$decoy_dir/depot_2321"
ln -s "$decoy_dir" "$sym_parent_app"
ok "remove-depot-download rejects symlinked app_2320 parent component" eval '
  ! sbq Q2M_STEAM_DEPOT="$sym_parent_app/depot_2321" remove-depot-download &&
  [[ -f "$decoy_dir/keep.txt" ]]'

if [[ "$(uname -s)" == Darwin ]]; then
  rm_out=$(sbq remove-depot-download 2>&1)
  ok "Darwin remove-depot-download moves depot to ~/.Trash and preserves store copy" eval '
    [[ "$rm_out" == *"bytes freed"* && ! -e "$flat_depot" && -f "$sb_store/depot/baseq2/pak0.pak" ]] &&
    trash_hits=("$sb_home/.Trash"/depot_2321*(N/)) && (( $#trash_hits >= 1 ))'
else
  rm_out=$(sbq remove-depot-download 2>&1)
  ok "Linux remove-depot-download is a no-op with clear message" eval '[[ "$rm_out" == *"no-op"* && -d "$flat_depot" ]]'
fi

cd_folder="$sb/mixed-cd"
make_pak "$cd_folder/Install/Data/BASEQ2/PAK0.PAK" valid 4096
mkdir -p "$cd_folder/Install/Data/BASEQ2/PLAYERS/MALE"
print -r -- "Q2DM1" >"$cd_folder/Install/Data/BASEQ2/MAPS.LST"
print -r -- "SKIN" >"$cd_folder/Install/Data/BASEQ2/PLAYERS/MALE/TRIS.MD2"
make_pak "$cd_folder/Install/Data/CTF/PAK0.PAK" valid 1024
chk_out=$(sbq check folder "$cd_folder")
is "check folder accepts mixed-case Install/Data/BASEQ2/PAK0.PAK and detects ctf" \
  "$(print -r -- "$chk_out" | sed -n 's/^folder_state=//p')|$(print -r -- "$chk_out" | sed -n 's/^folder_extras=//p')" "ok|ctf"
ok "use folder copies mixed-case CD tree lower-cased into store/imported" sbq use folder "$cd_folder"
is "after use folder: source=folder ready=1 extras=ctf" "$(sbval source)|$(sbval ready)|$(sbval extras)|$(sbval folder_extras)" "folder|1|ctf|ctf"
ok "use folder lower-cased filenames in store/imported" eval '
  [[ -f "$sb_store/imported/baseq2/pak0.pak" && -f "$sb_store/imported/baseq2/maps.lst" &&
     -f "$sb_store/imported/baseq2/players/male/tris.md2" && -f "$sb_store/imported/ctf/pak0.pak" ]]'

self_chk=$(sbq check folder "$sb_store/imported")
is "check folder refuses store's own copy" "$(print -r -- "$self_chk" | sed -n 's/^folder_state=//p')|$(print -r -- "$self_chk" | sed -n 's/^folder_message=//p')" "missing|That folder is the copy already made."

bad_perm_dir="$sb/bad-perm-folder"
make_pak "$bad_perm_dir/baseq2/pak0.pak" valid 4096
make_pak "$bad_perm_dir/baseq2/pak1.pak" valid 1024
mv "$sb_store/imported" "$sb_store/imported.old"
chmod 000 "$bad_perm_dir/baseq2/pak1.pak"
ok "failed use folder (unreadable pak1.pak) leaves prior choice and symlink intact" eval '
  ! sbq use folder "$bad_perm_dir" &&
  [[ "$(sbval source)" == folder && "$(sbval ready)" == 1 && "$(readlink "$sb_store/current")" == "$sb_store/imported" &&
     "$(sbval folder_state)" == missing && "$(sbval folder_message)" == "A file could not be read: pak1.pak." ]]'
chmod 644 "$bad_perm_dir/baseq2/pak1.pak"

demo_stage="$sb/demo-stage"
demo_zip="$sb/q2-demo-test.zip"
make_pak "$demo_stage/Install/Data/baseq2/pak0.pak" valid 2048
mkdir -p "$demo_stage/Install/Data/baseq2/players/male" "$demo_stage/Install/Data/DOCS"
print -r -- "demo-skin" >"$demo_stage/Install/Data/baseq2/players/male/tris.md2"
print -r -- "id Software Demo License" >"$demo_stage/Install/Data/DOCS/license.txt"
( cd "$demo_stage" && zip -q -r "$demo_zip" Install )
ok "use free with bad sha256 fails and sets free=failed" eval '
  ! sbq Q2M_TEST_DEMO="$demo_zip" Q2M_TEST_DEMO_SHA256="0000000000000000000000000000000000000000000000000000000000000000" use free &&
  [[ "$(sbval free)" == failed && -n "$(sbval free_message)" ]]'
demo_lock="$Q2M_CACHE_DIR/downloads/q2-314-demo-x86.exe.lock"
mkdir "$demo_lock"
ok "use free recovers an abandoned lock and sets data_kind=free" sbq Q2M_TEST_DEMO="$demo_zip" use free
is "after use free: source=free ready=1 data_kind=free free=ready baseq2_paks=1" \
  "$(sbval source)|$(sbval ready)|$(sbval data_kind)|$(sbval free)|$(sbval baseq2_paks)" "free|1|free|ready|1"
ok "use free unpacked license.txt and players" eval '[[ -f "$sb_q2m/demo/license.txt" && -f "$sb_q2m/demo/baseq2/players/male/tris.md2" ]]'

mv "$sb_q2m/demo" "$sb_q2m/demo.old"
ok "use free restores interrupted demo without downloading" eval 'Q2M_TEST_DEMO="$sb/missing" sbq use free && [[ -f "$sb_q2m/demo/license.txt" ]]'

bottle_steam="$sb_work/bottle/drive_c/Program Files (x86)/Steam"
bottle_q2="$bottle_steam/steamapps/common/Quake 2"
bottle_acf="$bottle_steam/steamapps/appmanifest_2320.acf"
make_pak "$bottle_q2/baseq2/pak0.pak" valid 4096
make_pak "$bottle_q2/baseq2/pak1.pak" valid 1024
make_pak "$bottle_q2/baseq2/pak2.pak" valid 1024
make_pak "$bottle_q2/rerelease/remaster.pak" valid 2048
printf '"AppState"\n{\n\t"appid"\t\t"2320"\n\t"StateFlags"\t\t"1026"\n}\n' >"$bottle_acf"
is "existing install with StateFlags 1026 reports steam=downloading" "$(sbval steam)" "downloading"
ok "existing install with StateFlags 1026 refuses use steam" eval '! sbq use steam'
printf '"AppState"\n{\n\t"appid"\t\t"2320"\n\t"StateFlags"\t\t"4"\n}\n' >"$bottle_acf"
is "existing install with StateFlags 4 reports steam=found and bottle label" "$(sbval steam)|$(sbval steam_label)|$(sbval steam_paks)" "found|Steam (Quakes on Mac bottle)|3"
ok "use steam copies existing install without rerelease/" sbq use steam
is "after use steam: source=steam in_use_label=Steam (Quakes on Mac bottle)" "$(sbval source)|$(sbval in_use_label)" "steam|Steam (Quakes on Mac bottle)"
ok "use steam skipped rerelease/" test ! -e "$sb_store/steam/rerelease"

rm -rf "$bottle_steam"
co_q2="$sb_home/Library/Application Support/CrossOver/Bottles/QuakeBottle/drive_c/Program Files (x86)/Steam/steamapps/common/Quake 2"
co_acf="${co_q2:h:h}/appmanifest_2320.acf"
make_pak "$co_q2/baseq2/pak0.pak" valid 4096
make_pak "$co_q2/baseq2/pak1.pak" valid 1024
make_pak "$co_q2/baseq2/pak2.pak" valid 1024
printf '"AppState"\n{\n\t"appid"\t\t"2320"\n\t"StateFlags"\t\t"4"\n}\n' >"$co_acf"
is "CrossOver bottle install gets CrossOver (<bottle>) label" "$(sbval steam)|$(sbval steam_label)" "found|CrossOver (QuakeBottle)"

: >"$sb_store/busy"
ok "noclobber protects a lock awaiting its PID from use and import extras" eval '! sbq use free && ! sbq import extras "$flat_depot" && [[ -f "$sb_store/busy" && ! -s "$sb_store/busy" ]]'
print -r -- "use-depot $$" >"$sb_store/busy"
is "live busy lock reported by source" "$(sbval busy)" "use-depot"
ok "live busy lock blocks concurrent use" eval '! sbq use none'
( exit 0 ) &
dead_pid=$!
wait "$dead_pid"
print -r -- "use-depot $dead_pid" >"$sb_store/busy"
is "stale busy pid is ignored by source" "$(sbval busy)" ""
ok "stale busy pid does not block use none" sbq use none
ok "stale PID reclaimed and lock released" test ! -e "$sb_store/busy"

print fps=250 >"$sb_q2m/prefs.conf"
is "legacy cap reads as 240" "$(sbval pref_fps)" 240
for cap in 125 240 0; do
  ok "prefs set fps=$cap" sbq prefs set fps="$cap"
  is "read back $cap" "$(sbval pref_fps)" "$cap"
done
ok "prefs set fps=125 metal_hud=1 succeeds" sbq prefs set fps=125 metal_hud=1
is "source reflects prefs" "$(sbval pref_fps)|$(sbval pref_metal_hud)|$(sbval pref_skip_launcher)|$(sbval pref_debug_logging)" "125|1|0|0"
ok "prefs set with invalid value is atomic and writes nothing" eval '
  ! sbq prefs set debug_logging=1 fps=300 &&
  [[ "$(sbval pref_fps)" == 125 && "$(sbval pref_debug_logging)" == 0 ]]'
ok "prefs set writes all four launcher settings" eval '
  sbq prefs set fps=0 metal_hud=0 skip_launcher=1 debug_logging=1 &&
  [[ "$(sbval pref_fps)|$(sbval pref_metal_hud)|$(sbval pref_skip_launcher)|$(sbval pref_debug_logging)" == "0|0|1|1" ]]'

mkdir -p "$sb_game_home/baseq2" "$sb/ext-cfg/baseq2"
print -r -- 'seta name "OldPlayer"' >"$sb_game_home/baseq2/config.cfg"
print -r -- '// sentinel quakeonmac' >"$sb_game_home/baseq2/quakeonmac.cfg"
cat >"$sb/ext-cfg/baseq2/config.cfg" <<'CFG'
bind w "+forward"
bind MOUSE1 "+attack"
bind "Q" "say old"
bind v "say team ready"
seta gl_brightness "0"
seta vid_gamma "1"
seta sensitivity "4.5"
seta fov "90"
seta gl_picmip "3"
seta rate "10000"
alias "+double_jump" "+moveup; wait; -moveup; wait; +moveup"
alias "-double_jump" "-moveup"
alias "macro" "echo $fov; bind w +back"
alias "empty" ""
CFG
print -r -- 'echo imported-autoexec' >"$sb/ext-cfg/baseq2/autoexec.cfg"
print -r -- '// poisoned quakeonmac' >"$sb/ext-cfg/baseq2/quakeonmac.cfg"
print config_preset=pro >>"$sb_q2m/prefs.conf"
is "source ignores retired preset" "$(sbval pref_config_preset)" ""
ok "retired preset is rejected" eval '! sbq apply-defaults pro'
print config_preset=starter >>"$sb_q2m/prefs.conf"
ok "import-config backs up existing config.cfg and skips quakeonmac.cfg" eval '
  sbq import-config "$sb/ext-cfg" &&
  baks=("$sb_q2m/backups"/config.cfg.*(N.)) && (( $#baks >= 1 )) &&
  grep -qF "OldPlayer" "$baks[1]" &&
  grep -qF "bind w \"+forward\"" "$sb_game_home/baseq2/config.cfg" &&
  cmp -s "$sb/ext-cfg/baseq2/autoexec.cfg" "$sb_game_home/baseq2/autoexec.cfg" &&
  [[ "$(<"$sb_game_home/baseq2/quakeonmac.cfg")" == "// sentinel quakeonmac" ]]'
is "source reports home_config_present=yes and imported_config_from" "$(sbval home_config_present)|$(sbval imported_config_from)" "yes|$sb/ext-cfg/baseq2"

is "importing config.cfg clears the preset" "$(sbval pref_config_preset)" ""
ok "apply-defaults writes Starter settings (sensitivity 2.60, netcode, visuals, +qzoom), preserves binds, backs up config.cfg, leaves quakeonmac.cfg untouched" eval '
  sbq apply-defaults &&
  cfg="$sb_game_home/baseq2/config.cfg" &&
  baks=("$sb_q2m/backups"/config.cfg.*(N.)) && (( $#baks >= 2 )) &&
  grep -qxF '\''bind w "+forward"'\'' "$cfg" &&
  grep -qxF '\''bind MOUSE1 "+attack"'\'' "$cfg" &&
  grep -qxF '\''bind SPACE "+moveup"'\'' "$cfg" &&
  grep -qxF '\''seta sensitivity "2.60"'\'' "$cfg" &&
  grep -qxF '\''seta m_yaw "0.022"'\'' "$cfg" &&
  grep -qxF '\''seta m_pitch "0.022"'\'' "$cfg" &&
  grep -qxF '\''seta m_accel "0"'\'' "$cfg" &&
  grep -qxF '\''seta m_filter "0"'\'' "$cfg" &&
  grep -qxF '\''seta m_autosens "0"'\'' "$cfg" &&
  grep -qxF '\''seta m_raw "1"'\'' "$cfg" &&
  grep -qxF '\''seta fov "110"'\'' "$cfg" &&
  grep -qxF '\''seta cl_async "1"'\'' "$cfg" &&
  grep -qxF '\''seta cl_maxfps "125"'\'' "$cfg" &&
  grep -qxF '\''seta cl_maxpackets "125"'\'' "$cfg" &&
  grep -qxF '\''seta cl_packetdup "1"'\'' "$cfg" &&
  grep -qxF '\''seta cl_instantpacket "1"'\'' "$cfg" &&
  grep -qxF '\''seta cl_protocol "0"'\'' "$cfg" &&
  grep -qxF '\''seta cl_updaterate "0"'\'' "$cfg" &&
  grep -qxF '\''seta cl_predict "1"'\'' "$cfg" &&
  grep -qxF '\''seta rate "25000"'\'' "$cfg" &&
  grep -qxF '\''seta cl_vwep "1"'\'' "$cfg" &&
  grep -qxF '\''seta cl_run "1"'\'' "$cfg" &&
  grep -qxF '\''seta freelook "1"'\'' "$cfg" &&
  grep -qxF '\''seta gl_picmip "0"'\'' "$cfg" &&
  grep -qxF '\''seta gl_texturemode "GL_LINEAR_MIPMAP_LINEAR"'\'' "$cfg" &&
  grep -qxF '\''seta gl_anisotropy "16"'\'' "$cfg" &&
  grep -qxF '\''seta gl_multisamples "4"'\'' "$cfg" &&
  grep -qxF '\''seta gl_brightskin "1"'\'' "$cfg" &&
  grep -qxF '\''bind MOUSE2 "+qzoom"'\'' "$cfg" &&
  [[ "$(<"$sb_game_home/baseq2/quakeonmac.cfg")" == "// sentinel quakeonmac" ]]'

ok "import-config and apply-defaults keep user aliases in order" eval '
  [[ "$(grep "^alias " "$cfg")" == "$(grep "^alias " "$sb/ext-cfg/baseq2/config.cfg")" ]] &&
  (( $(grep -c "^alias " "$cfg") == 4 ))'
ok "Starter settings replace quoted binds, keep unrelated binds and enable downloads" eval '
  ! grep -qF "say old" "$cfg" &&
  grep -qxF '\''bind v "say team ready"'\'' "$cfg" &&
  grep -qxF '\''seta gl_brightness "0.15"'\'' "$cfg" &&
  grep -qxF '\''seta vid_gamma "0.80"'\'' "$cfg" &&
  grep -qxF '\''seta cl_http_downloads "1"'\'' "$cfg" &&
  grep -qxF '\''seta allow_download "1"'\'' "$cfg"'

if (( portable )); then
ok "apply-defaults creates a fresh config" sbq Q2M_HOME="$sb/fresh" apply-defaults
for cfg in "$sb_game_home/baseq2/config.cfg" "$sb/fresh/baseq2/config.cfg"; do
  for binding in 'q "use Rocket Launcher"' 'e "use Chaingun"' 'r "use Railgun"' 't "use Grenade Launcher"' \
                 'f "use HyperBlaster"' 'g "use grenades"' 'TAB "score"' '3 "use Super Shotgun"'; do
    ok "Starter settings include bind $binding" grep -qxF "bind $binding" "$cfg"
  done
done

cfg="$sb/fresh/baseq2/config.cfg"
grep '^seta ' "$cfg" >"$sb/starter"
for preset in default starter default; do
  ok "apply $preset" sbq Q2M_HOME="$sb/fresh" Q2M_WINDOW=1920x1080 apply-defaults "$preset"
  is "source reports $preset" "$(sbval pref_config_preset)" "$preset"
  ok "$preset uses the same cheat-checked cvars as Starter" diff <(cut -d' ' -f2 "$sb/starter") <(awk '/^seta / {print $2}' "$cfg")
  ok "$preset leaves player and launcher settings alone" eval '! grep -Eq "^seta? (cl_kickangles|name|skin|s_volume|r_maxfps|vid_geometry|vid_fullscreen) " "$cfg"'
  for binding in 'TAB "score"' 'SHIFT "+speed"' 'CTRL "+movedown"' '8 "use HyperBlaster"' 'F12 "screenshot"'; do
    ok "$preset binds $binding" grep -qxF "bind $binding" "$cfg"
  done
  if [[ $preset == default ]]; then
    settings=('scr_weaponbar "0"' 'fov "90"' 'hand "0"' 'crosshair "1"' 'ch_red "1"' 'ch_green "1"' 'ch_blue "1"' 'vid_gamma "1.0"' 'gl_brightness "0"'
              'gl_brightskin "0"' 'cl_railtrail_type "0"' 's_mixahead "0.1"' 'run_pitch "0.002"' 'run_roll "0.005"'
              'bob_pitch "0.002"' 'bob_roll "0.002"' 'bob_up "0.005"' 'cl_viewbob "1"' 'cl_gunbob "1"')
    zoom=2.64981
  else
    settings=('scr_weaponbar "1"' 'fov "110"' 'hand "0"' 'crosshair "1"' 'ch_red "1"' 'ch_green "1"' 'ch_blue "1"' 'cl_railtrail_type "2"' 'cl_railcore_width "2"' 's_mixahead "0.08"')
    zoom=2.00620
    for key in run_pitch run_roll bob_up bob_pitch bob_roll cl_viewbob cl_gunbob scr_scale con_scale ui_scale; do
      ok "$preset disables $key" grep -qxF "seta $key \"0\"" "$cfg"
    done
    ok "Starter binds C" grep -qxF 'bind c "use Super Shotgun"' "$cfg"
  fi
  for setting in "${settings[@]}"; do
    ok "$preset sets $setting" grep -qxF "seta $setting" "$cfg"
  done
  ok "$preset syncs zoom sensitivity" grep -qF "set fov 75; set sensitivity $zoom;" "${cfg:h}/quakeonmac.cfg"
  if [[ -f "$sb/$preset" ]]; then
    ok "$preset restores all cvars" diff "$sb/$preset" <(grep '^seta ' "$cfg")
  else
    grep '^seta ' "$cfg" >"$sb/$preset"
  fi
done

ok "overlapping zoom key replaces SHIFT once" eval '
  sbq Q2M_ZOOM_KEY="SHIFT MOUSE2" Q2M_HOME="$sb/zoom" apply-defaults &&
  cfg="$sb/zoom/baseq2/config.cfg" &&
  [[ $(grep -ic "^bind shift " "$cfg") == 1 ]] &&
  grep -qxF "bind SHIFT \"+qzoom\"" "$cfg" && grep -qxF "bind MOUSE2 \"+qzoom\"" "$cfg"'
fi

eval "$(sed -n -e '/^collect_awk()/,/^}/p' -e '/^collect_leak_check()/,/^}/p' "$here/q2-metal.zsh")"
print SHIPYARD >"$sb/hosts"
print fixture >"$sb/users"
for sample in "$HOME" "/Users/fixture" "SHIPYARD" "HOST IP"; do
  print -r -- "$sample" >"$sb/sample"
  rc=0
  collect_leak_check "$sb/sample" "$sb/hosts" /dev/null "$sb/users" "" /dev/null /dev/null || rc=$?
  expected=1
  [[ "$sample" != "HOST IP" ]] || expected=0
  is "leak guard on $sample" "$rc" "$expected"
done

cl_box="$sb/collect-test"
cl_logs="$cl_box/logs"
cl_diag="$cl_box/diag"
cl_dest="$cl_box/out"
cl_app="$sb_q2m/Q2PROMetal.app"
mkdir -p "$cl_logs" "$cl_diag" "$cl_dest" "$cl_app/Contents/Resources" "$sb_game_home/baseq2/logs"
print -r -- "q2pro r3834 test" >"$cl_app/Contents/Resources/VERSION"
print -r -- "run q2pro" >"$cl_app/Contents/Resources/launcher.conf"
cat >"$sb_game_home/baseq2/config.cfg" <<'CLCFG'
seta name "Fragger99"
seta vid_fullscreen "1"
seta vid_geometry "1920x1080"
seta gl_multisamples "4"
seta r_maxfps "250"
seta rcon_password "RconSecret99"
seta sv_password "SrvSecret88"
seta spectator_password "SpecSecret77"
CLCFG
test_steam_id=$(printf "7656119%010d" 8012345678)
cat >"$cl_logs/q2-metal.log" <<CLLOG
=== start $sb_home/Q2PROMetal.app user=alice_q2 fullname="Alice Quake" host=alices-studio
q2m: stats fps=250.0 player=Fragger99 steam=$test_steam_id
connect 203.0.113.42 ipv6=2001:db8::42 loopback=127.0.0.1 version=v1.2.3.4
rcon_password "RconSecret99"
sv_password=SrvSecret88 spectator_password=SpecSecret77
\name\Fragger99\rcon_password\RconSecret99\rate\25000
CLLOG
print -r -- "older log for alice_q2" >"$cl_logs/q2-metal.log.1"
print -r -- "F 0.001 1" >"$cl_logs/q2-flip-trace.log"
print -r -- "console log Fragger99 203.0.113.42" >"$sb_game_home/baseq2/logs/console.log"
print -r -- '{"procPath":"/Applications/Q2PROMetal.app/Contents/MacOS/q2pro","host":"alices-studio"}' >"$cl_diag/q2pro-2026-12-10.ips"
print -r -- 'Path: /Applications/Quake II Native.app/Contents/MacOS/FirstStart' >"$cl_diag/FirstStart_alices-studio.spin"
print -r -- '{"procPath":"/Applications/Q2PROMetal.app/Contents/MacOS/launch"}' >"$cl_diag/launch-2026-12-10.ips"
print -r -- '{"procPath":"/Applications/Safari.app/Contents/MacOS/Safari"}' >"$cl_diag/Safari-2026-12-10.ips"
print -r -- '{"procPath":"/Applications/Q2PROMetal.app/Contents/MacOS/q2pro"}' >"$cl_diag/q2pro-ancient.ips"
touch -t 202001010000 "$cl_diag/q2pro-ancient.ips"
print -r -- 'bearer eyJ1234567890' >"$cl_diag/q2pro-leaked.ips"

cl_zip=$(sbq Q2M_LOGS="$cl_logs" QOM_LOGS="$cl_logs" Q2M_APP="$cl_app" Q2M_DIAG_DIR="$cl_diag" Q2M_COLLECT_SKIP_SYS=1 Q2M_COLLECT_USER="alice_q2" Q2M_COLLECT_FULLNAME="Alice Quake" Q2M_COLLECT_HOSTNAME="alices-studio" Q2M_SCREEN_LIMIT="120 8.3 16.7" collect-logs "$cl_dest" | tail -1)
ok "collect-logs produces Quake-II-Native-logs-*.zip in dest (pure zsh)" eval '
  [[ -f "$cl_zip" && "${cl_zip:h}" == "$cl_dest" && "${cl_zip:t}" == Quake-II-Native-logs-*.zip ]]'
cl_unz="$cl_box/unzipped"
mkdir -p "$cl_unz"
unzip -q "$cl_zip" -d "$cl_unz"
cl_roots=("$cl_unz"/Quake-II-Native-logs-*(N/[1]))
cl_dir="$cl_roots[1]"
ok "collect-logs zip has expected logs, metadata, system.txt, graphics summary, filtered crash-reports, and left-out.txt" eval '
  [[ -f "$cl_dir/logs/q2-metal.log" && -f "$cl_dir/logs/q2-metal.log.1" &&
     -f "$cl_dir/logs/q2-flip-trace.log" && -f "$cl_dir/logs/console.log" &&
     -f "$cl_dir/prefs.conf" && -f "$cl_dir/source.conf" && -f "$cl_dir/VERSION" && -f "$cl_dir/launcher.conf" &&
     -f "$cl_dir/system.txt" && -f "$cl_dir/game-graphics-settings.txt" && -f "$cl_dir/left-out.txt" &&
     -f "$cl_dir/crash-reports/q2pro-2026-12-10.ips" &&
     -f "$cl_dir/crash-reports/FirstStart_HOST.spin" &&
     -f "$cl_dir/crash-reports/launch-2026-12-10.ips" &&
     ! -e "$cl_dir/crash-reports/Safari-2026-12-10.ips" &&
     ! -e "$cl_dir/crash-reports/q2pro-ancient.ips" &&
     ! -e "$cl_dir/crash-reports/q2pro-leaked.ips" ]] &&
  grep -qF "crash-reports/q2pro-leaked.ips" "$cl_dir/left-out.txt" &&
  grep -qF "Display limit now (macOS, the main screen): 120 fps, refresh interval 8.3-16.7 ms" "$cl_dir/system.txt" &&
  grep -qF "vid_fullscreen = 1" "$cl_dir/game-graphics-settings.txt" &&
  grep -qxF "vid_geometry = 1920x1080" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "gl_multisamples = 4" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "r_maxfps = 250" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "loopback=127.0.0.1 version=v1.2.3.4" "$cl_dir/logs/q2-metal.log"'
ok "collect-logs zip has ZERO leaks of HOME, user, full name, host, player, passwords, Steam ID, IPv4, IPv6, or JWT" eval '
  ! grep -riF -e "$sb_home" -e "alice_q2" -e "Alice Quake" -e "alices-studio" -e "Fragger99" \
    -e "RconSecret99" -e "SrvSecret88" -e "SpecSecret77" -e "$test_steam_id" \
    -e "203.0.113.42" -e "2001:db8::42" -e "eyJ1234567890" "$cl_dir"'
print -r -- "not-a-dir" >"$cl_box/blocked-dest"
cl_fb_zip=$(sbq Q2M_LOGS="$cl_logs" QOM_LOGS="$cl_logs" Q2M_APP="$cl_app" Q2M_DIAG_DIR="$cl_box/no-diag" Q2M_COLLECT_SKIP_SYS=1 collect-logs "$cl_box/blocked-dest" | tail -1)
ok "collect-logs falls back to Q2M_LOGS when dest is unwritable" eval '[[ -f "$cl_fb_zip" && "${cl_fb_zip:h}" == "$cl_logs" ]]'

dc_box="$sb/daily-check"
mkdir -p "$dc_box"
dc_stamp="$dc_box/checked"
dc_hits="$dc_box/hits"
dc_prog="$dc_box/fake-firststart"
cat >"$dc_prog" <<'DC'
#!/bin/sh
echo "called:$*" >>"$DC_HITS"
DC
chmod +x "$dc_prog"
ok "daily-check respects APPLAUNCHER_NO_DAILY" eval '
  sbq DC_HITS="$dc_hits" APPLAUNCHER_NO_DAILY=1 daily-check "$dc_stamp" "$dc_prog" &&
  sleep 0.2 && [[ ! -e "$dc_stamp" && ! -e "$dc_hits" ]]'
ok "daily-check runs prog once and skips within 24h" eval '
  sbq DC_HITS="$dc_hits" daily-check "$dc_stamp" "$dc_prog" &&
  for i in 1 2 3 4 5 6 7 8 9 10; do [[ -s "$dc_hits" ]] && break; sleep 0.1; done &&
  [[ "$(wc -l <"$dc_hits" | tr -d " ")" == 1 ]] &&
  grep -qxF "called:--check-updates" "$dc_hits" &&
  sbq DC_HITS="$dc_hits" daily-check "$dc_stamp" "$dc_prog" &&
  sleep 0.2 &&
  [[ "$(wc -l <"$dc_hits" | tr -d " ")" == 1 ]]'
ok "daily-check runs again when stamp is older than 24h" eval '
  touch -t 202001010000 "$dc_stamp" &&
  sbq DC_HITS="$dc_hits" daily-check "$dc_stamp" "$dc_prog" &&
  for i in 1 2 3 4 5 6 7 8 9 10; do [[ "$(wc -l <"$dc_hits" | tr -d " ")" == 2 ]] && break; sleep 0.1; done &&
  [[ "$(wc -l <"$dc_hits" | tr -d " ")" == 2 ]]'

if [[ "$(uname -s)" == Darwin ]]; then
  ok "Darwin BSD stat fallback works cleanly in file_size and file_mtime" eval '
    PATH="$clean_path" zsh -c '\''
      set -euo pipefail
      UNAME_S=Darwin
      eval "$(sed -n "/^file_size()/,/^}/p" "$1/q2-metal.zsh")"
      eval "$(sed -n "/^file_mtime()/,/^}/p" "$1/q2-metal.zsh")"
      [[ "$(file_size "$2")" == 4096 ]]
      mt=$(file_mtime "$2")
      [[ "$mt" == <-> && "$mt" -gt 0 ]]
    '\'' _ "$here" "$pak_dir/valid.pak"'
  assert_apfs_clone() {
    python3 - "$1" "$2" <<'PY'
import fcntl, os, struct, sys
F_LOG2PHYS = 49
src, dst = sys.argv[1], sys.argv[2]
st_src, st_dst = os.stat(src), os.stat(dst)
assert st_src.st_size == st_dst.st_size == 4194304, (st_src.st_size, st_dst.st_size)
assert st_src.st_ino != st_dst.st_ino, "expected APFS clone with distinct inode, not hardlink"
def devoff(p):
    fd = os.open(p, os.O_RDONLY)
    try:
        _, _, off = struct.unpack("=Iqq", fcntl.fcntl(fd, F_LOG2PHYS, bytearray(20)))
        return off
    finally:
        os.close(fd)
off_src, off_dst = devoff(src), devoff(dst)
assert off_src > 0 and off_src == off_dst, f"expected shared APFS physical extent, got {off_src} vs {off_dst}"
PY
  }
  apfs_sb="$sb/apfs-clone"
  apfs_depot="$apfs_sb/steamapps/content/app_2320/depot_2321"
  apfs_store="$apfs_sb/store"
  mkdir -p "$apfs_store" "$apfs_sb/a" "$apfs_sb/b"
  make_pak "$apfs_depot/baseq2/pak0.pak" valid 4194304
  make_pak "$apfs_depot/baseq2/pak1.pak" valid 1024
  make_pak "$apfs_depot/baseq2/pak2.pak" valid 1024
  ok "Darwin use depot clones 4MB pak via APFS cp -c and swaps current via mv -h" eval '
    sbq Q2M_WORK="$apfs_sb/work" Q2M_STORE="$apfs_store" Q2M_HOME="$apfs_sb/home" Q2M_PAK0_FULL=4194304 Q2M_STEAM_DEPOT="$apfs_depot" use depot &&
    assert_apfs_clone "$apfs_depot/baseq2/pak0.pak" "$apfs_store/depot/baseq2/pak0.pak" &&
    [[ -L "$apfs_store/current" && "$(readlink "$apfs_store/current")" == "$apfs_store/depot" ]] &&
    env PATH="$clean_path" zsh -c '\''
      set -euo pipefail
      UNAME_S=Darwin Q2M_STORE="$2" Q2M_CURRENT="$2/current"
      die() { print -u2 -r -- "$*"; exit 1; }
      eval "$(sed -n "/^point_current()/,/^}/p" "$1/q2-metal.zsh")"
      point_current "$3"
      point_current "$4"
      [[ -L "$Q2M_CURRENT" && "$(readlink "$Q2M_CURRENT")" == "$4" && ! -e "$3/current.new" ]]
    '\'' _ "$here" "$apfs_store" "$apfs_sb/a" "$apfs_sb/b"'
fi

ok "zero python/perl/xxd/wine/steamcmd/DepotDownloader invocations across all runtime commands" test ! -e "$box/runtime.calls"

q2_hash_after=$(hash_dir "$q2_work")
is "work/q2 is completely untouched by SHA-256 hash" "$q2_hash_after" "$q2_hash_before"

print -r -- "$checks checks, $failures failures"
(( failures == 0 ))
