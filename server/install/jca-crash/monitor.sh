#!/usr/bin/env bash
# warfork-monitor.service: every 10s, one line about the game server's memory and CPU, so a crash or a memory
# blow-up can be lined up with the event log and the console log afterwards.
#
#   <local time> pid <pid> rss_kb <VmRSS> hwm_kb <VmHWM> cg_kb <cgroup memory.current> threads <n>
#   cpu_ticks <utime+stime> udp_rcvbuf_err <RcvbufErrors>
#
# cpu_ticks is cumulative (100/s = one core); udp_rcvbuf_err is the box-wide count of UDP packets dropped
# because a socket's buffer was full (the server stalling). Pure bash builtins: no process is started per
# sample. One file per day in $JCA_MONITOR_DIR (default ~/warfork/crash/monitor), 14 days kept.
set -u
dir="${JCA_MONITOR_DIR:-$HOME/warfork/crash/monitor}"
cg=/sys/fs/cgroup/system.slice/warfork.service
mkdir -p "$dir"

# sets $pid (no command substitution: that would fork a subshell every sample)
find_pid() {
    local p comm
    pid=""
    [ -r "$cg/cgroup.procs" ] || return 1
    while read -r p; do
        read -r comm <"/proc/$p/comm" 2>/dev/null || continue
        [ "$comm" = wf_server.x86_6 ] && { pid=$p; return 0; }
    done <"$cg/cgroup.procs"
    return 1
}

exec {sleepfd}<> <(:)   # a pipe nothing writes to: read -t on it is a sleep without starting a process

last_day=""
while :; do
    printf -v day '%(%Y-%m-%d)T' -1
    printf -v now '%(%Y-%m-%d %H:%M:%S)T' -1
    if [ "$day" != "$last_day" ]; then
        last_day=$day
        # prune: keep the newest 14 daily files (globs sort by date)
        files=("$dir"/????-??-??.log)
        if [ -e "${files[0]}" ] && [ ${#files[@]} -gt 14 ]; then
            for ((i = 0; i < ${#files[@]} - 14; i++)); do rm -f "${files[i]}"; done
        fi
    fi
    line="$now"
    if find_pid; then
        rss=? hwm=? thr=? cpu=?
        while read -r k v _; do
            case "$k" in VmRSS:) rss=$v ;; VmHWM:) hwm=$v ;; Threads:) thr=$v ;; esac
        done <"/proc/$pid/status" 2>/dev/null
        if read -r stat <"/proc/$pid/stat" 2>/dev/null; then
            rest=${stat##*) }               # fields after "(comm) "; utime/stime are fields 14/15 overall
            read -r -a f <<<"$rest"
            cpu=$(( f[11] + f[12] ))
        fi
        cgm=?
        read -r cgm <"$cg/memory.current" 2>/dev/null && cgm=$((cgm / 1024))
        line+=" pid $pid rss_kb $rss hwm_kb $hwm cg_kb $cgm threads $thr cpu_ticks $cpu"
    else
        line+=" server not running"
    fi
    rcv=?
    hdr=""
    while read -r proto rest; do
        if [ "$proto" = Udp: ]; then
            if [ -z "$hdr" ]; then hdr=$rest; else
                read -r -a hn <<<"$hdr"; read -r -a hv <<<"$rest"
                for i in "${!hn[@]}"; do [ "${hn[i]}" = RcvbufErrors ] && rcv=${hv[i]}; done
                break
            fi
        fi
    done </proc/net/snmp
    line+=" udp_rcvbuf_err $rcv"
    echo "$line" >>"$dir/$day.log"
    read -r -t 10 -u "$sleepfd" || true
done
