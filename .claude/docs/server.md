# Running the Warfork server

Everything about the live JCA server on this VPS: where it lives, how to change it, how to check it, and what has gone wrong before. Gametype code is in [../CLAUDE.md](../CLAUDE.md); the website in `~/jazcash.com/.claude/CLAUDE.md`.

Rules that matter most here (full list in [../CLAUDE.md](../CLAUDE.md#rules-from-jazcash-the-owner-follow-them-in-every-session)): never restart or otherwise interrupt the server while other people are on it unless Jazcash says so (check with `scripts/rcon.py who` right before); restarting is fine without asking when it's empty or only Jazcash is connected. Ask before deploying. Commit every change.

## Paths

| What | Where |
| --- | --- |
| Gametype repo (this one) | `~/warfork/jca` (GitHub `Jazcash/jca`) |
| Server install (steamcmd app 1136510) | `~/warfork/server`; binary `wf_server.x86_64`; build commit in `commit.txt` |
| Deployed gametype | `~/warfork/server/basewf/progs/gametypes/{jca.gt,jca.gtd,jca/}` |
| Deployed paks | `~/warfork/server/basewf/*.pk3` (from `assets/`) |
| Main config | `~/warfork/server/basewf/server.cfg` (not in git; timestamped `.bak` copies next to it) |
| Write directory | `~/.local/share/warfork-2.1/basewf/` (everything the server writes, plus jca.cfg) |
| Gametype config | `<write dir>/configs/server/gametypes/jca.cfg` (not in git; `.bak-*` copies next to it) |
| Console log | `<write dir>/wfconsole.log` |
| Ratings | `<write dir>/ratings/jca.txt` |
| Stats event log | `<write dir>/stats/jca-events.jsonl` |
| Live scoreboard | `<write dir>/stats/jca-live.json` |
| Files jazcash.com writes for the game | `<write dir>/stats/jca-announce.txt`, `<write dir>/stats/jca-countries.txt` |
| Map titles for BSPs without one | `<write dir>/maps/<name>.txt` |
| Deploy history | `~/warfork/jca-deploys.log` and the `deployed` git tag |
| Engine source | `~/warfork/engine-src` (don't clone it again, never into `/tmp`) |
| steamcmd | `~/warfork/steamcmd` |

Ports: game UDP 44400 (IPv4 and IPv6), HTTP downloads `sv_http_port` 44444/tcp. Throwaway test servers use 44490.

## The service

systemd unit `warfork.service` (`systemctl cat warfork`): runs as `ubuntu` in `~/warfork/server`, `ExecStartPre` updates the game through steamcmd (so every start can pull an engine update), `ExecStart=wf_server.x86_64 +exec server.cfg`, `Restart=on-failure`.

- Status: `systemctl status warfork`, `journalctl -u warfork -n 100`.
- Restart: `sudo systemctl restart warfork`. **Run `scripts/rcon.py who` first** and only go ahead if it exits 0 (empty, or only Jazcash) or Jazcash has explicitly OK'd this restart. A restart takes a while (steamcmd update first), and players have to reconnect.
- A restart is only needed for: `sv_pps`, `sv_maxclients`, engine updates, new paks if `maplist rebuild` won't do, or a hung server. Gametype deploys don't need one.
- Snapshot rate: `sv_pps` can only be set on the command line, i.e. in ExecStart (`+set sv_pps ...`). It's unset, so the engine default of 20 applies (40 was tried and reverted while checking whether it hurt players' connections).
- Memory: the VPS has 1.9GB RAM and also builds jazcash.com. A drop-in `/etc/systemd/system/warfork.service.d/memory.conf` gives the server `MemoryLow=350M` and `OOMScoreAdjust=-900` (plus `MemoryLow=350M` on `system.slice` via `systemctl set-property`, needed for the protection to apply), so other processes get swapped or OOM-killed first. Its peak is ~300MB. Idle Claude Code sessions use 75-270MB each; archive them before heavy work.

## Who's online

`scripts/rcon.py who` runs rcon `status` and prints each connected human (name, steam_id, ping or CNCT while connecting) and the bot count. Exit codes: 0 restart OK (empty, or only Jazcash, steam_id `76561197998402796`), 1 other people connected, 2 no answer. `stats/jca-live.json` (`t` is a Unix timestamp; older than 15s means the gametype isn't running) and jazcash.com/jca/live show the same from the gametype's side, but miss clients that are still connecting, so use `who` for restart decisions.

## rcon

`scripts/rcon.py <command ...>` sends any console command to 127.0.0.1:44400 and prints the reply. It reads `rcon_password` from server.cfg itself: never print, log or commit the password. Most cvars can be changed live this way, e.g. `scripts/rcon.py g_jca_autobalance 25`. A cvar set over rcon lasts until the next restart (or until jca.cfg sets it again at the next gametype load), so also put lasting changes in the right config file.

Useful commands: `status`, `serverinfo`, `map <name>` (changes map now: interrupts players, same rule as a restart), `maplist rebuild` (rescans paks and map titles, safe), `kick <num>`, `cvarlist g_jca`.

## Config files

Neither config file is in git. Before editing one, copy it to `<file>.bak-YYYYMMDD-HHMMSS` next to it (that's the existing convention), and describe the change in this doc.

- **server.cfg** (`~/warfork/server/basewf/`): runs once at startup. Sets `g_gametype "jca"`, hostname (overwritten by the gametype, see below), Steam auth, ports, `sv_http`, `sv_maxclients 256` (engine maximum; restart to change), `rcon_password`, the map list and votes.
  - Votes: gametype, `numbots` and `maxteamplayers` votes are off (a `numbots 99` + `maxteamplayers 50` + `rebalance` spam hung the engine in `SNAP_WriteFrameSnapToClient`), `g_votable_gametypes` is just `jca`. Map votes are on but limited by `g_enforce_map_pool 1` to `g_map_pool`.
  - Maps: configured once, as `g_maplist` (with `g_maprotation`). The gametype copies `g_maplist` into `g_map_pool` at load and whenever it changes ([map-pool.as](../../gametypes/jca/map-pool.as)), so never set `g_map_pool` anywhere. `servermaplist` hides pool maps without a title and some BSPs have none, so add `<write dir>/maps/<name>.txt` (first token is the title) for those and run `maplist rebuild`.
  - Hostname: the gametype keeps `sv_hostname` equal to `g_jca_hostname` (default `JCA London`) plus ` - Vamp` while vamp is on, so change the name in `g_jca_hostname`, not `sv_hostname` ([server-title.as](../../gametypes/jca/server-title.as)).
- **jca.cfg** (`<write dir>/configs/server/gametypes/`): runs every time the gametype loads (every map). Sets `g_inactivity_maxtime 30`, `g_antilag_maxtimedelta 250`, `g_vote_cooldowntime 30` (engine default 5; the `g_callvote_*` names don't exist), `g_teams_maxplayers 8`, `g_jca_autoteam`, `g_jca_maxping` (0 = off). `g_jca_autobalance` isn't in it, so its script default applies. Plain cvars that must survive map loads (`g_jca_vamp`, `g_jca_hof_seq`, `g_jca_hostname`) must stay out of it. If jca.cfg doesn't exist, `GT_InitGametype` writes a default one.

## Deploying the gametype

`scripts/deploy.sh [--dry-run] [--force] [<commit>]` (default HEAD). Ask Jazcash before running it: it changes the live server, though it doesn't interrupt anyone.

- It copies the commit's `gametypes/jca*` files (never the working tree, so commit first) to the server, plus `assets/*.pk3` into `~/warfork/server/basewf` (never deleting any). It moves the `deployed` tag and appends to `~/warfork/jca-deploys.log`.
- It takes effect at the next map load: the server recompiles the gametype on every `SpawnServer`. The current game carries on. Forcing it sooner with rcon `map` interrupts players (same rule as a restart).
- Rolling back is `scripts/deploy.sh <older-commit>`. Don't hand-copy files or make backup folders.
- If the live copy differs from the `deployed` tag (someone edited the server directly) it stops. Commit those changes into the repo, then rerun with `--force`.
- A pak the server hasn't seen before only loads after `scripts/rcon.py maplist rebuild` (`FS_Rescan`) or a restart; the script says when.
- After the next map change, check the log for compile errors: `grep -n -A5 -i "error\|warning" ~/.local/share/warfork-2.1/basewf/wfconsole.log | tail -40`. If the gametype fails to compile the server falls back and players notice, so roll back straight away.

## Compile-check

There's no compiler outside the game. Before deploying, run `scripts/compile-check.sh` (working tree) or `scripts/compile-check.sh <commit>`, outside the sandbox. It starts a private server with its own HOME on port 44490 for ~20s, prints the script compiler's output (`ERROR: jca/<file>.as <line>:<col>: ...` on failure, `Gametype 'Jaz's Clan Arena' initialized` on success) and exits 1 if the build failed. It only proves the scripts compile; behaviour still needs reasoning or a test with a client.

The live server owns 44400 and 44444, so never use those. For changes to how paks are delivered to clients (pure list, HTTP downloads), also test end to end with a real client on a throwaway server before going live: the flags pak locked everyone out once (see the flags notes in [../CLAUDE.md](../CLAUDE.md)).

## Data files: handle with care

- `stats/jca-events.jsonl`: append-only, live player data, the source of everything on jazcash.com. Never truncate or rewrite it. If you change the line format, bump `STATS_VERSION` in stats.as and update `~/jazcash.com/server/utils/jca/ingest.ts`.
- `ratings/jca.txt`: one player per line, `<steam_id> <mu> <sigma> <rounds> <name>`. Live player data: don't delete or overwrite it without asking.
- `~/jca-data/`: the website's SQLite db (derived from the event log, can be rebuilt), session secret, GeoIP database, IP backfill. See the website docs.

## Not in git (yet)

server.cfg, jca.cfg, map title files, the systemd unit and its drop-ins live only on this machine, with `.bak` copies as the only history. When you change one, say exactly what changed in this doc so the next agent knows the current state.
