#!/bin/zsh
set -uo pipefail
script="${${1:-${0:A:h:h}/scripts/q1-metal.zsh}:A}"
box="${2:-${TMPDIR:-/tmp}/q1-sp-probe test.$$}"
rm -rf "$box"; mkdir -p "$box/no-tools" "$box/user home"
box="${box:A}"

checks=0 failures=0
is() {
  checks=$((checks + 1))
  if [[ "$2" == "$3" ]]; then
    print -r -- "ok   sp: $1"
  else
    failures=$((failures + 1))
    print -r -- "FAIL sp: $1: got '$2', wanted '$3'"
  fi
}

cat >"$box/fixture.py" <<'PY'
import io, struct, sys, zipfile
from pathlib import Path

SHAREWARE = ["maps/start.bsp", "progs.dat", "gfx.wad"]
REGISTERED = ["gfx/pop.lmp", "maps/e2m1.bsp"]
SETS = {"pak0": SHAREWARE, "pak1": REGISTERED, "remaster": SHAREWARE + REGISTERED, "pack": ["maps/any.bsp"]}

def pak(names, sizes={}):
    body, table = b"", b""
    for name in names:
        size = sizes.get(name, 256 if name == "gfx/pop.lmp" else 16)
        table += name.encode().ljust(56, b"\0") + struct.pack("<ii", 12 + len(body), size)
        body += b"x" * size
    return b"PACK" + struct.pack("<ii", 12 + len(body), len(table)) + body + table

kind, path = sys.argv[1], Path(sys.argv[2])
path.parent.mkdir(parents=True, exist_ok=True)
if kind in SETS:
    data = pak(SETS[kind])
elif kind == "entries":
    data = pak(SETS["remaster"] + [f"extra/{i}" for i in range(int(sys.argv[3]) - 5)])
elif kind == "names":
    data = pak(sys.argv[3:])
elif kind == "pop":
    data = pak(SETS["remaster"], {"gfx/pop.lmp": 255})
elif kind == "header":
    data = b"PACK" + struct.pack("<II", int(sys.argv[3], 0), int(sys.argv[4], 0)) + b"x" * 256
elif kind == "entry":
    data = b"PACK" + struct.pack("<II", 12, 64) + b"maps/a.bsp".ljust(56, b"\0") + struct.pack("<II", int(sys.argv[3], 0), int(sys.argv[4], 0))
elif kind == "unterminated":
    data = b"PACK" + struct.pack("<II", 12, 64) + b"a" * 56 + struct.pack("<II", 12, 0)
elif kind == "kpf":
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w") as archive:
        archive.writestr("localization/loc_english.txt", "a = b\n")
        archive.comment = b"kpf"
    data = out.getvalue()
elif kind == "ogg":
    data = b"OggS" + b"\0" * 60
elif kind == "cut":
    data = path.read_bytes()[:-int(sys.argv[3])]
elif kind == "distant":
    data = b"PACK" + struct.pack("<II", 12, 64) + b"maps/a.bsp".ljust(56, b"\0") + struct.pack("<II", 1 << 31, 16)
path.write_bytes(data)
if kind == "distant":
    with path.open("r+b") as file:
        file.truncate((1 << 31) + 16)
PY
fx() { python3 -B "$box/fixture.py" "$@"; }
settle() { find "$1" -type f -exec touch -t 202601010000 {} +; }

for tool in cc clang gcc xcrun xcodebuild python3 python perl git make strip; do
  printf '#!/bin/sh\necho "$0 $*" >>"%s"\nexit 97\n' "$box/tools.calls" >"$box/no-tools/$tool"
  chmod +x "$box/no-tools/$tool"
done
home="$box/user home"
run() {
  env -i PATH="$box/no-tools:$PATH" HOME="$home" QL_WORK="$box/work dir" Q1M_EXTRA_BOTTLES= "${env[@]}" \
    "$script" "$@"
}
typeset -a env=()
typeset -A got
load() {
  local line
  got=()
  for line in ${(f)1}; do got[${line%%=*}]="${line#*=}"; done
}
probe() { load "$(run sp probe "$1")"; }
brief() { print -r -- "$got[sp_classic_ready]|$got[sp_rerelease_ready]|$got[sp_available]|$got[sp_problem]"; }
probe_is() { settle "$2"; probe "$2"; is "$1" "$(brief)" "$3"; }

