#!/usr/bin/env bash
# Compile the JCA gametype on a throwaway server, without touching the live one.
#
#   scripts/compile-check.sh [<commit>]
#
# Checks the working tree's gametypes/ (or <commit>'s, if given) by starting a
# private server with its own HOME on port 44490 for ~20s and printing the script
# compiler's output. Exits 1 if the script failed to build. Must run outside the
# sandbox (it binds a UDP port). The live server owns 44400/44444; never use those.
set -euo pipefail
cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"

T=$(mktemp -d -p "$HOME" jcatest.XXXX)
trap 'rm -rf "$T"' EXIT
G="$T/.local/share/warfork-2.1/jcatest/progs/gametypes"
mkdir -p "$G"
if [ $# -ge 1 ]; then
    git archive "$1" gametypes/jca gametypes/jca.gt gametypes/jca.gtd | tar -x -C "$T"
    mv "$T/gametypes/"* "$G/"
else
    cp -r gametypes/jca gametypes/jca.gt gametypes/jca.gtd "$G/"
fi

if ss -lun 2>/dev/null | grep -q ":44490 "; then
    echo "compile-check: port 44490 is busy (another check running?); try again in a moment" >&2
    exit 2
fi

cd "$HOME/warfork/server"
HOME="$T" timeout 20 ./wf_server.x86_64 +set fs_game jcatest +set sv_port 44490 +set sv_port6 44490 \
    +set sv_http 0 +set sv_public 0 +set masterservers "" +set masterservers_steam "" \
    +set sv_useSteamAuth 0 +set g_gametype jca +map wfca1 > "$T/out.txt" 2>&1 || true

out=$(sed 's/\x1b\[[0-9;]*m//g' "$T/out.txt" | sed -n '/Initializing script/,/AI Navigation\|G_Shutdown/p' | { grep -v "Loaded script section" || true; })
echo "$out"
if ! grep -q "Initializing script" <<<"$out"; then
    echo "compile-check: the gametype never started loading; full output follows" >&2
    cat "$T/out.txt" >&2
    exit 2
fi
if grep -q "Failed to build\|^ERROR" <<<"$out"; then
    echo "compile-check: FAILED" >&2
    exit 1
fi
echo "compile-check: OK"
