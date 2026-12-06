#!/usr/bin/env bash
# List or stop the dev servers agents start on this box: jazcash.com's `npm run dev`
# (nuxi/nuxt/vite) and game test servers (any wf_server/wftv_server not run by a systemd
# service; the live ones are warfork.service, warfork-webrelay.service).
#
#   scripts/dev-servers.sh [list]     show them, with the Claude session that started each and how
#                                     long since that session was last active
#   scripts/dev-servers.sh reap       stop the ones whose session has been inactive over an hour,
#                                     and all but the most recently used one of each kind
#   scripts/dev-servers.sh stop <pid> stop one (and everything it started)
#   scripts/dev-servers.sh --install  run `reap` from cron every 10 minutes (idempotent)
#
# Rule (Jazcash, 2026-12-04): at most one website and one game dev server at a time; reuse a
# running one, stop it when done. This script enforces that every 10 minutes, so the game server
# keeps the RAM (two forgotten nuxi dev servers held 2.2GB of 3.8GB that day).
#
# A session's activity is the mtime of its transcript (~/.claude/projects/*/<id>.jsonl), found
# through CLAUDE_CODE_SESSION_ID in the process's environment (inherited from the agent's shell).
# A server with no session ID counts as inactive once it's been running over an hour.
# Reaps are logged to ~/warfork/dev-servers.log.

set -uo pipefail
IDLE_MAX=${DEV_IDLE_MAX:-3600}
LOG="$HOME/warfork/dev-servers.log"
now=$(date +%s)

# print "<pid> <kind> <idle seconds> <session>" for each dev server (top process of each tree)
find_servers() {
    local pid args kind cg sid tr idle ppid pargs
    for d in /proc/[0-9]*; do
        pid=${d#/proc/}
        [ -O "$d" ] || continue
        args=$(tr '\0' ' ' <"$d/cmdline" 2>/dev/null) || continue
        # only real servers: the program itself must be node/nuxi/nuxt/vite or a game server binary
        # (a shell whose command line merely mentions them, like an agent's own Bash call, doesn't count)
        case "${args%% *}" in
            node|*/node|nuxi|*/nuxi|nuxt|*/nuxt|vite|*/vite|*wf_server.x86_64|*wftv_server.x86_64) ;;
            *) continue ;;
        esac
        case "$args" in
            *nuxi*\ dev\ *|*nuxi*\ _dev\ *|*nuxt\ dev\ *|*/vite\ *|*bin/vite*) kind=website ;;
            *wf_server.x86_64*|*wftv_server.x86_64*) kind=game ;;
            *) continue ;;
        esac
        cg=$(cat "$d/cgroup" 2>/dev/null)
        [[ "$cg" == */system.slice/*.service* ]] && continue   # live services
        # only report the top of a tree: skip if the parent is also a dev server of this kind
        ppid=$(awk '/^PPid:/{print $2}' "$d/status" 2>/dev/null)
        pargs=$(tr '\0' ' ' <"/proc/$ppid/cmdline" 2>/dev/null)
        # ...and the parent must itself be a server program, not a shell or npm whose command line only mentions
        # nuxi: `npx nuxi dev` runs npm -> `sh -c nuxi dev` -> node nuxi dev -> node nuxi _dev, and matching on
        # the sh hid the whole tree, so neither listing nor the reaper saw it (2026-12-06)
        case "${pargs%% *}" in
            node|*/node|nuxi|*/nuxi|nuxt|*/nuxt|vite|*/vite|*wf_server.x86_64|*wftv_server.x86_64) ;;
            *) pargs="" ;;
        esac
        case "$kind:$pargs" in
            website:*nuxi*|website:*nuxt*|website:*npm*dev*|website:*vite*|game:*wf_server*|game:*wftv_server*) continue ;;
        esac
        sid=$(tr '\0' '\n' <"$d/environ" 2>/dev/null | sed -n 's/^CLAUDE_CODE_SESSION_ID=//p')
        tr=""
        [ -n "$sid" ] && tr=$(ls "$HOME"/.claude/projects/*/"$sid.jsonl" 2>/dev/null | head -1)
        if [ -n "$tr" ]; then
            idle=$((now - $(stat -c %Y "$tr")))
        else
            idle=$(ps -o etimes= -p "$pid" | tr -d ' ')
        fi
        echo "$pid $kind $idle ${sid:-none}"
    done
}

stop_tree() {
    local pid=$1 kids k
    kids=$(pgrep -P "$pid")
    for k in $kids; do stop_tree "$k"; done
    kill "$pid" 2>/dev/null
}

stop_one() {
    local pid=$1 why=$2
    echo "$(date -Is) stopped $pid ($(tr '\0' ' ' </proc/$pid/cmdline 2>/dev/null | cut -c1-120)): $why" | tee -a "$LOG"
    # a parent like `npm run dev` would just exit; take it too if it's only there for this server
    local ppid; ppid=$(awk '/^PPid:/{print $2}' /proc/$pid/status 2>/dev/null)
    stop_tree "$pid"
    if [ -n "$ppid" ] && [ "$ppid" != 1 ] && tr '\0' ' ' </proc/$ppid/cmdline 2>/dev/null | grep -q 'npm.*dev'; then
        kill "$ppid" 2>/dev/null
    fi
    sleep 3
    kill -0 "$pid" 2>/dev/null && kill -9 "$pid" 2>/dev/null
}

case "${1:-list}" in
    list)
        printf '%-8s %-8s %-9s %-38s %s\n' PID KIND IDLE SESSION COMMAND
        find_servers | while read -r pid kind idle sid; do
            printf '%-8s %-8s %-9s %-38s %s\n' "$pid" "$kind" "$((idle / 60))m" "$sid" \
                "$(tr '\0' ' ' </proc/$pid/cmdline | cut -c1-90)"
        done ;;
    reap)
        servers=$(find_servers | sort -k2,2 -k3,3n)   # by kind, most recently active first
        declare -A seen=()
        while read -r pid kind idle sid; do
            [ -n "$pid" ] || continue
            if [ "$idle" -gt "$IDLE_MAX" ]; then
                stop_one "$pid" "$kind dev server, session $sid inactive $((idle / 60))m"
            elif [ -n "${seen[$kind]:-}" ] && [ "$(ps -o etimes= -p "$pid" | tr -d ' ')" -gt 120 ]; then
                # (younger than 2 minutes: likely compile-check's 20s server, leave it)
                stop_one "$pid" "second $kind dev server (only one allowed), session $sid"
            else
                seen[$kind]=1
            fi
        done <<<"$servers" ;;
    stop)
        [ -n "${2:-}" ] || { echo "usage: $0 stop <pid>" >&2; exit 2; }
        stop_one "$2" "stopped by hand" ;;
    --install)
        line="*/10 * * * * $(readlink -f "$0") reap >/dev/null 2>&1"
        { crontab -l 2>/dev/null | grep -v 'dev-servers.sh reap'; echo "$line"; } | crontab -
        echo "installed: $line" ;;
    *) sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
