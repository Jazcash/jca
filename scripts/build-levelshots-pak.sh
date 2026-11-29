#!/usr/bin/env bash
# Rebuild assets/$PAK_NAME: our own levelshots for the rotation maps, shown on the end-of-game map
# vote page (and the loading screen), packed as levelshots/<map>.jpg plus the probe file that
# map-vote.as (LEVELSHOTS_PROBE) uses to put the pak on the pure list.
#
#   scripts/build-levelshots-pak.sh <dir of <map>.jpg files>
#
# The images are Jazcash's own screenshots, made on his PC (1920x1080, converted to 960x540 JPG at
# quality 80; full-size quality-100 copies are for the website). They aren't in git, only this pak is.
# Each file must be named exactly like the map (case included), e.g. oxodm14_130.jpg, #q3dm6.jpg.
#
# Bump VERSION whenever the images change, never reuse one, and never put "pure" in the name (see the
# flags notes in .claude/CLAUDE.md): a client that already has a pak by that name won't download it
# again, and if the contents differ it fails the pure check and can't connect. VERSION must match
# LEVELSHOTS_PROBE in gametypes/jca/map-vote.as. A new pak needs a server restart to load (not
# `maplist rebuild`), then the gametype deploy. Deploy with scripts/deploy.sh.
# v1 (2026-11-29): 69 rotation maps (not furiousheights, removed from the server that day).
set -euo pipefail

VERSION=1
PAK_NAME=jca_levelshots_v$VERSION.pk3
src="${1:?usage: $0 <dir of <map>.jpg files>}"
repo="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"

# a pk3 is a zip; python's zipfile so there's no dependency on the zip tool
python3 - "$src" "levelshots/jca_levelshots_v$VERSION.txt" "$repo/assets/$PAK_NAME" <<'PY'
import os, sys, zipfile
src, probe, out = sys.argv[1:]
jpgs = sorted((f for f in os.listdir(src) if f.lower().endswith(".jpg")), key=str.lower)
if not jpgs:
    sys.exit("no .jpg files in " + src)
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr(probe, "JCA map vote levelshots (jazcash.com/jca). 960x540 JPGs, one per rotation map.\n")
    for f in jpgs:
        z.write(os.path.join(src, f), "levelshots/" + f)
print(len(jpgs), "levelshots")
PY
echo "wrote assets/$PAK_NAME ($(du -h "$repo/assets/$PAK_NAME" | cut -f1))"
