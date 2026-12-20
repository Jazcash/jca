#!/usr/bin/env bash
# Rebuild assets/$PAK_NAME from the flag-icons package (see build-flags.cjs).
# Needs node and network access for npm. Deploy the result with scripts/deploy.sh.
set -euo pipefail

PAK_NAME=jca_flags_v3.pk3
repo="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/jca-flags.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

(cd "$tmp" && npm init -y >/dev/null && npm i --no-audit --no-fund --silent sharp@0.34 flag-icons@7)
mkdir -p "$tmp/pak/gfx/flags"
NODE_PATH="$tmp/node_modules" node "$repo/scripts/build-flags.cjs" "$tmp/node_modules/flag-icons/flags/4x3" "$tmp/pak"
cp "$tmp/node_modules/flag-icons/LICENSE" "$tmp/pak/gfx/flags/LICENSE.txt"
echo "probe for flags.as (FLAGS_PROBE)" > "$tmp/pak/gfx/flags/${PAK_NAME%.pk3}.txt"

# a pk3 is a zip; python's zipfile so there's no dependency on the zip tool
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
