QOM_NAME="Quakes on Mac"
if [[ -n "${QOM_ROOT:-}" ]]; then
  [[ "$QOM_ROOT" == /* ]] || { print -r -- "@error QOM_ROOT must be an absolute path"; exit 1; }
  export QL_WORK="$QOM_ROOT/support" QL_DOWNLOADS="$QOM_ROOT/downloads" QL_LOGS="$QOM_ROOT/logs"
elif [[ "${QOM_SHARED:-0}" == 1 ]]; then
  export QL_WORK="$HOME/Library/Application Support/$QOM_NAME"
  export QL_DOWNLOADS="$HOME/Library/Caches/$QOM_NAME/downloads" QL_LOGS="$HOME/Library/Logs/$QOM_NAME"
fi

source "${${(%):-%x}:A:h}/common.zsh"

GAMES_DIR="$WORK/games"
