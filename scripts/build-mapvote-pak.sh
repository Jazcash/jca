#!/usr/bin/env bash
# Rebuild assets/$PAK_NAME: the end-of-game map vote's UI page (gametypes/jca/map-vote.as), packed as
# ui/porkui/jca_mapvote_v$VERSION.rml from ui/jca_mapvote.rml. A few KB; no pictures, the page shows
# levelshots/<map>.jpg (from assets/jca_levelshots_v*.pk3, or the game's "unknown map" picture).
#
#   scripts/build-mapvote-pak.sh
#
# Bump VERSION whenever the page changes, never reuse one, and never put "pure" in the name (see the
# flags notes in .claude/CLAUDE.md). A client that already has a pak by that name won't download it
# again, and if the contents differ it fails the pure check and can't connect; it also caches pages
# by name. VERSION must match MAPVOTE_PAGE in map-vote.as. Deploy the result with scripts/deploy.sh.
# Retired names (all only ever offered on the test server): jca_mapshots_v1.pk3, jca_mapshots_v2.pk3,
# jca_mapvote_v1.pk3, jca_mapvote_v2.pk3 (those had our own map pictures in them). v3 was live from
# 2026-11-26; v4 (2026-11-27) adds the new-maps notice under the title; v5 (2026-11-28) lets players
# chat (Enter/T/Y) with the page open; v6 (2026-11-29) shows each map's title (from jazcash.com) above its file name; v7 (2026-11-29) draws
# the pictures with <img> because the stock <levelshot> element never loads in the current client; v8 (2026-12-06)
# takes our pictures from gfx/jca_levelshots/ (levelshots v3) because that element poisons levelshots/<map>.
set -euo pipefail

VERSION=8
PAK_NAME=jca_mapvote_v$VERSION.pk3
repo="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"

# a pk3 is a zip; python's zipfile so there's no dependency on the zip tool
python3 - "$repo/ui/jca_mapvote.rml" "ui/porkui/jca_mapvote_v$VERSION.rml" "$repo/assets/$PAK_NAME" <<'PY'
import sys, zipfile
src, name, out = sys.argv[1:]
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    z.write(src, name)
PY
echo "wrote assets/$PAK_NAME ($(du -h "$repo/assets/$PAK_NAME" | cut -f1))"
