#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}/q2mtl"
box=$(mktemp -d)
trap 'rm -rf "$box"' EXIT
sed -n '/^static bool ir_highlight(/,/^}/p; /^static bool brightskin_for_view(/,/^}/p' q2m_mesh.c > "$box/ir.h"
sed -n '/^static enum .* post_tier;/,/^static void gl_fog_changed(/{ /^static void gl_fog_changed(/!p; }' q2m_main.c > "$box/tiers.h"
sed -n '/^static void q2m_initial_size(/,/^}/p' q2m_main.c > "$box/init_size.h"
sed -n '/^static bool q2m_resolve_layer_size(/,/^}/p; /^static bool q2m_layer_needs_sync(/,/^}/p' q2m_device.m > "$box/layer_geom.h"
cc -std=c11 -Wall -Wextra -Werror -I. -I"$box" tools/q2m_validator.c q2m_cmdlist.c q2m_variants.c -lm -o "$box/validator"
"$box/validator"
