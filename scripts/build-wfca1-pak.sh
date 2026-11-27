#!/usr/bin/env bash
# Rebuild assets/map_wfca1.pk3: wfca1 (a stock map in the rotation) on its own.
#
#   scripts/build-wfca1-pak.sh [<stock pak>]
#
# The stock maps all ship in one pak, data1_21pure.pk3. On 2026-11-27 Jazcash had every map that isn't
# in the rotation taken off the server, so that pak was moved out of the server's basewf (to
# ~/warfork/removed-paks/, see .claude/docs/server.md#maps) and wfca1, the only rotation map in it, was
# given this pak of its own. The pak can't just be edited instead: its name makes it pure, so clients
# check it against their own copy and a changed one locks everyone out (see the flags notes in
# .claude/CLAUDE.md). Only maps/wfca1.bsp moves: its levelshot, minimap and bot navigation are in
# data0_21.pk3, which stays. Clients still have wfca1 in their own data1_21pure.pk3, but the pure list
# names this pak, so they download it (~6MB) once.
#
# Never put "pure" in the name, and never change the contents under the same name (a client that
# has it won't download it again and then fails the pure check). Deploy the result with scripts/deploy.sh.
set -euo pipefail

src="${1:-$HOME/warfork/removed-paks/data1_21pure.pk3}"
[ -f "$src" ] || src="$HOME/warfork/server/basewf/data1_21pure.pk3"
repo="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"

# a pk3 is a zip; python's zipfile so there's no dependency on the zip tool. The bsp keeps its
# original bytes and timestamp, so the map checksum is the same as in the stock pak.
python3 - "$src" "$repo/assets/map_wfca1.pk3" <<'PY'
import sys, zipfile
src, out = sys.argv[1:]
with zipfile.ZipFile(src) as z:
    info = z.getinfo("maps/wfca1.bsp")
    data = z.read(info)
entry = zipfile.ZipInfo("maps/wfca1.bsp", date_time=info.date_time)
entry.compress_type = zipfile.ZIP_DEFLATED
with zipfile.ZipFile(out, "w") as z:
    z.writestr(entry, data, compresslevel=9)
PY
echo "wrote assets/map_wfca1.pk3 ($(du -h "$repo/assets/map_wfca1.pk3" | cut -f1)) from $src"