[[ -n "${1:-}" ]] || HOME="$home" QL_WORK="$box/work dir" "$script" sp status >/dev/null

classic() {
  fx pak0 "$1/Id1/PAK0.PAK"; fx pak1 "$1/Id1/PAK1.PAK"
  fx pack "$1/hipnotic/pak0.pak"; fx pack "$1/ROGUE/Pak0.pak"
}
remaster() {
  local game
  fx remaster "$1/id1/pak0.pak"; fx kpf "$1/QuakeEX.kpf"
  for game in hipnotic rogue dopa mg1 mg3; do fx pack "$1/$game/pak0.pak"; done
  for game in id1 hipnotic mg3; do fx ogg "$1/$game/music/track02.ogg"; fx ogg "$1/$game/music/track11.ogg"; done
}

all_remaster="rerelease/id1,rerelease/hipnotic,rerelease/rogue,rerelease/dopa,rerelease/mg1,rerelease/mg3"
all_classic="classic/id1,classic/hipnotic,classic/rogue"

c="$box/classic only"; classic "$c"
probe_is "classic pair in mixed case" "$c" "1|0|$all_classic|"
is "classic dir and source" "$got[sp_classic_source]|$got[sp_classic_dir]|$got[sp_rerelease_dir]" "folder|$c|"

depot="$box/Hra šílená 東京/depot_2311"
classic "$depot"; remaster "$depot/rerelease"
fx pack "$depot/rerelease/ctf/pak0.pak"
mkdir -p "$depot/rerelease/localization" "$depot/rerelease/mg1/localization"
print text >"$depot/rerelease/localization/loc_english.txt"
print text >"$depot/rerelease/mg1/localization/LOC_French.TXT"
settle "$depot"
bytes() { find "$@" -type f \( -iname 'pak*.pak' -o -name '*.kpf' -o -name '*.ogg' \) ! -path '*/ctf/*' -exec cat {} + | wc -c | tr -d ' '; }
expected="sp_schema=1
sp_classic_ready=1
sp_classic_source=folder
sp_classic_dir=$depot
sp_classic_bytes=$(bytes "$depot/Id1" "$depot/hipnotic" "$depot/ROGUE")
sp_classic_id1=ok
sp_classic_id1_tracks=
sp_classic_hipnotic=ok
sp_classic_hipnotic_tracks=
sp_classic_rogue=ok
sp_classic_rogue_tracks=
sp_rerelease_ready=1
sp_rerelease_source=folder
sp_rerelease_dir=$depot/rerelease
sp_rerelease_bytes=$(bytes "$depot/rerelease")
sp_rerelease_id1=ok
sp_rerelease_id1_tracks=2,11
sp_rerelease_hipnotic=ok
sp_rerelease_hipnotic_tracks=2,11
sp_rerelease_rogue=ok
sp_rerelease_rogue_tracks=
sp_rerelease_dopa=ok
sp_rerelease_dopa_tracks=
sp_rerelease_mg1=ok
sp_rerelease_mg1_tracks=
sp_rerelease_mg3=ok
sp_rerelease_mg3_tracks=2,11
sp_rerelease_kpf=ok
sp_rerelease_localization=localization,mg1/localization
sp_available=$all_classic,$all_remaster
sp_installed=
sp_classic_mods=
sp_rerelease_mods=
sp_busy=
sp_import_bytes=0
sp_import_total=0
sp_problem="
is "whole depot in a Unicode path with spaces reports every key exactly" "$(run sp probe "$depot")" "$expected"
for poll in 1 2 3 4 5; do
  is "stability poll $poll is identical" "$(run sp probe "$depot")" "$expected"
done
is "selected id1 resolves to the whole folder" "$(run sp probe "$depot/Id1/")" "$expected"
probe "$depot/rerelease"
is "selected rerelease reports only the remaster" "$(brief)" "0|1|$all_remaster|"
probe "$depot/rerelease/id1"
is "selected rerelease/id1 reports only the remaster" "$(brief)" "0|1|$all_remaster|"

