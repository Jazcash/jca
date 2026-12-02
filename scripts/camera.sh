#!/usr/bin/env bash
# Livestream camera: runs a real Warfork client on a virtual screen, connected to a JCA server as the
# spectator "JCA TV", and streams the screen and its sound to mediamtx over RTMP. The gametype (camera.as) points its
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

# The client's sound goes to ffmpeg through a named pipe: OpenAL Soft's "wave" backend (alsoft.conf,
# picked by ALSOFT_CONF) writes the mixed output there in real time, so no sound server is needed.
# - The client reopens the pipe whenever its sound system restarts (s_restart, a latched sound cvar
#   changing at startup), and a reader seeing the writer close gets EOF; so this script holds the pipe
#   open on fd 3 for as long as the pair runs, and ffmpeg only ever sees a short gap.
# - Each reopen writes a fresh WAV header into the data. 16-bit stereo keeps it whole frames (the
#   header is a multiple of 4 bytes), so it's a sub-millisecond click, not misaligned noise.
# - Audio timestamps are plain sample counts. The wave backend paces its writes by the system clock, so
#   they don't drift from the video. Wall-clock audio timestamps (-use_wallclock_as_timestamps with
#   -copyts and aresample async) were tried first: ffmpeg fell behind reading the pipe, which sat full,
#   and the resampler turned that into ~0.4s of sound then ~2s of padded silence, over and over.
# - ffmpeg never sees EOF on the pipe (fd 3), so it can't end on its own when the client goes and
#   won't exit on TERM while blocked reading it: stopping the pair always ends with a KILL.
# - The pipe is ffmpeg's FIRST input, so the capture starts once sound is flowing and the two start
#   together. Opened second, x11grab started its clock and then waited seconds for the client's first
#   sound, and the capture never recovered (it stalled ~0.5s every 0.5s).
# - Neither input is probed (-probesize 32 -analyzeduration 0). x11grab's default probe reads frames
#   for up to 5s while the client's sound piles up behind it, and that head start stayed as a backlog
#   for the whole session (pipe always full, sound seconds behind the picture). A pipe that isn't
#   sitting at 65536 bytes is the sign it's right.
# The client and ffmpeg still run as a pair: when either exits, both are stopped and started again.
FIFO="$HOME/warfork/camera/sound-$STREAM.fifo"
ALSOFT="$HOME/warfork/camera/alsoft-$STREAM.conf"
setup_sound() {
    [ -p "$FIFO" ] || { rm -f "$FIFO"; mkfifo -m 600 "$FIFO"; }
    printf '[general]\ndrivers = wave\nfrequency = 48000\nchannels = stereo\nsample-type = int16\n[wave]\nfile = %s\n' \
        "$FIFO" > "$ALSOFT"
}

stream_loop() {
    trap 'exit 0' INT TERM   # stop_pipeline: end here, don't start a new pair
    local args=(+set s_module 1 +set vid_width "$W" +set vid_height "$H" +set vid_fullscreen 0)
    [ -n "$PASSWORD" ] && args+=(+set password "$PASSWORD")
    while true; do
        exec 3<>"$FIFO"   # fresh pipe each time: leftover data goes when every end is closed
        log "starting client -> $SERVER and ffmpeg -> $MEDIAMTX_RTMP/$STREAM"
        (cd "$INSTALL" && exec env HOME="$CAM_HOME" ALSOFT_CONF="$ALSOFT" LD_PRELOAD="$SHIM" LP_NUM_THREADS=3 \
            nice -n 10 ./warfork.x86_64 "${args[@]}" +connect "$SERVER" 3>&- >/dev/null 2>&1) &
        local client=$!
        nice -n 10 ffmpeg -nostdin -loglevel warning \
            -probesize 32 -analyzeduration 0 -thread_queue_size 1024 -f wav -i "$FIFO" \
            -probesize 32 -analyzeduration 0 -thread_queue_size 64 -f x11grab -draw_mouse 0 -framerate "$FPS" -video_size "${W}x${H}" -i "$DISPLAY+0,0" \
            -map 1:v -map 0:a -c:v libx264 -preset veryfast -tune zerolatency -b:v "$BITRATE" -maxrate "$BITRATE" \
            -bufsize 5000k -g "$FPS" -keyint_min "$FPS" -pix_fmt yuv420p -fps_mode:v passthrough \
            -c:a aac -b:a 128k -ar 48000 -f flv "$MEDIAMTX_RTMP/$STREAM" 3>&- &
        local ff=$!
        wait -n "$client" "$ff"
        log "client or ffmpeg exited, restarting both in 5s"
        kill $(descendants "$client") $(descendants "$ff") 2>/dev/null; sleep 2
        kill -9 $(descendants "$client") $(descendants "$ff") 2>/dev/null
        exec 3>&-
        sleep 3
    done
}

# Close the in-game menu the client opens by itself after every map load (camera.as explains why
# the server can't). live.json's cameraJoined changes each time the camera enters the game.
# Only a change counts: the value already there is an entry from before this pipeline started, and an
# Escape pressed then (client still loading) opened the menu instead of closing it.
menu_closer() {
    local last now win
    last=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1])).get("cameraJoined", 0))' "$LIVE_JSON" 2>/dev/null)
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
    setup_sound
    stream_loop & pids+=($!)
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
