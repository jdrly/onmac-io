#!/bin/zsh
emulate -R zsh
setopt pipe_fail no_unset extended_glob
export LC_ALL=C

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

saved() {
  [[ -f "$1" ]] || return 1
  Q_NAME="$2" awk "$AWK_PARSE"'
    BEGIN { want = tolower(ENVIRON["Q_NAME"]) }
    { if (parse($0) && tolower(P_name) == want) { print P_val; found = 1; exit } }
    END { exit !found }' "$1"
}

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

json() { local s=${1//\\/\\\\}; print -rn -- "\"${s//\"/\\\"}\""; }
unjson() { local s=${1//\\\"/\"}; print -rn -- "${s//\\\\/\\}"; }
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
          value=${value%%[[:space:]]#}
          while [[ "$value" == \"* ]]; do value=${value#\"}; done
          while [[ "$value" == *\" ]]; do value=${value%\"}; done
          note "$name" "$value"
        fi
      done <"$cfg"
    fi
    items=() lines=()
    for k in $order; do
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
    print -u2 -r -- "usage: q4-config.zsh {get CONFIG NAME | record STATE CONFIG CFG -- ARGS | putback STATE [BACKUPS] | set CONFIG NAME VALUE [BACKUPS]}"
    exit 2 ;;
esac