r="$box/renamed remaster"; remaster "$r"
probe_is "remaster copied out of its folder is recognized by content" "$r" "0|1|$all_remaster|"
rm "$r/QuakeEX.kpf"
probe_is "missing KPF" "$r" "0|0|$all_remaster|rerelease/QuakeEX.kpf:missing"
fx kpf "$r/QuakeEX.kpf"; fx cut "$r/QuakeEX.kpf" 9
probe_is "truncated KPF" "$r" "0|0|$all_remaster|rerelease/QuakeEX.kpf:truncated"
print nope >"$r/QuakeEX.kpf"
probe_is "KPF that is not an archive" "$r" "0|0|$all_remaster|rerelease/QuakeEX.kpf:bad-header"
classic_bytes=$(bytes "$c")
cp "$depot/rerelease/QuakeEX.kpf" "$c/QuakeEX.kpf"; fx pack "$c/dopa/pak0.pak"
probe_is "KPF and remaster-only games beside a classic pair keep it classic" "$c" "1|0|$all_classic|"
is "classic bytes count only classic files" "$got[sp_classic_bytes]" "$classic_bytes"
rm -r "$c/QuakeEX.kpf" "$c/dopa"

p="$box/partial"; classic "$p"; remaster "$p/rerelease"
fx cut "$p/hipnotic/pak0.pak" 1
rm -rf "$p/rerelease/mg3" "$p/rerelease/dopa"
print "not a pack file" >"$p/rerelease/mg1/pak0.pak"
print nope >"$p/rerelease/id1/music/track03.ogg"
probe_is "partial expansions keep the rest available" "$p" \
  "1|1|classic/id1,classic/rogue,rerelease/id1,rerelease/hipnotic,rerelease/rogue|classic/hipnotic/pak0.pak:truncated,rerelease/id1/music/track03.ogg:bad-header,rerelease/mg1/pak0.pak:bad-header"
is "missing expansion state" "$got[sp_rerelease_mg3]" "missing"
fx pack "$box/lone expansion/rogue/pak0.pak"
probe_is "expansion without its base stays available but not ready" "$box/lone expansion" "0|0|classic/rogue|classic/id1/pak0.pak:missing"

f="$box/free"; fx pak0 "$f/id1/pak0.pak"; print maps >"$f/id1/gpl_maps.pk3"
probe_is "Free Episode One is not single player data" "$f" "0|0||classic/id1/pak1.pak:missing"
rm "$f/id1/pak0.pak"; fx pak1 "$f/id1/pak1.pak"
probe_is "pak1 without pak0" "$f" "0|0||classic/id1/pak0.pak:missing"

m="$box/markers"; classic "$m/rerelease"; fx kpf "$m/rerelease/QuakeEX.kpf"
probe_is "classic pair inside rerelease is not a remaster base" "$m" \
  "0|0|rerelease/hipnotic,rerelease/rogue|rerelease/id1/pak0.pak:bad-markers"
rm -rf "$m"; fx pak0 "$m/id1/pak0.pak"; fx pack "$m/id1/pak1.pak"
probe_is "unregistered pak1" "$m" "0|0||classic/id1/pak1.pak:bad-markers"

