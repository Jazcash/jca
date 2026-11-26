#!/usr/bin/env bash
# Rebuild assets/$PAK_NAME: a small JPG per rotation map at gfx/jca/maps/<map>.jpg, for the
# end-of-game map vote menu (gametypes/jca/map-vote.as).
#
#   scripts/build-mapshots.sh
#
# The images are the maps' own levelshots, taken from the paks in the live server's basewf (stock
# and custom), resized. A client only has a levelshot for a map it has downloaded, so the vote menu
# can't rely on those; this pak is on the pure list (map-vote.as precache), so everyone gets it.
# Maps with no levelshot in any pak are skipped (the menu shows just the name for those).
# Rerun when g_maplist (server/install/basewf/server.cfg) gains a map, and bump the version in
# PAK_NAME (and MAPSHOTS_PAK in map-vote.as's comment) so clients don't keep a stale copy.
# Needs node and network access for npm. Deploy the result with scripts/deploy.sh.
set -euo pipefail

PAK_NAME=jca_mapshots_v1.pk3
W=256
H=144
repo="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
basewf="${BASEWF:-$HOME/warfork/server/basewf}"
maplist=$(sed -n 's/^set g_maplist "\(.*\)".*/\1/p' "$repo/server/install/basewf/server.cfg")
tmp=$(mktemp -d "${TMPDIR:-/tmp}/jca-mapshots.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

(cd "$tmp" && npm init -y >/dev/null && npm i --no-audit --no-fund --silent sharp@0.34)
mkdir -p "$tmp/src" "$tmp/pak/gfx/jca/maps"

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
