#!/usr/bin/env bash
# Rebuild assets/$PAK_NAME, everything the end-of-game map vote (gametypes/jca/map-vote.as)
# needs on clients:
#   - ui/porkui/jca_mapvote_v$PAGE_VERSION.rml: the vote page, from ui/jca_mapvote.rml
#   - gfx/jca/maps/<map>.jpg: a picture per rotation map
#
#   scripts/build-mapvote-pak.sh
#
# The images are the maps' own levelshots, taken from the paks in the live server's basewf (stock
# and custom), resized. A client only has a levelshot for a map it has downloaded, so the vote menu
# can't rely on those; this pak is on the pure list (map-vote.as precache), so everyone gets it.
# Maps with no levelshot in any pak are skipped (the page shows a blank box for those).
# Rerun when g_maplist (server/install/basewf/server.cfg) gains a map or the page changes, and bump
# VERSION: clients keep stale copies of a pak name they've seen and cache pages by name. VERSION
# names both the pak and the page, and must match MAPVOTE_PAGE in map-vote.as. Never reuse a
# version, and never put "pure" in the name (see the flags notes in .claude/CLAUDE.md).
# Earlier names, all retired: jca_mapshots_v1.pk3 and jca_mapshots_v2.pk3 (pictures only, test server),
# jca_mapvote_v1.pk3 (test server).
# Needs node and network access for npm. Deploy the result with scripts/deploy.sh.
set -euo pipefail

VERSION=2
PAK_NAME=jca_mapvote_v$VERSION.pk3
PAGE_VERSION=$VERSION
W=512
H=288
repo="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
basewf="${BASEWF:-$HOME/warfork/server/basewf}"
maplist=$(sed -n 's/^set g_maplist "\(.*\)".*/\1/p' "$repo/server/install/basewf/server.cfg")
tmp=$(mktemp -d "${TMPDIR:-/tmp}/jca-mapshots.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

(cd "$tmp" && npm init -y >/dev/null && npm i --no-audit --no-fund --silent sharp@0.34)
mkdir -p "$tmp/src" "$tmp/pak/gfx/jca/maps" "$tmp/pak/ui/porkui"
cp "$repo/ui/jca_mapvote.rml" "$tmp/pak/ui/porkui/jca_mapvote_v$PAGE_VERSION.rml"

# pull levelshots/<map>.{jpg,png,tga} out of whichever pak has it (case-insensitive)
python3 - "$basewf" "$tmp/src" $maplist <<'PY'
import glob, os, sys, zipfile
basewf, out, maps = sys.argv[1], sys.argv[2], sys.argv[3:]
found = {}
for pak in sorted(glob.glob(os.path.join(basewf, "*.pk3"))):
    with zipfile.ZipFile(pak) as z:
        for n in z.namelist():
            d, _, f = n.rpartition("/")
            stem, _, ext = f.rpartition(".")
            if d.lower() != "levelshots" or ext.lower() not in ("jpg", "png", "tga"):
                continue
            for m in maps:
                if stem.lower() == m.lower() and m not in found:
                    found[m] = True
                    with open(os.path.join(out, m + "." + ext.lower()), "wb") as fh:
                        fh.write(z.read(n))
for m in maps:
    print(("found   " if m in found else "MISSING ") + m)
PY

NODE_PATH="$tmp/node_modules" node - "$tmp/src" "$tmp/pak/gfx/jca/maps" "$W" "$H" <<'JS'
const fs = require("fs"), path = require("path"), sharp = require("sharp");
const [, , src, out, w, h] = process.argv;
(async () => {
    for (const f of fs.readdirSync(src)) {
        const map = f.replace(/\.[^.]+$/, "");
        await sharp(path.join(src, f)).resize(+w, +h, { fit: "cover" }).jpeg({ quality: 80 })
            .toFile(path.join(out, map + ".jpg"));
    }
})();
JS

python3 - "$tmp/pak" "$repo/assets/$PAK_NAME" <<'PY'
import os, sys, zipfile
src, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for root, _, files in sorted(os.walk(src)):
        for f in sorted(files):
            p = os.path.join(root, f)
            z.write(p, os.path.relpath(p, src))
PY
echo "wrote assets/$PAK_NAME ($(du -h "$repo/assets/$PAK_NAME" | cut -f1))"
