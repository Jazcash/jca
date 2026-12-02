#!/usr/bin/env python3
"""Livestream sound relay: the camera client's sound pipe -> raw 16-bit stereo on stdout (ffmpeg).

scripts/camera.sh runs `audio-relay.py <fifo> | ffmpeg -f s16le ... -i pipe:0 ...`. The client's OpenAL
"wave" backend writes a WAV stream into <fifo> in real time (camera.sh explains the setup). This relay
sits between the two so that sound and picture line up:

- ffmpeg's audio timestamps are sample counts from the first sample it reads, and its video
  timestamps start at its first captured frame. If ffmpeg reads the client's sound from the moment the
  device opened, every sample produced while ffmpeg was still starting up (opening inputs, encoders,
  the RTMP connection) becomes a permanent delay: the sound ran ~0.35s late in tests, more on live.
  So the relay drops whatever ffmpeg isn't reading (non-blocking writes, dropped on EAGAIN) through a
  pipe shrunk to one page while ffmpeg starts, and ffmpeg's first sample is "now", like its first frame.
  After STARTUP_SECS of steady reading the pipe grows back to 64KB so short stalls (CPU throttling)
  don't drop sound; ffmpeg's reader drains it again straight after.
- The client never blocks on the pipe (the relay always reads), so OpenAL never has to catch up.
- The relay keeps a write end of <fifo> open, so a client sound restart (it reopens the file) isn't
  an EOF; each reopen writes a new WAV header, which is stripped here so ffmpeg gets plain samples.
"""
import errno
import fcntl
import os
import sys
import time

F_SETPIPE_SZ = 1031
FRAME = 4               # bytes per sample frame: 16-bit stereo
CHUNK = 4096            # <= PIPE_BUF, so a non-blocking write is all or nothing (keeps frames whole)
STARTUP_SECS = 5
STEADY_PIPE = 65536


def main():
    fifo = sys.argv[1]
    rfd = os.open(fifo, os.O_RDONLY | os.O_NONBLOCK)
    hold = os.open(fifo, os.O_WRONLY | os.O_NONBLOCK)  # never EOF while the relay runs  # noqa: F841
    os.set_blocking(rfd, True)
    out = sys.stdout.fileno()
    fcntl.fcntl(out, F_SETPIPE_SZ, CHUNK)
    os.set_blocking(out, False)

    raw = b""        # bytes read, not yet sorted into header/audio
    audio = b""      # samples of the current WAV stream, waiting to be written
    first_ok = None  # time of the first write ffmpeg took
    grown = False
    dropped = 0
    last_report = time.monotonic()

    while True:
        raw += os.read(rfd, 65536)
        # Strip WAV headers ("RIFF" <size> "WAVE" ... "data" <size>); one starts each time the client
        # (re)opens the pipe. Keep the last 3 bytes back in case "RIFF" is split across reads.
        while True:
            i = raw.find(b"RIFF")
            if i < 0:
                audio += raw[:-3] if len(raw) > 3 else b""
                raw = raw[-3:] if len(raw) > 3 else raw
                break
            d = raw.find(b"data", i)
            if raw[i + 8:i + 12] != b"WAVE" and len(raw) >= i + 12:
                audio += raw[:i + 4]  # "RIFF" inside the samples, not a header
                raw = raw[i + 4:]
                continue
            if d < 0 or len(raw) < d + 8:
                audio += raw[:i]  # header not complete yet: wait for more
                raw = raw[i:]
                break
            audio += raw[:i]
            audio = audio[:len(audio) // FRAME * FRAME]  # drop the old stream's partial frame, if any
            raw = raw[d + 8:]                            # the new stream's samples start here

        while len(audio) >= FRAME:
            n = min(len(audio) // FRAME * FRAME, CHUNK)
            try:
                os.write(out, audio[:n])
                if first_ok is None:
                    first_ok = time.monotonic()
            except BlockingIOError:
                dropped += n  # ffmpeg isn't reading (starting up, or stalled): drop, never block
            except BrokenPipeError:
                return
            audio = audio[n:]

        now = time.monotonic()
        if not grown and first_ok is not None and now - first_ok > STARTUP_SECS:
            fcntl.fcntl(out, F_SETPIPE_SZ, STEADY_PIPE)
            grown = True
            dropped = 0  # startup drops are expected
        if grown and dropped and now - last_report > 60:
            print(f"audio-relay: dropped {dropped / (FRAME * 48000):.2f}s of sound (ffmpeg stalled)",
                  file=sys.stderr, flush=True)
            dropped = 0
            last_report = now


if __name__ == "__main__":
    try:
        main()
    except (BrokenPipeError, KeyboardInterrupt):
        pass
    except OSError as e:
        if e.errno != errno.EPIPE:
            raise
