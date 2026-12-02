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
        cp -r "$REPO/camera/huds" "$dir/"   # its own HUD (loose files are fine on a pure server)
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
# camera/audio-relay.py reads the pipe and feeds ffmpeg raw samples; its docstring explains why
# (sound and picture start together, the client never blocks, sound restarts and WAV headers).
# - The audio is ffmpeg's FIRST input. Opened second, x11grab started its clock and then waited for
#   the first sound, and the capture never recovered (it stalled ~0.5s every 0.5s).
# - Neither input is probed (-probesize 32 -analyzeduration 0): x11grab's default probe reads frames
#   for up to 5s.
# - Audio timestamps are plain sample counts; the wave backend paces itself by the system clock, so
#   they don't drift from the video. Wall-clock audio timestamps (-use_wallclock_as_timestamps,
#   -copyts, aresample async) were tried and turned a backlog into ~0.4s of sound then ~2s of silence.
#   Video timestamps pass through as captured (-fps_mode passthrough).
# The client and relay+ffmpeg run as a pair: when either exits, everything is stopped and restarted.
FIFO="$HOME/warfork/camera/sound-$STREAM.fifo"
ALSOFT="$HOME/warfork/camera/alsoft-$STREAM.conf"
setup_sound() {
    [ -p "$FIFO" ] || { rm -f "$FIFO"; mkfifo -m 600 "$FIFO"; }
    printf '[general]\ndrivers = wave\nfrequency = 48000\nchannels = stereo\nsample-type = int16\n[wave]\nfile = %s\n' \
        "$FIFO" > "$ALSOFT"
}

stream_loop() {
    trap 'exit 0' INT TERM   # stop_pipeline: end here, don't start a new pair
    local me=$BASHPID kids
    local args=(+set s_module 1 +set vid_width "$W" +set vid_height "$H" +set vid_fullscreen 0)
    [ -n "$PASSWORD" ] && args+=(+set password "$PASSWORD")
    while true; do
        log "starting client -> $SERVER and ffmpeg -> $MEDIAMTX_RTMP/$STREAM"
        (cd "$INSTALL" && exec env HOME="$CAM_HOME" ALSOFT_CONF="$ALSOFT" LD_PRELOAD="$SHIM" LP_NUM_THREADS=3 \
            nice -n 10 ./warfork.x86_64 "${args[@]}" +connect "$SERVER" >/dev/null 2>&1) &
        local client=$!
        python3 -I "$REPO/camera/audio-relay.py" "$FIFO" | nice -n 10 ffmpeg -nostdin -loglevel warning \
            -probesize 32 -analyzeduration 0 -thread_queue_size 1024 -f s16le -ar 48000 -ac 2 -i pipe:0 \
            -probesize 32 -analyzeduration 0 -thread_queue_size 64 -f x11grab -draw_mouse 0 -framerate "$FPS" \
            -video_size "${W}x${H}" -i "$DISPLAY+0,0" \
            -map 1:v -map 0:a -c:v libx264 -preset veryfast -tune zerolatency -b:v "$BITRATE" -maxrate "$BITRATE" \
            -bufsize 5000k -g "$FPS" -keyint_min "$FPS" -pix_fmt yuv420p -fps_mode:v passthrough \
            -c:a aac -b:a 128k -ar 48000 -f flv "$MEDIAMTX_RTMP/$STREAM" &
        local ff=$!
        wait -n "$client" "$ff"
        log "client or ffmpeg exited, restarting both in 5s"
        # everything this loop started: the client, ffmpeg and the relay (not in $ff: it's earlier in the pipe)
        kids=$(for c in $(pgrep -P "$me"); do descendants "$c"; done)
        kill $kids 2>/dev/null; sleep 2; kill -9 $kids 2>/dev/null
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

# Keep chat on screen for CHAT_HOLD_SECS after each chat message. The client hides a chat line after a
# hard-coded 3s (cgame GAMECHAT_NOTIFY_TIME) unless chat is open (con_messageMode, set while typing),
# when it shows the whole recent history. So: watch the server's console log for chat lines and press
# F11 (bound to con_messageMode 1 in autoexec.cfg), then F12 (0) once it's been quiet for
# CHAT_HOLD_SECS. The camera's HUD (camera/huds) doesn't draw the typing box. The client's own log
# can't be used: cgame prints chat with Con_PrintSilent, which skips the log file. The server log
# needs logconsole_flush 1 (server.cfg), or lines arrive in batches. Lines the camera sees:
# "<name>^2: text" (public, vsays too) and "^3[SPEC]^7<name>^3: text"; "[TEAM]" chat only reaches a team.
CHAT_HOLD_SECS=10
SERVER_LOG="$(dirname "$(dirname "$LIVE_JSON")")/wfconsole.log"
press_key() {
    local win
    win=$(xdotool search --name Warfork 2>/dev/null | head -1)
    [ -n "$win" ] && { xdotool windowfocus "$win" 2>/dev/null; xdotool key --window "$win" "$1"; }
}
chat_holder() {
    local open=0 last=0 line rc
    tail -n0 -F "$SERVER_LOG" 2>/dev/null | while true; do
        IFS= read -r -t 1 line; rc=$?
        if [ $rc -eq 0 ]; then
            if [[ ( $line == *'^2: '* && $line != *'[TEAM]'* ) || $line == '^3[SPEC]'*'^3: '* ]]; then
                press_key F11; open=1; last=$SECONDS
            fi
        elif [ $rc -le 128 ]; then
            break   # tail ended
        fi
        if [ $open = 1 ] && (( SECONDS - last >= CHAT_HOLD_SECS )); then
            press_key F12; open=0
        fi
    done
}

# Restart the client when the server hasn't seen the camera for CAMERA_LOST_SECS while live.json is
# fresh. On 2026-12-02 the client disconnected itself mid-round (the server logged a plain
# "JCA TV disconnected", no kick or timeout) and then sat on its last frame without drawing or
# reconnecting, so the stream showed one still frame and the site said offline until it was killed by
# hand. Map changes only hide the camera for a few seconds. The client's console goes to
# <camera HOME>/.local/share/warfork-2.1/basewf/jcatv-console.log (autoexec.cfg) for the next one.
CAMERA_LOST_SECS=90
camera_watchdog() {
    local lost=0 state
    while true; do
        sleep 15
        state=$(python3 -I -c '
import json, sys, time
d = json.load(open(sys.argv[1]))
if time.time() - d.get("t", 0) > 15: print("stale")
else: print("ok" if d.get("camera") else "lost")' "$LIVE_JSON" 2>/dev/null) || state=stale
        case "$state" in
            ok) lost=0 ;;
            lost) lost=$((lost + 15)) ;;
        esac
        if [ "$lost" -ge "$CAMERA_LOST_SECS" ]; then
            log "the server hasn't seen the camera for ${lost}s: restarting the client"
            pkill -f "warfork\.x86_64 .*\+connect $SERVER\$"; lost=0
        fi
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
    chat_holder & pids+=($!)
    camera_watchdog & pids+=($!)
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