b="$box/bad pak/rerelease"; fx kpf "$b/QuakeEX.kpf"
bad() {
  local what=$1 state=$2 kind=$3; shift 3
  fx "$kind" "$b/id1/pak0.pak" "$@"
  probe_is "$what" "$b" "0|0||rerelease/id1/pak0.pak:$state"
}
fx entries "$b/id1/pak0.pak" 2048
probe_is "2048 entries are accepted" "$b" "0|1|rerelease/id1|"
bad "2049 entries are refused" too-many-entries entries 2049
bad "short registration marker is refused" bad-markers pop
bad "names differing only in case are refused" case-collision names maps/start.bsp progs.dat Maps/Start.bsp
bad "directory past the end" truncated header 240 64
bad "directory offset overflow" bad-directory header 0xffffffff 64
bad "negative directory length" bad-directory header 12 0xffffffff
bad "huge directory length" too-many-entries header 12 0xffffffc0
bad "empty directory" bad-directory header 12 0
bad "misaligned directory" bad-directory header 12 65
bad "directory inside the header" bad-directory header 4 64
bad "entry past the end" truncated entry 12 65
bad "entry offset overflow" truncated entry 0xffffffff 0xffffffff
bad "entry offset beyond the engine's signed range" bad-directory distant
bad "unterminated entry name" bad-directory unterminated
print -n PACK >"$b/id1/pak0.pak"
probe_is "short header" "$b" "0|0||rerelease/id1/pak0.pak:truncated"
rm "$b/id1/pak0.pak"; mkfifo "$b/id1/pak0.pak"
probe_is "named pipe is ignored without blocking" "$b" "0|0||rerelease/id1/pak0.pak:missing"
rm "$b/id1/pak0.pak"; ln -s "$depot/rerelease/id1/pak0.pak" "$b/id1/pak0.pak"
probe_is "symbolic link is ignored" "$b" "0|0||rerelease/id1/pak0.pak:missing"
rm "$b/id1/pak0.pak"; fx remaster "$b/id1/pak0.pak"; fx header "$b/id1/pak1.pak" 12 0
probe_is "every pack the engine would load is checked" "$b" "0|0||rerelease/id1/pak1.pak:bad-directory"

g="$box/growing"; remaster "$g/rerelease"; settle "$g"
touch "$g/rerelease/id1/pak0.pak" "$g/rerelease/id1/music/track02.ogg"
probe "$g"
is "files still being written are growing" "$(brief)" \
  "0|0|${all_remaster#*,}|rerelease/id1/pak0.pak:growing,rerelease/id1/music/track02.ogg:growing"
probe_is "the same files are ready once they settle" "$g" "0|1|$all_remaster|"
for ext in tmp download downloading part; do
  print >"$g/rerelease/rogue/PAK0.PAK.$ext"
  probe_is ".$ext marker holds back only its own pack" "$g" "0|1|${all_remaster/rerelease\/rogue,/}|rerelease/rogue/pak0.pak:growing"
  rm "$g/rerelease/rogue/PAK0.PAK.$ext"
done
print >"$g/rerelease/quakeex.kpf.part"
probe_is "KPF still downloading" "$g" "0|0|$all_remaster|rerelease/QuakeEX.kpf:growing"
rm "$g/rerelease/quakeex.kpf.part"

collisions() {
  local d="$1/collision"
  classic "$d"; remaster "$d/rerelease"
  fx pak0 "$d/Id1/pak0.pak"
  fx pack "$d/HIPNOTIC/pak0.pak"
  fx ogg "$d/rerelease/id1/music/TRACK02.ogg"
  probe_is "case collisions refuse only what is ambiguous" "$d" \
    "0|1|classic/rogue,$all_remaster|classic/id1/pak0.pak:case-collision,classic/hipnotic:case-collision,rerelease/id1/music/track02.ogg:case-collision"
  mkdir "$d/ReRelease"
  probe_is "colliding rerelease folders are refused" "$d" \
    "0|0|classic/rogue|classic/id1/pak0.pak:case-collision,classic/hipnotic:case-collision,rerelease:case-collision"
}
sensitive() { : >"$1/case probe"; [[ ! -e "$1/CASE PROBE" ]]; }
if sensitive "$box"; then
  collisions "$box"
else
  volume="$box/case sensitive"; mkdir "$volume"
  if hdiutil create -quiet -size 32m -fs "Case-sensitive APFS" -volname q1sp "$box/volume.dmg" &&
     hdiutil attach -quiet -nobrowse -mountpoint "$volume" "$box/volume.dmg"; then
    collisions "$volume"
    hdiutil detach -quiet -force "$volume"
  else
    print -r -- "skip sp: no case-sensitive volume available"
  fi
fi

