#!/usr/bin/env bash
# Livestream camera: runs a real Warfork client on a virtual screen, connected to a JCA server as the
# spectator "JCA TV", and streams the screen to mediamtx over RTMP. The gametype (camera.as) points its
# chasecam at the highest-rated player still alive. See .claude/docs/server.md "Livestream".
#
#   scripts/camera.sh [--server 127.0.0.1:44400] [--password <join password>] [--stream jca]
#                     [--live-json <path to that server's stats/jca-live.json>] [--display 99] [--always]
#
# Runs in the foreground until killed (systemd: warfork-camera.service). By default the camera only runs
# while a human is on the server (live.json shows a non-bot player or spectator), and stops after
# IDLE_SECS with nobody on, so the server shows as empty overnight and the CPU is free; --always runs it
# regardless (tests). Restarts the client and ffmpeg if they exit. Everything runs at nice 10 so the game
# server wins the CPU. Runs from this checkout, so committed or not, edits apply at the next restart.
set -uo pipefail

SERVER=127.0.0.1:44400
PASSWORD=""
STREAM=jca
LIVE_JSON="$HOME/.local/share/warfork-2.1/basewf/stats/jca-live.json"
DISPLAY_NUM=99
ALWAYS=0
IDLE_SECS=${CAMERA_IDLE_SECS:-300}   # env override for tests
W=1280; H=720; FPS=30; BITRATE=2500k
INSTALL="$HOME/warfork/server"
MEDIAMTX_RTMP=rtmp://127.0.0.1:1935
REPO="$(cd "$(dirname "$0")/.." && pwd)"

while [ $# -gt 0 ]; do
    case "$1" in
        --server) SERVER=$2; shift 2 ;;
        --password) PASSWORD=$2; shift 2 ;;
        --stream) STREAM=$2; shift 2 ;;
        --live-json) LIVE_JSON=$2; shift 2 ;;
        --display) DISPLAY_NUM=$2; shift 2 ;;
        --always) ALWAYS=1; shift ;;
        *) echo "unknown option $1" >&2; exit 2 ;;
    esac
done
case "$SERVER" in 127.*) ;; *) echo "camera.sh: --server must be a 127.x address (camera.as only accepts a loopback camera)" >&2; exit 2 ;; esac

CAM_HOME="$HOME/warfork/camera/home-$STREAM"   # the client's own HOME: its configs, never the player's
export DISPLAY=":$DISPLAY_NUM"
log() { echo "$(date '+%F %T') camera[$STREAM]: $*"; }

