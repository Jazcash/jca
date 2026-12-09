#!/usr/bin/env bash
# Build assets/jca_jazhud_v$VERSION.pk3 from hud/jazhud/ (JazHUD, see .claude/CLAUDE.md "JazHUD").
# The gametype pure-lists it through its probe file (JAZHUD_PROBE in jazhud.as), so every player
# downloads it on joining; they switch to it themselves with `cg_clientHUD jazhud`.
#
# Any change to the HUD means a new VERSION (and JAZHUD_PROBE to match): a client that already has a pak
# of this name never downloads it again, and one whose copy differs fails the pure check and can't join.
# Never give it a name ending in "pure" (clients refuse to download those, see the flags notes).
#
# History: v1 2026-12-09, the first version (four 75HP segments, flag MESSAGE_OTHER == 3751).
set -euo pipefail

VERSION=1
repo="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
out="$repo/assets/jca_jazhud_v$VERSION.pk3"
[ -e "$out" ] && { echo "$out already exists: bump VERSION instead of rebuilding a released pak" >&2; exit 1; }

python3 - "$repo/hud/jazhud" "$out" "huds/jca_jazhud_v$VERSION.txt" <<'PY'
import os, sys, zipfile
src, out, probe = sys.argv[1:4]
fixed = (2026, 1, 1, 0, 0, 0)  # fixed timestamps, so the same sources give the same bytes
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for root, dirs, files in os.walk(src):
        dirs.sort()
        for f in sorted(files):
            p = os.path.join(root, f)
            info = zipfile.ZipInfo(os.path.relpath(p, src).replace(os.sep, "/"), fixed)
            info.compress_type = zipfile.ZIP_DEFLATED
            with open(p, "rb") as fh:
                z.writestr(info, fh.read())
    info = zipfile.ZipInfo(probe, fixed)
    info.compress_type = zipfile.ZIP_DEFLATED
    z.writestr(info, "JazHUD probe: the gametype pure-lists the pak holding this file.\n")
PY
echo "wrote ${out#"$repo/"} ($(du -h "$out" | cut -f1))"