steam="$home/Library/Application Support/Steam"
nested="$steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_2310/depot_2311"
flat="$steam/steamapps/content/app_2310/depot_2311"
common="$steam/steamapps/common/Quake"
qw() { run source 2>/dev/null; }
status() { load "$(run sp status)"; }
status
is "no sources" "$(brief)" "0|0||"
is "sp status writes no player files" "$(print -rl -- "$box/work dir/q1-metal"/*(N:t) | grep -v '^bin$' || true)" ""
is "installed stays empty before any import" "$got[sp_installed]" ""
remaster "$flat/rerelease"; settle "$flat"
qw_before=$(qw)
status
is "flat depot" "$(brief)|$got[sp_rerelease_source]|$got[sp_rerelease_dir]" "0|1|$all_remaster||depot|$flat/rerelease"
is "remaster-only depot leaves QuakeWorld untouched" "$(print -r -- "$qw_before" | grep -E '^(ready|source|depot_state|depot_paks)=')" "ready=0
source=
depot_state=downloading
depot_paks=1"
mkdir -p "$nested/id1"; fx pak0 "$nested/id1/pak0.pak"; settle "$nested"
classic "$common"; settle "$common"
status
is "each flavor uses its best source" "$(brief)|$got[sp_classic_source]|$got[sp_classic_dir]|$got[sp_rerelease_source]" \
  "1|1|$all_classic,$all_remaster||steam|$common|depot"
printf '"AppState"\n{\n\t"StateFlags"\t\t"1026"\n}\n' >"$steam/steamapps/appmanifest_2310.acf"
rm -rf "$nested"
status
is "Steam still installing is growing" "$(brief)" "0|1|$all_remaster|classic/id1/pak0.pak:growing,classic/hipnotic/pak0.pak:growing,classic/rogue/pak0.pak:growing"
qw_before=$(qw)
run sp status >/dev/null; run sp probe "$depot" >/dev/null
is "QuakeWorld source output is unchanged by sp commands" "$(qw)" "$qw_before"
is "QuakeWorld source output has no sp keys" "$(qw | grep -c '^sp_')" "0"
is "source keys and their order" "$(qw | sed 's/=.*//' | tr '\n' ' ')" \
  "ready source data data_kind in_use_path in_use_label depot depot_state depot_dir depot_paks depot_bytes depot_message steam steam_app folder_state imported_from folder_message free free_message home_config_dir home_config_present detected_config_dir detected_config_label detected_config_count imported_config_from pro_defaults_applied pref_fps pref_metal_hud pref_skip_launcher pref_debug_logging pref_game busy "
env=(Q1M_DEPOT_DIR="$depot")
status
is "explicit depot replaces both default locations" "$(brief)|$got[sp_rerelease_dir]" "1|1|$all_classic,$all_remaster||$depot/rerelease"
for form in "$depot/" "$depot/Id1/" "$depot/rerelease/" "$depot/rerelease/id1/"; do
  env=(Q1M_DEPOT_DIR="$form")
  status
  is "explicit depot ending in ${form#$box/}" "$got[sp_rerelease_ready]|$got[sp_rerelease_dir]" "1|$depot/rerelease"
done
m="$box/pair/rerelease"; fx pak0 "$m/id1/pak0.pak"; fx pak1 "$m/id1/pak1.pak"; settle "$m"
env=(Q1M_DEPOT_DIR="$m/")
status
is "trailing slash keeps a selected folder's name" "$got[sp_classic_ready]|$got[sp_rerelease_id1]" "0|bad-markers"
env=(Q1M_DEPOT_DIR=)
mkdir -p "$box/work dir/q1-metal/state"
print -r -- "$c" >"$box/work dir/q1-metal/state/folder"
status
is "folder chosen earlier is a source" "$(brief)|$got[sp_classic_source]" "1|0|$all_classic||folder"
env=()

mkdir -p "$box/two"$'\n'"sp_classic_ready=1"
load "$(run sp probe "$box/two"$'\n'"sp_classic_ready=1")"
is "line breaks in a path cannot forge keys" "$(brief)" "0|0||folder:unreadable"
run sp probe "$box/nowhere" >/dev/null; is "missing folder fails" "$?" "1"
run sp probe >/dev/null; is "probe needs a folder" "$?" "1"
is "no developer tools at runtime" "$(cat "$box/tools.calls" 2>/dev/null)" ""

print -r -- "sp: $checks checks, $failures failures"
[[ -n "${2:-}" ]] || rm -rf "$box"
(( failures == 0 ))
