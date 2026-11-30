#!/usr/bin/env bash
# Rebuild assets/$PAK_NAME: ui/shaders/zz_jca_levelshots.shader, which overrides map paks' own
# "levelshots/<map>" shaders so the map vote page shows our pictures (jca_levelshots_v<N>.pk3), plus
# the probe file that map-vote.as (LEVELSHOT_SHADERS_PROBE) uses to put the pak on the pure list.
#
#   scripts/build-levelshot-shaders-pak.sh
#
# Bump VERSION whenever the shader changes, never reuse one, and never put "pure" in the name (see the
# flags notes in .claude/CLAUDE.md). VERSION must match LEVELSHOT_SHADERS_PROBE in
# gametypes/jca/map-vote.as. A new pak needs a server restart to load. Deploy with scripts/deploy.sh.
# v1 (2026-11-30): 50u1ca1.
set -euo pipefail

VERSION=1
PAK_NAME=jca_lsshaders_v$VERSION.pk3
repo="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"

python3 - "$repo/ui/shaders/zz_jca_levelshots.shader" "levelshots/jca_lsshaders_v$VERSION.txt" "$repo/assets/$PAK_NAME" <<'PY'
import sys, zipfile
shader, probe, out = sys.argv[1:]
# fixed timestamps so a rebuild of the same files gives the same pak
def info(name):
    i = zipfile.ZipInfo(name, date_time=(2026, 11, 30, 0, 0, 0))
    i.compress_type = zipfile.ZIP_DEFLATED
    i.external_attr = 0o644 << 16
    return i
with zipfile.ZipFile(out, "w") as z:
    z.writestr(info(probe), "JCA levelshot shader overrides (jazcash.com/jca).\n")
    z.writestr(info("scripts/zz_jca_levelshots.shader"), open(shader, "rb").read())
PY
echo "wrote assets/$PAK_NAME ($(du -h "$repo/assets/$PAK_NAME" | cut -f1))"
