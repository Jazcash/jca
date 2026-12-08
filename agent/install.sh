#!/bin/bash
# Updates this box's jca-agent from a directory holding a commit's agent/ files (jca-agent.mjs, jca-agent.service).
# Run by scripts/deploy.sh on the hub and, over SSH, on every game node; not meant to be run by hand.
#
#   install.sh [--dry-run] <dir>
#
# Only updates a box where the agent is already installed (jazcash-server scripts/setup-game-node.sh does that, with
# the token in /etc/jca-agent.env). The unit is rendered with this box's user and home, and the node binary already in
# its installed unit (fnm's on London, Debian's /usr/bin/node on Nuremberg). Restarts the agent only when something
# changed: that never touches the game, and the agent carries on from its saved position (~/.local/state/jca-agent.json).
# Prints one line saying what it did.
set -euo pipefail

dry=0
if [ "${1:-}" = --dry-run ]; then dry=1; shift; fi
src="${1:?usage: install.sh [--dry-run] <dir>}"
UNIT=/etc/systemd/system/jca-agent.service
DEST="$HOME/jca-agent"

if [ ! -f "$UNIT" ]; then
    echo "agent: not installed on this box (jazcash-server setup-game-node.sh), skipped"
    exit 0
fi
node=$(sed -n -E 's#^ExecStart=([^ ]+) .*#\1#p' "$UNIT")
[ -n "$node" ] || { echo "agent: FAILED, can't read the node binary from $UNIT" >&2; exit 1; }
rendered=$(mktemp)
trap 'rm -f "$rendered"' EXIT
sed "s#@USER@#$(id -un)#g; s#@HOME@#$HOME#g; s#@NODE@#$node#g" "$src/jca-agent.service" >"$rendered"

changed=()
cmp -s "$src/jca-agent.mjs" "$DEST/jca-agent.mjs" || changed+=(jca-agent.mjs)
cmp -s "$rendered" "$UNIT" || changed+=(jca-agent.service)
if [ ${#changed[@]} -eq 0 ]; then
    echo "agent: up to date"
    exit 0
fi
if [ $dry -eq 1 ]; then
    echo "agent: would update ${changed[*]} and restart it"
    exit 0
fi

mkdir -p "$DEST"
cp "$src/jca-agent.mjs" "$DEST/jca-agent.mjs.tmp" && mv "$DEST/jca-agent.mjs.tmp" "$DEST/jca-agent.mjs"
if [[ " ${changed[*]} " == *" jca-agent.service "* ]]; then
    sudo -n install -m 644 "$rendered" "$UNIT"
    sudo -n systemctl daemon-reload
fi
sudo -n systemctl restart jca-agent
sleep 3
if systemctl is-active -q jca-agent; then
    echo "agent: updated ${changed[*]}, restarted"
else
    echo "agent: FAILED, updated ${changed[*]} but it isn't running (journalctl -u jca-agent)" >&2
    exit 1
fi
