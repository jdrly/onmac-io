# Shared macOS data/cache/log directory layout for native Quakes on Mac apps. Sourced, not run.
#
#   QOM_ROOT=/abs/dir   sandbox: support/, downloads/ and logs/ under that folder
#   QOM_SHARED=1        standard macOS user folders under ~/Library/{Application Support,Caches,Logs}/Quakes on Mac
#   neither             development checkout: work/ (or QL_WORK)
QOM_NAME="Quakes on Mac"
QOM_LAYOUT=1
if [[ -n "${QOM_ROOT:-}" ]]; then
  [[ "$QOM_ROOT" == /* ]] || { print -r -- "@error QOM_ROOT must be an absolute path"; exit 1; }
  export QL_WORK="$QOM_ROOT/support" QL_DOWNLOADS="$QOM_ROOT/downloads" QL_LOGS="$QOM_ROOT/logs"
  QOM_OLD_QL="$QOM_ROOT/old/QL on Mac"
  QOM_OLD_QL_CACHE="$QOM_ROOT/old/cache"
elif [[ "${QOM_SHARED:-0}" == 1 ]]; then
  export QL_WORK="$HOME/Library/Application Support/$QOM_NAME"
  export QL_DOWNLOADS="$HOME/Library/Caches/$QOM_NAME/downloads" QL_LOGS="$HOME/Library/Logs/$QOM_NAME"
  QOM_OLD_QL="$HOME/Library/Application Support/QL on Mac"
  QOM_OLD_QL_CACHE="$HOME/Library/Caches/QL on Mac/downloads"
else
  QOM_OLD_QL="" QOM_OLD_QL_CACHE=""
fi

source "${${(%):-%x}:A:h}/common.zsh"

GAMES_DIR="$WORK/games"
SETTINGS_DIR="$WORK/settings"
BACKUPS="$WORK/backups"
RUN="$WORK/run"
LOCK="$WORK/.lock"
