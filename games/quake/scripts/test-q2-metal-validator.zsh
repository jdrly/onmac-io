#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}/q2mtl"
box=$(mktemp -d)
trap 'rm -rf "$box"' EXIT
sed -n '/^static bool ir_highlight(/,/^}/p; /^static bool brightskin_for_view(/,/^}/p' q2m_mesh.c > "$box/ir.h"
sed -n '/^static enum .* post_tier;/,/^static void gl_fog_changed(/{ /^static void gl_fog_changed(/!p; }' q2m_main.c > "$box/tiers.h"
cc -std=c11 -Wall -Wextra -Werror -I. -I"$box" tools/q2m_validator.c q2m_cmdlist.c q2m_variants.c -o "$box/validator"
"$box/validator"
