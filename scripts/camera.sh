#!/usr/bin/env bash
# Livestream camera: runs a real Warfork client on a virtual screen, connected to a JCA server as the
# spectator "JCA TV", and streams the screen to mediamtx over RTMP. The gametype (camera.as) points its
# chasecam at the highest-rated player still alive. See .claude/docs/server.md "Livestream".
#
#   scripts/camera.sh [--server 127.0.0.1:44400] [--password <join password>] [--stream jca]
#                     [--live-json <path to that server's stats/jca-live.json>] [--display 99]
#
# Runs in the foreground until killed (systemd or Ctrl-C); restarts the client and ffmpeg if they exit.
# Everything runs at nice 10 so the game server always wins the CPU.
set -uo pipefail

SERVER=127.0.0.1:44400
PASSWORD=""
STREAM=jca
LIVE_JSON="$HOME/.local/share/warfork-2.1/basewf/stats/jca-live.json"
DISPLAY_NUM=99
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
        *) echo "unknown option $1" >&2; exit 2 ;;
    esac
done
case "$SERVER" in 127.*) ;; *) echo "camera.sh: --server must be a 127.x address (Steam auth is only skipped for loopback)" >&2; exit 2 ;; esac

CAM_HOME="$HOME/warfork/camera/home-$STREAM"   # the client's own HOME: its configs, never the player's
export DISPLAY=":$DISPLAY_NUM"
log() { echo "$(date '+%F %T') camera[$STREAM]: $*"; }

# The client reads basewf/autoexec.cfg; a server with another fs_game makes it switch game dirs and
# load <fs_game>/config.cfg too, so put the settings in every game dir it has used.
mkdir -p "$CAM_HOME/.local/share/warfork-2.1/basewf"
for dir in "$CAM_HOME"/.local/share/warfork-2.1/*/; do
    { cat "$REPO/server/camera/autoexec.cfg"
      printf 'set vid_width %s\nset vid_height %s\nset vid_fullscreen 0\nset vid_xpos 0\nset vid_ypos 0\n' "$W" "$H"
    } > "$dir/autoexec.cfg"
done

# The live server build only lets Steam-authenticated clients or WarforkTV relays in; the shim marks
# the camera's connect packet as a TV relay (server/camera/tvconnect.c explains).
SHIM="$HOME/warfork/camera/tvconnect.so"
if [ ! -f "$SHIM" ] || [ "$REPO/server/camera/tvconnect.c" -nt "$SHIM" ]; then
    gcc -O2 -shared -fPIC -Wall -o "$SHIM" "$REPO/server/camera/tvconnect.c" -ldl || exit 1
fi

pids=()
killtree() { local c; for c in $(pgrep -P "$1"); do killtree "$c"; done; kill "$1" 2>/dev/null; }
cleanup() { log "stopping"; for p in "${pids[@]}"; do killtree "$p"; done; exit 0; }
trap cleanup INT TERM

# The screen is bigger than the window: a window the size of the whole screen fails to open and the
# client falls back to 640x360.
nice -n 10 Xvfb "$DISPLAY" -screen 0 1920x1080x24 -nolisten tcp &
pids+=($!)
sleep 1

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
    local last="" now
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

client_loop & pids+=($!)
ffmpeg_loop & pids+=($!)
menu_closer & pids+=($!)
wait
