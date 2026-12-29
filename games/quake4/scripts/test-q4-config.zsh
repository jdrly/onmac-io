#!/bin/zsh
set -euo pipefail
here="${0:A:h}"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
source "$here/q4-metal.zsh" status >/dev/null
printf '%s\r\n' 'SETA cg_drawGun "OFF"; cg_forceModel True' 'cg_brightskins FALSE' \
  'cg_crosshairblink Off; cg_hitmarker false' 'cg_drawspeed 0; cg_itemtimers On' \
  'cg_lagometer False; cg_fov 112' 'rate 100; com_maxfps 2000' \
  'seta fs_game "q4max"' 'bind w "_forward; echo go"' > "$tmp/in.cfg"
printf '%s' 'name "Marine One"' >> "$tmp/in.cfg"
q4m_translate_cfg_file "$tmp/in.cfg" "$tmp/out.cfg" || exit 1
diff -u - "$tmp/out.cfg" <<'CFG'
seta ui_showGun "0"
seta g_forceModel "model_player_tactical_transfer_bright"
seta g_forceStroggModel "model_player_tactical_transfer_bright"
seta g_forceMarineModel "model_player_marine_helmeted_bright"
seta cl_player_brightskin_enemy "0"
seta hud_crosshairHitFlash "0"
seta hud_hitMarker "0"
seta hud_showSpeed "0"
seta hud_itemTimers "1"
seta net_clientLagOMeter "0"
seta g_fov "112"
seta net_clientMaxRate "16000"
seta com_maxfps "1000"
bind w "_forward; echo go"
seta ui_name "Marine One"
CFG
[[ "$Q4M_IMPORTED_MAXFPS" == 1000 ]]
print 'q4-metal config import passed'
