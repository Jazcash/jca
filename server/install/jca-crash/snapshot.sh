#!/usr/bin/env bash
# Runs as root (ExecStopPost=+... in warfork.service.d/crash-logging.conf) every time warfork.service stops.
# A clean stop (SERVICE_RESULT=success) does nothing. Anything else (crash, killed, error exit) collects
# what's needed to work out why into ~/warfork/crash/<date>_<time>/ (owned by the game user, mode 700):
#   crash-*.txt, core*      from jca-crash.so (backtrace + /proc/self/maps; the core dump)
#   pcap/                   the last ~200MB of packets players sent to UDP 44400 (warfork-pcap.service)
#   monitor.log             the last 6 hours of warfork-monitor samples (memory/CPU every 10s)
#   journal.log             warfork.service's journal for the last 30 minutes
#   wfconsole-tail.log      the last 5000 lines of the console log
#   info.txt                systemd's exit result, the engine build, the core_pattern
# Only the newest 5 of these folders are kept (a core can be ~1GB).
# The pcap files contain everything clients sent, including rcon commands with the rcon password in clear:
# that's why the folder is 700, and never copy them off the box carelessly.
set -u
[ "${SERVICE_RESULT:-}" = success ] && exit 0

user=$(systemctl show -p User --value warfork.service); user=${user:-root}
home=$(getent passwd "$user" | cut -d: -f6)
crash="$home/warfork/crash"
out="$crash/$(date +%Y-%m-%d_%H-%M-%S)"
mkdir -p "$out/pcap"
chmod 700 "$crash" "$out"

{
    echo "service result: ${SERVICE_RESULT:-?} exit code: ${EXIT_CODE:-?} exit status: ${EXIT_STATUS:-?}"
    echo "stopped at: $(date '+%Y-%m-%d %H:%M:%S %Z')"
    echo "engine build: $(cat "$home/warfork/server/commit.txt" 2>/dev/null)"
    echo "core_pattern: $(cat /proc/sys/kernel/core_pattern)"
} >"$out/info.txt"

# packets: make tcpdump write out what it has buffered, then copy the ring
if systemctl is-active -q warfork-pcap.service; then
    systemctl kill -s USR2 --kill-whom=main warfork-pcap.service 2>/dev/null
    sleep 1
    cp -p /var/log/warfork-pcap/in.pcap* "$out/pcap/" 2>/dev/null
fi

# jca-crash.so's report and the core
for f in "$crash"/crash-*.txt "$crash"/core "$crash"/core.*; do
    [ -f "$f" ] && mv "$f" "$out/"
done

mon="$crash/monitor"
ls -1 "$mon"/????-??-??.log 2>/dev/null | tail -2 | xargs -r cat \
    | awk -v since="$(date -d '-6 hours' '+%Y-%m-%d %H:%M:%S')" '($1" "$2) >= since' >"$out/monitor.log"
journalctl -u warfork.service --since "-30min" --no-pager -o short-precise >"$out/journal.log" 2>&1
tail -n 5000 "$home/.local/share/warfork-2.1/basewf/wfconsole.log" >"$out/wfconsole-tail.log" 2>/dev/null

chown -R "$user:" "$out"
chmod -R go-rwx "$out"
echo "jca crash snapshot: $out"

# keep the newest 5 snapshots
ls -1d "$crash"/????-??-??_??-??-?? 2>/dev/null | head -n -5 | while read -r d; do rm -rf -- "$d"; done
exit 0
