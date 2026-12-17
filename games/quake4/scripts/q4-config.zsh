#!/bin/zsh
# Quake 4's saved config against what a start sets. (zsh and awk only: an app runs this on a Mac
# that may have no Python. /usr/bin/python3 there is a stub that opens Apple's installer for the
# command line tools.)
#
# The game saves its archived variables with the values they have when it exits, whoever set them:
# a `+set` on the command line or a `set` in an executed file ends up in Quake4Config.cfg as the
# player's own. So a start records what it is about to set next to what the config has, and when
# the game has gone the config's lines are put back: only for the names the start set, and only
# where the config still holds the start's value (a value changed in the game is the player's).
#
#   q4-config.zsh get CONFIG NAME                 the saved value, exit 1 if the config has none
#   q4-config.zsh record STATE CONFIG CFG -- ARGS a start: CFG is the executed file (set NAME
#                                                 VALUE lines), ARGS the game's command line
#                                                 (+set NAME VALUE among them)
#   q4-config.zsh putback STATE [BACKUPS]         after the game: the lines back, STATE removed;
#                                                 the file as the game left it is kept in BACKUPS
#   q4-config.zsh set CONFIG NAME VALUE [BACKUPS] one saved value written (a launcher's switch that
#                                                 owns that value): the line replaced, or added
#                                                 where the config has none; the file as it was
#                                                 is kept in BACKUPS. Not while the game runs: it
#                                                 writes the file anew when it exits. Exit 1 if
#                                                 there is no config.
#
# The config is CRLF text with lines `seta name "value"`; nothing else of it is touched, byte for
# byte. STATE is a small JSON file (the config's path, when, and for each name what the start set
# and what the config had); this script reads only what it or its Python predecessor wrote.
emulate -R zsh
setopt pipe_fail no_unset extended_glob
export LC_ALL=C

