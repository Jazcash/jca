#!/usr/bin/env python3
"""Talk to a live JCA Warfork server over rcon (UDP, this box's own at 127.0.0.1:44400 by default).

    scripts/rcon.py [--server <id>] <command ...>   run a console command, print the reply
    scripts/rcon.py [--server <id>] who             list connected humans and say whether a restart is OK

--server <id> talks to another JCA server (Nuremberg is `nbg`): its address and rcon password come from the
hub's ~/jca-data/servers.json (jazcash.com, README "Multiple servers"), so it works on the hub's box. Without it,
the password is read from ~/warfork/server/basewf/server-secrets.cfg (rcon_password; not in git, server.cfg execs
it), falling back to server.cfg. Passwords are never printed. `who` exits 0 when the server is empty or the only
human is Jazcash (restart OK under the rules in .claude/CLAUDE.md; relays and the camera don't count: they have no
Steam id), 1 when anyone else is connected, 2 when the server didn't answer.
"""
import json
import pathlib
import re
import socket
import sys

SERVER = ("127.0.0.1", 44400)
CFG_DIR = pathlib.Path.home() / "warfork/server/basewf"
CFGS = [CFG_DIR / "server-secrets.cfg", CFG_DIR / "server.cfg"]
SERVERS_JSON = pathlib.Path.home() / "jca-data/servers.json"
JAZCASH_STEAM_ID = "76561197998402796"
PASSWORD = None  # set by --server


def use_server(server_id: str) -> None:
    global SERVER, PASSWORD
    servers = json.loads(SERVERS_JSON.read_text())
    s = next((s for s in servers if s["id"] == server_id), None)
    if s is None:
        sys.exit(f"no server {server_id!r} in {SERVERS_JSON} (have: {', '.join(x['id'] for x in servers)})")
    host, _, port = s["addr"].rpartition(":")
    SERVER = (socket.gethostbyname(host.strip("[]")), int(port))
    PASSWORD = s.get("rcon")

# one row of the engine's `status` (SV_Status_f in source/server/sv_ccmds.c):
# num score ping|CNCT|ZMBI|AWAI name(padded) steamid(0 = none) lastmsg address port rate|BOT|LAN
ROW = re.compile(r"^\s*(\d+)\s+(-?\d+)\s+(\S+)\s(.*?)\s+(\d+)\s+(-?\d+)\s+(\S+)\s+(\d+)\s+(BOT|LAN|\d+)")


def rcon(command: str) -> str:
    password = PASSWORD or next(m.group(1) for cfg in CFGS if cfg.exists()
                                for m in [re.search(r'rcon_password\s+"([^"]*)"', cfg.read_text())] if m)
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.settimeout(2)
    sock.sendto(b"\xff\xff\xff\xffrcon " + password.encode() + b" " + command.encode(), SERVER)
    out = b""
    try:
        while True:
            data, _ = sock.recvfrom(65535)
            out += data[4:]  # drop the 0xffffffff header
            sock.settimeout(0.3)  # long replies come in several packets
    except socket.timeout:
        pass
    text = out.decode("latin-1")
    return text[len("print\n"):] if text.startswith("print\n") else text


def who() -> int:
    try:
        reply = rcon("status")
    except OSError as e:
        print(f"rcon failed: {e}")
        return 2
    if "num score ping" not in reply:
        print("server didn't answer rcon status (down, restarting or changing map?)")
        return 2
    humans, bots, cameras = [], 0, 0
    for line in reply.splitlines():
        m = ROW.match(line)
        if not m:
            continue
        if m.group(9) == "BOT":
            bots += 1
            continue
        if m.group(5) == "0":
            cameras += 1  # no Steam id: a WarforkTV relay (the browser view's) or the camera; every player has one
            continue
        humans.append((m.group(4).strip(), m.group(5), m.group(3)))
    others = [h for h in humans if h[1] != JAZCASH_STEAM_ID]
    for name, steam_id, ping in humans:
        print(f"{name:<20} steam_id {steam_id:<17} ping {ping}")
    print(f"{len(humans)} human(s), {bots} bot(s)" + (f", {cameras} relay(s)/camera" if cameras else ""))
    if others:
        print("RESTART NOT OK: other people are connected (ask Jazcash first)")
        return 1
    print("restart OK: " + ("server is empty" if not humans else "only Jazcash is connected"))
    return 0


if __name__ == "__main__":
    args = sys.argv[1:]
    if args[:1] == ["--server"] and len(args) >= 2:
        use_server(args[1])
        args = args[2:]
    if not args:
        print(__doc__)
        sys.exit(2)
    if args == ["who"]:
        sys.exit(who())
    command = " ".join(args)
    # rcon quotes every word, so the engine's `say` shows 'each' 'word' 'quoted'; the gametype's
    # g_jca_say prints it properly instead (gametypes/jca/console-say.as)
    if command.lower().startswith("say ") and command[4:].strip():
        command = 'set g_jca_say "' + command[4:].strip().replace('"', "'") + '"'
    print(rcon(command), end="")