# The client reads basewf/autoexec.cfg; a server with another fs_game makes it switch game dirs and
# load <fs_game>/config.cfg too, so put the settings in every game dir it has used.
write_configs() {
    mkdir -p "$CAM_HOME/.local/share/warfork-2.1/basewf"
    local dir
    for dir in "$CAM_HOME"/.local/share/warfork-2.1/*/; do
        { cat "$REPO/camera/autoexec.cfg"
          printf 'set vid_width %s\nset vid_height %s\nset vid_fullscreen 0\nset vid_xpos 0\nset vid_ypos 0\n' "$W" "$H"
        } > "$dir/autoexec.cfg"
    done
}

# The live server build only lets Steam-authenticated clients or WarforkTV relays in; the shim marks
# the camera's connect packet as a TV relay (camera/tvconnect.c explains).
SHIM="$HOME/warfork/camera/tvconnect.so"
if [ ! -f "$SHIM" ] || [ "$REPO/camera/tvconnect.c" -nt "$SHIM" ]; then
    gcc -O2 -shared -fPIC -Wall -o "$SHIM" "$REPO/camera/tvconnect.c" -ldl || exit 1
fi

pids=()
# a process and all its descendants; stop_pipeline TERMs them, then KILLs whatever is left (ffmpeg can hang in x11grab once Xvfb is gone)
descendants() { local c; for c in $(pgrep -P "$1"); do descendants "$c"; done; echo "$1"; }

client_loop() {
    while true; do
        log "starting client -> $SERVER"
        local args=(+set s_module 0 +set vid_width "$W" +set vid_height "$H" +set vid_fullscreen 0)
        [ -n "$PASSWORD" ] && args+=(+set password "$PASSWORD")
        (cd "$INSTALL" && HOME="$CAM_HOME" LD_PRELOAD="$SHIM" LP_NUM_THREADS=3 nice -n 10 ./warfork.x86_64 \
            "${args[@]}" +connect "$SERVER" >/dev/null 2>&1)
        log "client exited ($?), restarting in 5s"
        sleep 5
    done
}

ffmpeg_loop() {
    while true; do
        sleep 5
        log "starting ffmpeg -> $MEDIAMTX_RTMP/$STREAM"
        nice -n 10 ffmpeg -nostdin -loglevel warning -f x11grab -draw_mouse 0 -framerate "$FPS" \
            -video_size "${W}x${H}" -i "$DISPLAY+0,0" \
            -c:v libx264 -preset veryfast -tune zerolatency -b:v "$BITRATE" -maxrate "$BITRATE" -bufsize 5000k \
            -g "$FPS" -keyint_min "$FPS" -pix_fmt yuv420p -f flv "$MEDIAMTX_RTMP/$STREAM"
        log "ffmpeg exited ($?)"
    done
}

# Close the in-game menu the client opens by itself after every map load (camera.as explains why
# the server can't). live.json's cameraJoined changes each time the camera enters the game.
menu_closer() {
    local last="" now win
    while true; do
        sleep 2
        now=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1])).get("cameraJoined", 0))' "$LIVE_JSON" 2>/dev/null) || continue
        if [ "$now" != "0" ] && [ "$now" != "$last" ]; then
            sleep 3
            win=$(xdotool search --name Warfork 2>/dev/null | head -1)
            if [ -n "$win" ]; then
                xdotool windowfocus "$win" 2>/dev/null; xdotool key --window "$win" Escape
                log "closed the in-game menu (entered at $now)"
            fi
        fi
        last=$now
    done
}

start_pipeline() {
    log "starting the stream"
    write_configs
    # The screen is bigger than the window: a window the size of the whole screen fails to open and the
    # client falls back to 640x360.
    nice -n 10 Xvfb "$DISPLAY" -screen 0 1920x1080x24 -nolisten tcp >/dev/null 2>&1 & pids+=($!)
    sleep 1
    client_loop & pids+=($!)
    ffmpeg_loop & pids+=($!)
    menu_closer & pids+=($!)
}

stop_pipeline() {
    [ ${#pids[@]} -eq 0 ] && return
    log "stopping the stream"
    local p all=""
    for p in "${pids[@]}"; do all+=" $(descendants "$p")"; done
    kill $all 2>/dev/null; sleep 2; kill -9 $all 2>/dev/null
    pids=()
}

trap 'stop_pipeline; exit 0' INT TERM

# Humans on the server (players and spectators that aren't bots; live.json already leaves the camera
# out of specs). 0 when the snapshot is stale, i.e. the server is down or changing map for long.
humans() {
    python3 -I -c '
import json, sys, time
d = json.load(open(sys.argv[1]))
if time.time() - d["t"] > 15:
    print(0)
else:
    print(sum(not p["bot"] for t in d["teams"] for p in t["players"]) + sum(not s["bot"] for s in d["specs"]))
' "$LIVE_JSON" 2>/dev/null || echo 0
}

if [ $ALWAYS -eq 1 ]; then
    start_pipeline
    while true; do sleep 60 & wait $!; done   # wait, not plain sleep, so a TERM is handled at once
fi

last_human=0
while true; do
    now=$(date +%s)
    if [ "$(humans)" -gt 0 ]; then
        last_human=$now
        [ ${#pids[@]} -eq 0 ] && start_pipeline
    elif [ ${#pids[@]} -gt 0 ] && [ $((now - last_human)) -ge $IDLE_SECS ]; then
        stop_pipeline
    fi
    sleep 10 & wait $!
done
