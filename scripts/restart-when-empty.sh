#!/usr/bin/env bash
# Restart the live Warfork server the next time it's empty, optionally moving paks out of basewf first.
# Meant to run from cron every minute, so no agent session has to stay open waiting:
#
#   scripts/restart-when-empty.sh --install [--move-pak <name.pk3>]...   add the cron job (one-shot)
#   scripts/restart-when-empty.sh --status                                show the cron job and the log
#   scripts/restart-when-empty.sh --cancel                                remove the cron job
#
# With --server <id> (any of the above) it's for another game node in ~/jca-data/nodes.json instead
# (scripts/nodes.sh): `rcon.py --server <id> who` decides, and the stop, pak moves, start and port check
# run on the node over SSH. Each server has its own cron line, state and log.
#
# Each cron run checks `scripts/rcon.py who` (exit 0 = empty or only Jazcash). After EMPTY_CHECKS
# such checks in a row (one a minute) it stops the server, moves the named paks to
# ~/warfork/removed-paks, starts it again, checks the HTTP download port bound on both IPv4 and IPv6
# (docs/server.md, "HTTP port bind failure"; it stops and starts once more if not), and removes its
# own cron line. It gives up and removes itself after GIVE_UP_HOURS. Everything goes to $LOG.
set -u

REPO="$(cd "$(dirname "$0")/.." && pwd)"
EMPTY_CHECKS=2
GIVE_UP_HOURS=72

paks=()
mode=run
server=""
while [ $# -gt 0 ]; do
    case "$1" in
        --install) mode=install ;;
        --status) mode=status ;;
        --cancel) mode=cancel ;;
        --move-pak) shift; paks+=("$1") ;;
        --server) shift; server="${1:-}" ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
    shift
done

for p in "${paks[@]+"${paks[@]}"}"; do
    case "$p" in */*|"") echo "--move-pak takes a file name in basewf, not a path: $p" >&2; exit 2 ;; esac
done

# ON <command...>: runs a command on the box whose server this is (here, or the node over SSH; paths relative to home)
if [ -n "$server" ]; then
    . "$REPO/scripts/nodes.sh"
    target=$(jca_nodes | awk -v id="$server" '$1 == id { print $2 }')
    [ -n "$target" ] || { echo "no node '$server' in $JCA_NODES_JSON" >&2; exit 2; }
    ON() { "${JCA_SSH[@]}" "$target" "$(printf '%q ' "$@")"; }
    WHO=(--server "$server")
    suffix="-$server"
else
    ON() { (cd && "$@"); }
    WHO=()
    suffix=""
fi
BASEWF="warfork/server/basewf"
REMOVED="warfork/removed-paks"
STATE="$HOME/.local/state/jca-restart-when-empty$suffix"
LOG="$STATE/log"
MARK="# jca-restart-when-empty$suffix"
mkdir -p "$STATE"
log() { echo "$(date -u '+%F %T') $*" >> "$LOG"; }
# grep -x: "# jca-restart-when-empty" must not match the -<id> lines too
remove_cron() { crontab -l 2>/dev/null | grep -v -- " $MARK\$" | crontab -; }

case "$mode" in
    install)
        for p in "${paks[@]+"${paks[@]}"}"; do
            ON test -f "$BASEWF/$p" || { echo "not in basewf: $p" >&2; exit 2; }
        done
        args="${server:+ --server $server}"
        for p in "${paks[@]+"${paks[@]}"}"; do args="$args --move-pak $p"; done
        remove_cron
        rm -f "$STATE/empty-count"
        date +%s > "$STATE/installed-at"
        (crontab -l 2>/dev/null; echo "* * * * * $REPO/scripts/restart-when-empty.sh$args $MARK") | crontab -
        log "installed:${args:- (no paks to move)}"
        echo "Installed. Restarts at the first minute the server has been empty for $EMPTY_CHECKS checks in a row."
        echo "Log: $LOG"
        exit 0 ;;
    status)
        crontab -l 2>/dev/null | grep -- " $MARK\$" || echo "no cron job installed"
        tail -n 20 "$LOG" 2>/dev/null
        exit 0 ;;
    cancel)
        remove_cron
        log "cancelled"
        echo "Cron job removed."
        exit 0 ;;
esac

# --- run (from cron) ---
exec 9>"$STATE/lock"
flock -n 9 || exit 0  # a previous run is still restarting

installed=$(cat "$STATE/installed-at" 2>/dev/null || date +%s)
if [ $(( $(date +%s) - installed )) -gt $(( GIVE_UP_HOURS * 3600 )) ]; then
    log "gave up: never empty within ${GIVE_UP_HOURS}h"
    remove_cron
    exit 0
fi

if ! python3 "$REPO/scripts/rcon.py" "${WHO[@]+"${WHO[@]}"}" who > /dev/null 2>&1; then
    echo 0 > "$STATE/empty-count"
    exit 0
fi
count=$(( $(cat "$STATE/empty-count" 2>/dev/null || echo 0) + 1 ))
echo "$count" > "$STATE/empty-count"
[ "$count" -ge "$EMPTY_CHECKS" ] || exit 0

# one last check right before stopping
if ! who_out=$(python3 "$REPO/scripts/rcon.py" "${WHO[@]+"${WHO[@]}"}" who 2>&1); then
    echo 0 > "$STATE/empty-count"
    exit 0
fi
log "empty ($(echo "$who_out" | tail -n 1)), restarting"
remove_cron  # one-shot: whatever happens next, don't run again

ON sudo -n systemctl stop warfork || { log "systemctl stop failed"; exit 1; }
sleep 10
ON mkdir -p "$REMOVED"
for p in "${paks[@]+"${paks[@]}"}"; do
    if ON test -f "$BASEWF/$p"; then
        ON mv -f "$BASEWF/$p" "$REMOVED/" && log "moved $p to ~/$REMOVED"
    else
        log "$p not in basewf (already moved?)"
    fi
done

ports_ok() {
    local out
    out=$(ON ss -ltn 2>/dev/null)
    echo "$out" | grep -q '0\.0\.0\.0:44444 ' && echo "$out" | grep -q '\[::\]:44444 '
}

for attempt in 1 2; do
    ON sudo -n systemctl start warfork || { log "systemctl start failed"; exit 1; }
    # ExecStartPre runs steamcmd first, so give it a while to come up
    for _ in $(seq 1 36); do
        sleep 5
        ports_ok && break
    done
    if ports_ok; then
        log "started, HTTP port bound on IPv4 and IPv6"
        exit 0
    fi
    log "attempt $attempt: HTTP port 44444 not bound on both IPv4 and IPv6 ($(ON ss -ltn | grep 44444 | tr -s ' ' | tr '\n' ';'))"
    [ "$attempt" -eq 2 ] && break
    ON sudo -n systemctl stop warfork
    sleep 10
done
log "server is up but the HTTP port isn't bound on both: needs a manual stop, wait 10s, start"
exit 1