# One line of the config, taken apart (awk, for both the reading and the rewriting): a line is
# `seta` in any case, blanks, the name, blanks, a quoted value. P_pre is the line up to and with
# the opening quote, P_val the value, P_post the rest from the closing quote on.
AWK_PARSE='
function parse(l,   rest, i) {
  if (tolower(substr(l, 1, 4)) != "seta") return 0
  rest = substr(l, 5)
  if (!match(rest, /^[ \t]+/)) return 0
  i = 4 + RLENGTH; rest = substr(l, i + 1)
  if (!match(rest, /^[^ \t]+/)) return 0
  P_name = substr(rest, 1, RLENGTH); i += RLENGTH; rest = substr(l, i + 1)
  if (!match(rest, /^[ \t]+"/)) return 0
  i += RLENGTH; rest = substr(l, i + 1)
  if (!match(rest, /^[^"\r]*"/)) return 0
  P_val = substr(rest, 1, RLENGTH - 1)
  P_pre = substr(l, 1, i); P_post = substr(rest, RLENGTH)
  return 1
}'

# saved CONFIG NAME: the value of the first line for that name, exit 1 if there is none
saved() {
  [[ -f "$1" ]] || return 1
  Q_NAME="$2" awk "$AWK_PARSE"'
    BEGIN { want = tolower(ENVIRON["Q_NAME"]) }
    { if (parse($0) && tolower(P_name) == want) { print P_val; found = 1; exit } }
    END { exit !found }' "$1"
}

# rewrite FILE NAME NEW [ONLYIF]: the first line for that name gets the value NEW (with ONLYIF:
# only if it has that value now). FILE is written anew in place, every other byte as it was.
# Exit 0 if a line changed, 3 if not.
rewrite() {
  local file=$1 changed=3
  Q_NAME="$2" Q_NEW="$3" Q_IF="${4-}" Q_COND="${4+1}" awk "$AWK_PARSE"'
    BEGIN { want = tolower(ENVIRON["Q_NAME"]); new = ENVIRON["Q_NEW"]; cond = ENVIRON["Q_COND"] != ""; onlyif = ENVIRON["Q_IF"] }
    {
      if (!seen && parse($0) && tolower(P_name) == want) {
        seen = 1
        if ((!cond || P_val == onlyif) && P_val != new) { printf "%s%s%s\n", P_pre, new, P_post; changed = 1; next }
      }
      printf "%s\n", $0
    }
    END { exit (changed ? 0 : 3) }' "$file" >"$file.rewrite" && changed=0
  if (( changed == 0 )); then
    # (awk ends every line with a newline: a file whose last line had none gets it taken off again)
    if [[ -s "$file" && "$(tail -c 1 "$file" | od -An -c | tr -d ' ')" != '\n' ]]; then
      local n=$(( $(wc -c <"$file.rewrite") - 1 ))
      head -c $n "$file.rewrite" >"$file.rewrite2" && mv -f "$file.rewrite2" "$file.rewrite"
    fi
    mv -f "$file.rewrite" "$file"
  else
    rm -f "$file.rewrite"
  fi
  return $changed
}

json() { local s=${1//\\/\\\\}; print -rn -- "\"${s//\"/\\\"}\""; }                 # a string, as JSON
unjson() { local s=${1//\\\"/\"}; print -rn -- "${s//\\\\/\\}"; }                 # and back
JSON_STRING='"((\\.|[^"\\])*)"'

case "${1:-}" in
  get)
    (( $# >= 3 )) || { print -u2 -r -- "usage: q4-config.zsh get CONFIG NAME"; exit 2; }
    saved "$2" "$3" ;;

  record)
    (( $# >= 4 )) || { print -u2 -r -- "usage: q4-config.zsh record STATE CONFIG CFG -- ARGS"; exit 2; }
    state=$2 config=$3 cfg=$4
    args=()
    (( ${argv[(I)--]} )) && args=("${(@)argv[${argv[(i)--]}+1,-1]}")
    # (name, value) pairs in the order they are first set; a later one of a name replaces the value
    typeset -A names values
    order=()
    note() { local k=${1:l}; (( ${+names[$k]} )) || order+=("$k"); names[$k]=$1; values[$k]=$2; }
    i=1
    while (( i + 2 <= $#args )); do
      if [[ "${args[i]:l}" == (+set|+seta) ]]; then note "${args[i+1]}" "${args[i+2]}"; (( i += 3 )); else (( i += 1 )); fi
    done
    if [[ -f "$cfg" ]]; then
      while IFS= read -r line || [[ -n "$line" ]]; do
        line=${line%$'\r'}
        if [[ "$line" =~ '^[[:space:]]*[sS][eE][tT][aA]?[[:space:]]+([^[:space:]]+)[[:space:]]+(.*)$' ]]; then
          name=${match[1]} value=${match[2]}
          value=${value%%[[:space:]]#}                    # the value without blanks at its end
          while [[ "$value" == \"* ]]; do value=${value#\"}; done
          while [[ "$value" == *\" ]]; do value=${value%\"}; done
          note "$name" "$value"
        fi
      done <"$cfg"
    fi
    items=() lines=()
    for k in $order; do
      # (a name the config does not have is not an archived one, or the config is new: nothing to
      # put back)
      if old=$(saved "$config" "${names[$k]}") && [[ "$old" != "${values[$k]}" ]]; then
        items+=("  {\"name\": $(json "${names[$k]}"), \"set\": $(json "${values[$k]}"), \"old\": $(json "$old")}")
        lines+=("${names[$k]}: the config has \"$old\", this start sets \"${values[$k]}\" (put back when the game has gone)")
      fi
    done
    {
      print -r -- "{"
      print -r -- " \"config\": $(json "$config"),"
      print -r -- " \"when\": $(json "$(date '+%Y-%m-%d %H:%M:%S')"),"
      print -r -- " \"items\": ["
      for (( i = 1; i <= $#items; i++ )); do print -r -- "${items[i]}$( (( i < $#items )) && print -n , )"; done
      print -r -- " ]"
      print -r -- "}"
    } >"$state"
    (( $#lines == 0 )) || print -r -l -- $lines ;;

  putback)
    (( $# >= 2 )) || { print -u2 -r -- "usage: q4-config.zsh putback STATE [BACKUPS]"; exit 2; }
    state=$2 keep=${3:-}
    [[ -f "$state" ]] || exit 0
    text=$(<"$state")
    [[ "$text" =~ '"config":[[:space:]]*'$JSON_STRING ]] || { rm -f "$state"; exit 0; }
    config=$(unjson "${match[1]}")
    when="?"
    [[ ! "$text" =~ '"when":[[:space:]]*'$JSON_STRING ]] || when=$(unjson "${match[1]}")
    done_lines=()
    if [[ -f "$config" ]]; then
      work="$config.putback"
      cp -p "$config" "$work"
      rest=$text
      while [[ "$rest" =~ '"name":[[:space:]]*'$JSON_STRING',[[:space:]]*"set":[[:space:]]*'$JSON_STRING',[[:space:]]*"old":[[:space:]]*'$JSON_STRING ]]; do
        name=$(unjson "${match[1]}") was=$(unjson "${match[3]}") old=$(unjson "${match[5]}")
        rest=${rest[MEND+1,-1]}
        if rewrite "$work" "$name" "$old" "$was"; then
          done_lines+=("$name: \"$old\" again (the start of $when had set \"$was\")")
        fi
      done
      if (( $#done_lines )); then
        if [[ -n "$keep" ]]; then
          mkdir -p "$keep"
          cp -p "$config" "$keep/Quake4Config.cfg.as-the-game-left-it.$(date +%Y%m%d-%H%M%S)"
        fi
        mv -f "$work" "$config"
      else
        rm -f "$work"
      fi
    fi
    rm -f "$state"
    (( $#done_lines == 0 )) || print -r -l -- $done_lines ;;

  set)
    (( $# >= 4 )) || { print -u2 -r -- "usage: q4-config.zsh set CONFIG NAME VALUE [BACKUPS]"; exit 2; }
    config=$2 name=$3 value=$4 keep=${5:-}
    if [[ ! "$name" =~ '^[A-Za-z_][A-Za-z0-9_]*$' || "$value" == *[\"$'\r\n']* ]]; then
      print -u2 -r -- "not a variable's name, or a value with a quote or a line end in it"
      exit 2
    fi
    [[ -f "$config" ]] || exit 1
    if now=$(saved "$config" "$name") && [[ "$now" == "$value" ]]; then exit 0; fi
    work="$config.set"
    cp -p "$config" "$work"
    if saved "$config" "$name" >/dev/null; then
      rewrite "$work" "$name" "$value" || true
    else
      # no line for it yet: one more, with the file's own line ends
      eol=$'\n'
      [[ ! -s "$config" ]] || ! LC_ALL=C grep -q $'\r$' "$config" || eol=$'\r\n'
      [[ -s "$config" ]] || eol=$'\r\n'
      [[ ! -s "$work" || "$(tail -c 1 "$work" | od -An -c | tr -d ' ')" == '\n' ]] || print -rn -- "$eol" >>"$work"
      print -rn -- "seta $name \"$value\"$eol" >>"$work"
    fi
    if [[ -n "$keep" ]]; then
      mkdir -p "$keep"
      cp -p "$config" "$keep/Quake4Config.cfg.before-$name.$(date +%Y%m%d-%H%M%S)"
    fi
    mv -f "$work" "$config" ;;

  *)
    sed -n '2,/^emulate/p' "$0" | sed '$d' >&2
    exit 2 ;;
esac
