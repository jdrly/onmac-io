#!/bin/zsh
# scripts/q4-config.zsh, case by case, against what its Python predecessor gave for the same cases
# (scripts/test-q4-config.expected: written on 2026-11-24 from a run in which the two agreed on
# every output, exit code and file, before the Python one was taken out). It runs anywhere and is
# there for the Mac's own awk above all, which is not the one the helper was written with.
#
#   scripts/test-q4-config.zsh            compares, says what differs, exit 1 if anything does
#   scripts/test-q4-config.zsh --print    the transcript itself (how the expected file was made)
here="${0:A:h}"; T=$(mktemp -d); n=0
mk() { mkdir -p $T/b; rm -f $T/b/*(N) $T/st.json; printf "$1" >$T/c.cfg; printf "$2" >$T/g.cfg; }
both() { # one case: the output, the exit code, the config's checksum and what was kept
  local what=$1 out; shift; (( n++ ))
  out=$(cd $T && zsh $here/q4-config.zsh "$@" 2>/dev/null; print "exit $?")
  out=${out//$T/ROOT}
  out=$(print -r -- "$out" | sed 's/the start of [0-9: -]* had/the start of WHEN had/')
  print -r -- "== $what"
  print -r -- "$out"
  print -r -- "config: $([[ -f $T/c.cfg ]] && cksum <$T/c.cfg || print none); kept: $(ls $T/b | sed 's/\.[0-9-]*$//' | LC_ALL=C sort | tr '\n' ' ')"
}
transcript() {
C='seta r_useSMP "1"\r\nseta r_forceAmbient "0.3"\r\nSETA  Sensitivity\t"3.5"\r\nseta si_map "mp/q4dm1"\r\nseta name "J\\xe1n \\\\ x"\r\nseta ui_name "a b"\r\nseta empty ""\r\nbind "w" "_forward"\r\nseta si_map "second"\r\n'
mk "$C" 'set si_map mp/q4dm7\nSET g_doubleVision 0\r\nseta sensitivity "2"\n set empty "x"  \n// a comment\nset novalue\n'
for name in r_useSMP sensitivity SENSITIVITY si_map name ui_name empty missing bind; do both "get $name" get c.cfg $name; done
both "get from no file" get none.cfg x
both "record" record st.json c.cfg g.cfg -- -applaunch 2210 +set fs_game q4max +set r_useSMP 0 +seta R_ForceAmbient 0.5 +exec glmt.cfg +set si_map mp/a +set ui_name "a b" +spawnServer
# the game exits and saves the start's values, one of them changed by the player meanwhile
for s in zsh; do perl -pi -e 's/seta si_map "mp\/q4dm1"/seta si_map "mp\/q4dm7"/; s/seta r_useSMP "1"/seta r_useSMP "0"/; s/seta r_forceAmbient "0.3"/seta r_forceAmbient "0.9"/; s/Sensitivity\t"3.5"/Sensitivity\t"2"/; s/seta empty ""/seta empty "x"/' $T/c.cfg; done
both "putback" putback st.json b
both "putback again (no state)" putback st.json b
both "set replaces" set c.cfg r_forceAmbient 0 b
both "set the same again" set c.cfg r_forceAmbient 0 b
both "set adds" set c.cfg g_new 3
both "set keeps case of the line" set c.cfg SENSITIVITY 4.25 b
both "set refuses a quote" set c.cfg a 'b"c'
both "set refuses a name" set c.cfg 'a b' 1
both "set without a config" set none.cfg a 1
mk 'seta a "1"\nseta b "2"' 'set a 5\n'       # LF lines, no newline at the end
both "record LF" record st.json c.cfg g.cfg -- +set b 7
for s in zsh; do perl -pi -e 's/seta a "1"/seta a "5"/; s/seta b "2"/seta b "7"/' $T/c.cfg; done
both "putback LF, no final newline" putback st.json b
both "set adds to a file without a final newline" set c.cfg c 9
mk '' ''
both "record on an empty config" record st.json c.cfg g.cfg -- +set a 1
both "set on an empty config" set c.cfg a 1
# a note in the layout the Python one wrote (a leftover across versions)
mk 'seta x "new"\r\nseta y "mine"\r\n' ''
printf '{\n "config": "%s",\n "when": "2026-11-24 19:00:00",\n "items": [\n  {\n   "name": "x",\n   "set": "new",\n   "old": "old"\n  },\n  {\n   "name": "y",\n   "set": "other",\n   "old": "keep"\n  }\n ]\n}' "$T/c.cfg" >$T/st.json
both "putback of a note the Python one wrote" putback st.json b
}
if [[ "${1:-}" == --print ]]; then transcript; rm -rf $T; exit 0; fi
got=$(transcript); rm -rf $T
if [[ "$got" == "$(<$here/test-q4-config.expected)" ]]; then print -r -- "q4-config.zsh: $(print -r -- "$got" | grep -c "^== ") cases as expected"; exit 0; fi
diff <(print -r -- "$got") $here/test-q4-config.expected | head -30
print -r -- "q4-config.zsh: DIFFERS from what is expected (above)"; exit 1
