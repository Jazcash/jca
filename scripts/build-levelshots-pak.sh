#!/usr/bin/env bash
# Rebuild assets/$PAK_NAME: our own levelshots for the rotation maps, shown on the end-of-game map
# vote page, packed as gfx/jca_levelshots/<map>.jpg (since v3) plus the probe file that map-vote.as
# (LEVELSHOTS_PROBE) uses to put the pak on the pure list.
#
#   scripts/build-levelshots-pak.sh <dir of <map>.jpg files | an earlier levelshots .pk3>
#
# Why not levelshots/<map>.jpg (v1, v2): the stock <levelshot> element (callvote map menu, server
# browser) never loads a picture in the current client and caches the Warfork logo fallback as shader
# "levelshots/<map>", the very name our <img src="/levelshots/<map>.jpg"> asks for, so the vote showed
# the logo (or nothing) for any map the player had seen in those menus. See the map vote notes in
# .claude/CLAUDE.md. Given a .pk3, the script takes every levelshots/*.jpg and gfx/jca_levelshots/*.jpg
# in it, so the old layout (e.g. a pak from Jazcash's warfork-add-maps skill) converts as it is.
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
# v2 (2026-12-06): v1 plus 17 new: cwL3, cwM5, cwM6, cwS1 and 13 maps installed that day but not in the
#   rotation yet (aow-fragland_b7-1 bubdm1 burning1 firstrebirth jaxdm8 lastarena oxodm3 q3ngiarena2
#   reactor revolve sf3dm1 storm3tourney8 ts_ca1). 86 images, 6.5MB. Built on Jazcash's PC by the
#   warfork-add-maps Claude skill (~/.claude/skills/warfork-add-maps there), which merges the previous
#   pak with the new images into this same layout, so this script isn't needed for that.
# v3 (2026-12-06): v2's 86 images moved to gfx/jca_levelshots/ (built from the v2 pak by this script).
#   The skill on Jazcash's PC still writes levelshots/<map>.jpg: run its pak through this script.
# v4 (2026-12-22): v3 with firstrebirth and oxodm1 renamed to firstrebirth_visfix and oxodm1_spawnfix, the
#   fixed maps that replaced them. 86 images.
set -euo pipefail

VERSION=4
PAK_NAME=jca_levelshots_v$VERSION.pk3
src="${1:?usage: $0 <dir of <map>.jpg files | levelshots .pk3>}"
repo="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"

# a pk3 is a zip; python's zipfile so there's no dependency on the zip tool
# DIR must match LEVELSHOTS_DIR in gametypes/jca/map-vote.as and the page (ui/jca_mapvote.rml)
DIR=gfx/jca_levelshots
python3 -I - "$src" "$DIR/jca_levelshots_v$VERSION.txt" "$repo/assets/$PAK_NAME" "$DIR" <<'PY'
import os, sys, zipfile
src, probe, out, d = sys.argv[1:]
imgs = {}  # map file name -> bytes
if os.path.isdir(src):
    for f in os.listdir(src):
        if f.lower().endswith(".jpg"):
            with open(os.path.join(src, f), "rb") as fh:
                imgs[f] = fh.read()
else:
    with zipfile.ZipFile(src) as zin:
        for n in zin.namelist():
            folder, _, f = n.rpartition("/")
            if folder.lower() in ("levelshots", d) and f.lower().endswith(".jpg"):
                imgs[f] = zin.read(n)
if not imgs:
    sys.exit("no .jpg files in " + src)
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr(probe, "JCA map vote levelshots (jazcash.com/jca). 960x540 JPGs, one per map.\n")
    for f in sorted(imgs, key=str.lower):
        z.writestr(d + "/" + f, imgs[f])
print(len(imgs), "levelshots")
PY
echo "wrote assets/$PAK_NAME ($(du -h "$repo/assets/$PAK_NAME" | cut -f1))"
