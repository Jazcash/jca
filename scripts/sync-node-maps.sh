#!/bin/bash
# Makes every game node's maps the same as this box's (the hub): copies each pak in ~/warfork/server/basewf that isn't
# Steam's own (data*.pk3, modules_*.pk3) and the map titles in the game home's maps/*.txt, and moves paks the hub
# doesn't have to the node's ~/warfork/removed-paks. Nodes come from ~/jca-data/nodes.json (scripts/nodes.sh).
#
#   scripts/sync-node-maps.sh [--dry-run]
#
# Run it after installing or removing maps here (the warfork-add-maps skill does). Like here, new paks only load at
# the node's next restart: queue one when it's empty (scripts/rcon.py --server <id> who).
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/nodes.sh

n=()
[ "${1:-}" = "--dry-run" ] && n=(-n)
INSTALL="$HOME/warfork/server/basewf"
HOME_DIR="$HOME/.local/share/warfork-2.1/basewf"
HUB_PAKS="$(cd "$INSTALL" && ls -1 *.pk3)"
failed=()

while read -r id target <&3; do
    echo "== $id ($target)"
    if "${JCA_RSYNC[@]}" -a -i "${n[@]}" \
            --exclude='/data*.pk3' --exclude='/modules_*.pk3' --include='/*.pk3' --exclude='*' \
            "$INSTALL/" "$target:warfork/server/basewf/" \
        && "${JCA_RSYNC[@]}" -a -i "${n[@]}" "$HOME_DIR/maps/" "$target:.local/share/warfork-2.1/basewf/maps/" \
        && "${JCA_SSH[@]}" "$target" "bash -c $(printf %q '
            cd ~/warfork/server/basewf && mkdir -p ../../removed-paks && hub=$(cat)
            for p in *.pk3; do
                case "$p" in data*.pk3|modules_*.pk3) continue;; esac
                grep -qxF "$p" <<<"$hub" && continue
                if [ "$1" = 1 ]; then echo "would move $p to removed-paks"; else mv -v "$p" ../../removed-paks/; fi
            done') _ ${n:+1}" <<<"$HUB_PAKS"; then
        :
    else
        echo "  $id: FAILED (run it again once it's reachable)" >&2
        failed+=("$id")
    fi
done 3< <(jca_nodes)

[ ${#failed[@]} -eq 0 ]
