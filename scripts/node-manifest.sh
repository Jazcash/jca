#!/bin/bash
# Prints what this box's JCA game server runs, one "<category>\t<item>\t<value>" line each, for scripts/check-nodes.sh
# (which runs it here and, over SSH with `bash -s`, on every node, then compares). Read-only.
#
#   node-manifest.sh [--full] [<config file>...] [-- <systemd file>...]
#
# Config files are paths relative to home (warfork/server/basewf/server.cfg), systemd files paths under
# /etc/systemd/system. Paks are compared by size unless --full (sha1 of every pak, ~1.3GB of reading, niced).
# Anything that legitimately differs per box is normalised: the home dir, the unit's user and the agent's node binary.
set -u
cd

full=0
if [ "${1:-}" = --full ]; then full=1; shift; fi
configs=()
units=()
while [ $# -gt 0 ] && [ "$1" != -- ]; do configs+=("$1"); shift; done
[ "${1:-}" = -- ] && shift
units=("$@")

BASEWF=warfork/server/basewf
WRITE=.local/share/warfork-2.1/basewf
sha() { sha1sum "$1" 2>/dev/null | cut -c1-12; }
normalise() { sed -e '/^[[:space:]]*#/d' -e "s#$HOME#@HOME@#g" -e 's#^User=.*#User=@USER@#' -e 's#^ExecStart=[^ ]*/node #ExecStart=@NODE@ #' "$1" | sha1sum | cut -c1-12; }
out() { printf '%s\t%s\t%s\n' "$1" "$2" "${3:-missing}"; }

# the gametype as deployed
find "$BASEWF/progs/gametypes" -path '*/gametypes/jca*' -type f 2>/dev/null | sort | while read -r f; do
    out gametype "${f#"$BASEWF"/progs/gametypes/}" "$(sha "$f")"
done

# map and JCA paks (not Steam's own: those are under engine)
for f in "$BASEWF"/*.pk3; do
    [ -e "$f" ] || continue
    name=${f##*/}
    case "$name" in data*.pk3|modules_*.pk3) out engine "$name" "$(stat -c %s "$f")"; continue ;; esac
    if [ $full = 1 ]; then out paks "$name" "$(nice -n 19 ionice -c3 sha1sum "$f" | cut -c1-12)"; else out paks "$name" "$(stat -c %s "$f")"; fi
done

# the engine (steamcmd updates each box at its own restarts)
out engine wf_server.x86_64 "$(sha warfork/server/wf_server.x86_64)"
[ -f warfork/server/commit.txt ] && out engine commit.txt "$(tr -d '\n' < warfork/server/commit.txt | cut -c1-40)"

# map titles: every maps/*.txt (deploy-config and sync-node-maps both put them there)
for f in "$WRITE"/maps/*.txt; do
    [ -e "$f" ] && out maptitles "${f##*/}" "$(sha "$f")"
done

# config files from the jca repo's server/ (each box keeps its own server-secrets.cfg, never compared)
for f in "${configs[@]+"${configs[@]}"}"; do
    out configs "$f" "$(sha "$f")"
done
for f in "${units[@]+"${units[@]}"}"; do
    if [ -f "/etc/systemd/system/$f" ]; then out systemd "$f" "$(normalise "/etc/systemd/system/$f")"; else out systemd "$f"; fi
done

# the agent
out agent jca-agent.mjs "$(sha jca-agent/jca-agent.mjs)"
if [ -f /etc/systemd/system/jca-agent.service ]; then out agent jca-agent.service "$(normalise /etc/systemd/system/jca-agent.service)"; else out agent jca-agent.service; fi

# services that should be running
for s in warfork jca-agent; do out running "$s" "$(systemctl is-active "$s" 2>/dev/null)"; done
