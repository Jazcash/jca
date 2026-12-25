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
| Main config | `~/warfork/server/basewf/server.cfg`, from `server/install/basewf/server.cfg` in this repo |
| Secrets (rcon/join password) | `~/warfork/server/basewf/server-secrets.cfg` (mode 600, **never in git**, server.cfg execs it) |
| Write directory | `~/.local/share/warfork-2.1/basewf/` (everything the server writes, plus jca.cfg) |
| Gametype config | `<write dir>/configs/server/gametypes/jca.cfg`, from `server/home/basewf/configs/...` |
| Console log | `<write dir>/wfconsole.log` |
| Ratings | `<write dir>/ratings/jca.txt` |
| Stats event log | `<write dir>/stats/jca-events.jsonl` |
| Live scoreboard | `<write dir>/stats/jca-live.json` |
| Installed maps and rotation (for jazcash.com/jca/maps) | `<write dir>/stats/jca-maps.json` |
| Files jazcash.com writes for the game | `<write dir>/stats/jca-announce.txt`, `<write dir>/stats/jca-countries.txt`, `<write dir>/stats/jca-maptitles.txt`, `<write dir>/stats/jca-rotation.txt`, `<write dir>/stats/jca-tips.txt` (warmup tips, edited on jazcash.com/jca/admin/tips; changes and who made them are logged in `~/jca-data/tips-changes.jsonl`) |
| Map titles for BSPs without one | `<write dir>/maps/<name>.txt`, from `server/home/basewf/maps/` |
| systemd unit and drop-ins | `/etc/systemd/system/warfork.service{,.d/memory.conf,.d/no-stock-maps.conf,.d/crash-logging.conf}`, `/etc/systemd/system/system.slice.d/warfork-memory.conf`, `warfork-pcap.service`, `warfork-monitor.service`, from `server/systemd/` |
| Crash evidence | `~/warfork/crash/<date>_<time>/` (one per crash, newest 5 kept), `~/warfork/crash/monitor/<day>.log`, `/var/log/warfork-pcap/` (root-only); see [Crash logging](#crash-logging) |
| Stock map pak, taken off the server | `~/warfork/removed-paks/data1_21pure.pk3` (see [Maps](#maps)) |
| Deploy history | `~/warfork/jca-deploys.log` (config deploys are the `config` lines), the `deployed` (gametype) and `deployed-config` git tags |
| Engine source | `~/warfork/engine-src` (don't clone it again, never into `/tmp`) |
| steamcmd | `~/warfork/steamcmd` |

Ports: game UDP 44400, HTTP downloads `sv_http_port` 44444/tcp, both IPv4 only (`sv_ip6 ""`, see [IPv6 is off](#ipv6-is-off)). Throwaway test servers use 44490.

## The service

systemd unit `warfork.service` (`systemctl cat warfork`): runs as `ubuntu` in `~/warfork/server`, `ExecStartPre` updates the game through steamcmd (so every start can pull an engine update), `ExecStart=/bin/sh jca-server/start.sh +exec server.cfg` (see [Our server build and Jazbot](#our-server-build-and-jazbot)), `Restart=on-failure`.

- Status: `systemctl status warfork`, `journalctl -u warfork -n 100`. The system journal is capped at 500 MB
  (`/etc/systemd/journald.conf.d/size.conf`, 2026-12-03; it was 3.9 GB): the oldest messages go first, so recent ones are always kept.
- Restart: `sudo systemctl restart warfork`. **Run `scripts/rcon.py who` first** and only go ahead if it exits 0 (empty, or only Jazcash) or Jazcash has explicitly OK'd this restart. A restart takes a while (steamcmd update first), and players have to reconnect.
- A restart is only needed for: `sv_pps`, `sv_maxclients`, engine updates, new paks (don't use `maplist rebuild` for those, see [Maps](#maps)), or a hung server. Gametype deploys don't need one.
- Restart later, when it's empty: `scripts/restart-when-empty.sh [--server <id>] --install [--move-pak <name.pk3>]...` (`--server` for another node: it checks `rcon.py --server <id> who` and stops/starts that node over SSH, with its own cron line `# jca-restart-when-empty-<id>`, state and log) adds a one-shot cron job (crontab of `ubuntu`, marked `# jca-restart-when-empty`) that checks `rcon.py who` every minute and, after 2 OK checks in a row, stops the server, moves the named paks to `~/warfork/removed-paks/`, starts it, checks port 44444 bound on IPv4 (one more stop/start if not, see below), then removes its own cron line. It gives up after 72h. `--status` shows the job and the log (`~/.local/state/jca-restart-when-empty/log`), `--cancel` removes it. Use it instead of keeping an agent session open polling for an empty server (Jazcash's request, 2026-11-30: a session waiting burns tokens). Background `sleep` loops in agent sessions also got killed after one iteration that day.
- Snapshot rate: `sv_pps` can only be set on the command line, i.e. in ExecStart (`+set sv_pps ...`). It's unset, so the engine default of 20 applies (40 was tried and reverted while checking whether it hurt players' connections).
- Memory: the VPS (OVH "VPS Le-4": 4 vCPU, 3.8GB RAM usable, 80GB disk, 1Gbit/s; upgraded on 2026-11-28 from Le-2: 2 vCPU, 1.9GB, 40GB, 500Mbit/s, partly because of the swapping below) also builds jazcash.com and runs the Claude Code sessions. The upgrade was a reboot with the IP, data and services unchanged; cloud-init grew the root partition to the new disk by itself at boot. The game server has priority over everything else on the box (Jazcash, 2026-12-04). The drop-in `/etc/systemd/system/warfork.service.d/memory.conf` gives it `MemoryMin=500M` (a hard guarantee: the kernel never reclaims or swaps that much of it, whatever else needs memory), `MemorySwapMax=0`, `OOMScoreAdjust=-1000` (never OOM-killed), `CPUWeight=1000` and `Nice=-5`; `system.slice.d/warfork-memory.conf` gives `system.slice` the same `MemoryMin` (protection only reaches a cgroup through protected parents) and `CPUWeight=400` over `user.slice`, where Claude sessions and their dev servers run. Before 2026-12-04 it was only `MemoryLow=350M` (also set on `system.slice` with `systemctl set-property`, in `/etc/systemd/system.control/system.slice.d/50-MemoryLow.conf`, which overrides `/etc/systemd/system` drop-ins, so it was deleted), `MemorySwapMax=0` and `OOMScoreAdjust=-900`. `MemoryLow` alone didn't stop it being swapped: on 2026-11-28 over half the server was in swap (the kernel breaches `MemoryLow` when nothing else is reclaimable, see `memory.events` `low` in `/sys/fs/cgroup/system.slice/warfork.service/`; it had counted 35k breaches by 2026-12-04), giving ~1 major page fault/s and 196k UDP `RcvbufErrors` in `/proc/net/snmp` (packets dropped while the server stalled), which players felt as lag. Check `grep VmSwap /proc/$(pgrep -f 'wf_server.*server.cfg')/status` is 0 and the UDP `RcvbufErrors` counter if lag is reported again. The cgroup settings apply live on `daemon-reload`; `Nice` only at the next start (or `sudo renice -n -5 -p <pid>`), and `OOMScoreAdjust` likewise (or write `/proc/<pid>/oom_score_adj`). Its peak is ~300MB. Idle Claude Code sessions use 75-270MB each; archive them before heavy work. Dev servers are the other big user (a `nuxi dev` grows to 0.8-1.4GB): on 2026-12-04 two forgotten ones held 2.2GB and pushed the site and the web relay into swap. `scripts/dev-servers.sh` lists them (with the Claude session that started each, found through `CLAUDE_CODE_SESSION_ID` in the process environment, and how long since that session's transcript in `~/.claude/projects/` changed) and `stop <pid>` stops one; the crontab runs `dev-servers.sh reap` every 10 minutes (installed with `--install`), which stops those whose session has been inactive over an hour and all but the most recently used website and game one, logging to `~/warfork/dev-servers.log`. Live services (anything in a `system.slice/*.service` cgroup) are never touched.

## Our server build and Jazbot

Since 2026-12-23 (Jazcash). **Jazbot** is Jazcash's neural-network bot. It plays whoever waits alone on a server and leaves when a second
human joins a team. Its name in game is its version ("Jazbot 1.0"). It's made in the `warfork-bot` repo on Jazcash's PC, whose
`server/jca/README.md` has everything about it; releases are deployed from there (`server/jca/deploy_bot.sh <version>`).

- The bot and its watcher run on `nbg` (62.83.178.14): `jazbot.service`, `~/jazbot/` (`current` -> `releases/<version>`, `config.json` lists the
  servers), key in `/etc/jazbot.env` (root only). Lowest CPU priority, 1.8GB memory cap. Per bot playing: ~1/3 core, ~400MB. Off switch:
  `sudo systemctl disable --now jazbot` (a bot that's playing leaves properly). Log: `journalctl -u jazbot`.
- It isn't an engine bot: it connects like a player but has no Steam account. The stock server kicks those, so `warfork.service` starts
  `~/warfork/server/jca-server/start.sh`, which runs **our build** (`jca-server/wf_server.x86_64`: Warfork 2.15 at commit 82128e31 plus a login
  exception for our bot). It needs both the secret `sv_botauth_key` and an address in `sv_botauth_ips`, both in `server-secrets.cfg`.
- steamcmd still updates the stock server at every start. If its sha256 is no longer the one in `start.sh`, start.sh runs the stock one:
  everything works except that the bot can't join. `journalctl -u warfork | grep jca-server` says which build runs. Then rebuild
  ours from the new source (warfork-bot repo) and update the hash. To force stock: remove `jca-server/wf_server.x86_64` and restart.
- Our build marks the bot with the userinfo key `jcabot` (stripped from everyone else); the gametype reads it in `isHouseBot()` (utils.as):
  its rounds aren't recorded, and joiners are placed as if it weren't there (teams.as `pickTeam`, `houseBotLeft`).
- `rcon.py who` doesn't count it as a human (no steam id), so it never blocks a restart.

## Who's online

`scripts/rcon.py who` runs rcon `status` and prints each connected human (name, steam_id, ping or CNCT while connecting) and the bot count. Exit codes: 0 restart OK (empty, or only Jazcash, steam_id `76561197998402796`), 1 other people connected, 2 no answer. `stats/jca-live.json` (`t` is a Unix timestamp; older than 15s means the gametype isn't running) and jazcash.com/jca/live show the same from the gametype's side, but miss clients that are still connecting, so use `who` for restart decisions.

## rcon

`scripts/rcon.py <command ...>` sends any console command to 127.0.0.1:44400 and prints the reply. It reads `rcon_password` from server-secrets.cfg itself (falling back to server.cfg): never print, log or commit the password. `say <message>` is rewritten to `set g_jca_say "<message>"` (the site's console does the same), because the engine's rcon quotes every word and plain `say` shows them all quoted in game (CLAUDE.md, "Console chat over rcon"). Most cvars can be changed live this way, e.g. `scripts/rcon.py g_jca_autobalance 25`. A cvar set over rcon lasts until the next restart (or until jca.cfg sets it again at the next gametype load), so also put lasting changes in the right config file. Jazcash also has a console page on jazcash.com/jca/admin/console (since 2026-12-04, his Steam account only; it sends rcon the same way, logs each command to `~/jca-data/console-log.jsonl` and shows the tail of `wfconsole.log`, see `~/jazcash.com/.claude/CLAUDE.md`), so a cvar may have been changed from there. Note `wfconsole.log` holds the rcon password in plain text: the engine logs every rcon packet as `Rcon from <addr>:` then `<password> <command>` (sv_oob.c). Never paste or publish raw log lines after an rcon header; the site's log tail masks them.

Useful commands: `status`, `serverinfo`, `map <name>` (changes map now: interrupts players, same rule as a restart), `maplist rebuild` (rescans paks and map titles; fine for new `maps/*.txt` titles, but it hung the live server when 76 new paks were on disk, see [Maps](#maps)), `maplist <pattern>` (lists matching maps in the engine's map list, with titles), `kick <num>`, `cvarlist g_jca`.

## Config files

All of them are in git under `server/` and deployed with `scripts/deploy-config.sh` (see [Deploying config](#deploying-config)). Edit the repo copy, never the live file, and don't make `.bak` copies any more: git is the history. (The old `.bak*` files next to the live configs predate this and contain the rcon password; leave them or delete them, never commit them.)

- **server.cfg** (`~/warfork/server/basewf/`, repo `server/install/basewf/server.cfg`): runs once at startup. Sets `g_gametype "jca"`, hostname (overwritten by the gametype, see below), Steam auth, ports, `sv_http`, `sv_maxclients 256` (engine maximum; restart to change), the map list and votes, and runs `exec server-secrets.cfg`.
  - Secrets: `rcon_password` and `password` (join password, empty) are only in `~/warfork/server/basewf/server-secrets.cfg` (mode 600, gitignored; template in `server/install/basewf/server-secrets.cfg.example`). `exec` finds it through the engine's search paths. The HTTP server (`sv_http`) only serves paks and demos, so it can't leak it. To change the rcon password, edit that file on the server, run `scripts/rcon.py exec server-secrets.cfg` (applies it live), and nothing else needs to change. deploy-config.sh refuses a commit whose `server/` sets either, and refuses to run if the secrets file is missing.
  - Votes: gametype, `numbots` and `maxteamplayers` votes are off (a `numbots 99` + `maxteamplayers 50` + `rebalance` spam hung the engine in `SNAP_WriteFrameSnapToClient`), `g_votable_gametypes` is just `jca`. `timeout` and `timein` votes are off too (Jazcash, 2026-11-30), and the `timeout` command itself is off through `g_maxtimeouts 0` in jca.cfg (the engine's `Cmd_Timeout_f` refuses at 0; an op's `opcall timeout` still works). Map votes are on, and since 2026-11-28 `g_enforce_map_pool 0` allows any installed map.
  - Maps: configured once, as `g_maplist` (with `g_maprotation`). Since 2026-12-03 the rotation is managed on jazcash.com/jca/admin/maps (Steam sign-in, admins only): the site writes `<write dir>/stats/jca-rotation.txt` (one map per line) and the gametype sets `g_maplist` from it at every map load and within 5s of a change (`applyRotationFile` in map-pool.as; unknown names dropped, fewer than 3 installed maps ignored). Once that file exists, server.cfg's `g_maplist` is only the fallback and an rcon `g_maplist` only lasts until the next map load, so change the rotation on that page (or in the file), not server.cfg. Every change made there is logged in `~/jca-data/rotation-changes.jsonl`; the file is not in git. The gametype copies `g_maplist` into `g_map_pool` at load and whenever it changes ([map-pool.as](../../gametypes/jca/map-pool.as)), so never set `g_map_pool` anywhere. Since 2026-11-28 `g_enforce_map_pool` is 0 (Jazcash: let players callvote any map), so the pool is unused and `callvote map` takes any installed map, including the extra maps in texture paks (quake3.pk3's q3dm/q3ctf maps, every scale in the scaled_map paks); `servermaplist` then lists every titled installed map. Set it back to 1 to limit votes to the rotation. `servermaplist` hides pool maps without a title and some BSPs have none, so add `<write dir>/maps/<name>.txt` (first token is the title) for those and run `maplist rebuild`.
  - Hostname: the gametype keeps `sv_hostname` equal to `g_jca_hostname` (default `JCA London`; set per server in `server-secrets.cfg`, London: `JCA - EU (London)`) plus ` - Vamp` while vamp is on, so change the name in `g_jca_hostname`, not `sv_hostname` ([server-title.as](../../gametypes/jca/server-title.as)).
- **jca.cfg** (`<write dir>/configs/server/gametypes/`, repo `server/home/basewf/configs/server/gametypes/jca.cfg`): runs every time the gametype loads (every map). Sets `g_inactivity_maxtime 30` (only callvotes use it since 2026-12-15: AFK players are removed at Fight! by afk.as, not by the engine), `g_antilag_maxtimedelta 250`, `g_vote_cooldowntime 30` (engine default 5; the `g_callvote_*` names don't exist), `g_teams_maxplayers 8`, `g_jca_autoteam`, `g_jca_maxping` (0 = off). `g_jca_autobalance` isn't in it, so its script default applies. Plain cvars that must survive map loads (`g_jca_vamp`, `g_jca_hof_seq`, `g_jca_hostname`) must stay out of it. If jca.cfg doesn't exist, `GT_InitGametype` writes a default one.

## Deploying the gametype

`scripts/deploy.sh [--dry-run] [--force] [<commit>]` (default HEAD). Ask Jazcash before running it: it changes the live server, though it doesn't interrupt anyone.

- It copies the commit's `gametypes/jca*` files (never the working tree, so commit first) to the server, plus `assets/*.pk3` into `~/warfork/server/basewf` (never deleting any). It moves the `deployed` tag and appends to `~/warfork/jca-deploys.log`.
- It takes effect at the next map load: the server recompiles the gametype on every `SpawnServer`. The current game carries on. Forcing it sooner with rcon `map` interrupts players (same rule as a restart).
- Then it deploys the same files to every other game node in `~/jca-data/nodes.json` (see [Multiple servers](#multiple-servers-and-the-agent)) over SSH; `--dry-run` shows what would change on each. A node it can't reach is reported (the tag still moves, the hub's own server has it): deploy the same commit again once it's back. The rules above about restarts apply to each node (`scripts/rcon.py --server <id> who`).
- The agent too: the commit's `agent/` goes to this box and every node, where `agent/install.sh` renders the unit for that box (user, home, the node binary already in its installed unit) and replaces and restarts the agent only if `jca-agent.mjs` or the unit changed (a restart never touches the game; the agent carries on from its saved position). `--dry-run` says `would update ... and restart it` per box. A box without the agent installed is skipped. Rolling back the gametype rolls the agent back with it.
- Check that every server runs the same things: `scripts/check-nodes.sh [--full]` (read-only, a few seconds). It compares the gametype, paks (by size; `--full` by sha1, ~5s), map titles, the server/ configs and units as of the `deployed-config` tag, the agent, the engine, and whether warfork and jca-agent run, on every node against this box, and this box's gametype and agent against the `deployed` tag; exit 1 lists what differs and which script fixes it. Per-box values (home, unit user, the agent's node binary, comments) are normalised away. The per-box inventory is `scripts/node-manifest.sh`, piped to each node over SSH. Run it after any deploy and whenever something seems different on one server.
- Rolling back is `scripts/deploy.sh <older-commit>`. Don't hand-copy files or make backup folders.
- If the live copy differs from the `deployed` tag (someone edited the server directly) it stops. Commit those changes into the repo, then rerun with `--force`.
- A pak the server hasn't seen before only loads after `scripts/rcon.py maplist rebuild` (`FS_Rescan`) or a restart; the script says when. With many new paks prefer a restart when the server is empty: `maplist rebuild` with 76 new paks on disk hung the live server (see [Maps](#maps)).
- After the next map change, check the log for compile errors: `grep -n -A5 -i "error\|warning" ~/.local/share/warfork-2.1/basewf/wfconsole.log | tail -40`. If the gametype fails to compile the server falls back and players notice, so roll back straight away. A map load you start yourself with `scripts/rcon.py map <name>` is different: the engine redirects everything printed while an rcon command runs to the rcon reply, so that load's `SpawnServer`/`Initializing script` lines (and any compile errors) are in `rcon.py`'s output and never reach `wfconsole.log`. Keep that output (don't send it to /dev/null). Don't filter the log with `grep -v -A1 "^Rcon from"`-style tricks either: that prints the password line that follows each rcon header.

## Compile-check

There's no compiler outside the game. Before deploying, run `scripts/compile-check.sh` (working tree) or `scripts/compile-check.sh <commit>`, outside the sandbox. It starts a private server with its own HOME on port 44490 for ~20s, prints the script compiler's output (`ERROR: jca/<file>.as <line>:<col>: ...` on failure, `Gametype 'Jaz's Clan Arena' initialized` on success) and exits 1 if the build failed. It only proves the scripts compile; behaviour still needs reasoning or a test with a client.

The live server owns 44400 and 44444, so never use those. For changes to how paks are delivered to clients (pure list, HTTP downloads), also test end to end with a real client on a throwaway server before going live: the flags pak locked everyone out once (see the flags notes in [../CLAUDE.md](../CLAUDE.md)). The same goes for `jca_mapvote_v<N>.pk3` (map vote page), delivered the same way.

A joinable test server for Jazcash (done for the map vote, 2026-11-26): its own HOME (`~/jca-mapvote-test`, with `.steam` symlinked to `~/.steam` so Steam auth works) whose `.local/share/warfork-2.1/basewf` holds `git archive HEAD` of the gametype, the new pak, a copy of jca.cfg with test tweaks (`g_scorelimit 1`, so one round ends the game, and `g_numbots 1`; Jazcash's choice) and a `test.cfg` (port 44490, `sv_http_port` 44491, `sv_public 0`, join `password` always `fish` (Jazcash's choice, so he doesn't need a new one each time), random `rcon_password`, mode 600). Run `HOME=<dir> ./wf_server.x86_64 +exec test.cfg +map wfca1` from `~/warfork/server` under `timeout`. ufw only allows the live ports, so open `44490/udp` and `44491/tcp` with `sudo ufw allow ... comment '... (temp)'` and delete those rules (`sudo ufw delete allow 44490/udp`, same for 44491/tcp) and the directory when done. A plain curl of the HTTP port gets an empty reply, live too: it only serves connected clients. With bots (`g_numbots`), copy the stock `navigation/wfca1.nav` (from `data0_21.pk3`) to `<test write dir>/basewf/navigation/<map>.nav` for every rotation map first, or bots vanish as soon as someone votes a custom map (happened on the AFK test server, 2026-12-15; see Bot tests below). Port 44492 (and 44491/udp) belong to the WarforkTV relays: don't use them for throwaway servers.

A test server that needs a different set of install paks (done for removing the stock maps, 2026-11-27): the install dir's `basewf` is shared with the live server, so build a separate one (`~/jca-nodata1-test/install`) of hard links to `~/warfork/server`'s files and `basewf` files (symlinks for `libs`, `steamapps`), leaving out the paks under test and `server.cfg`/`server-secrets.cfg`, put `test.cfg` in its `basewf`, and run `./wf_server.x86_64` from there. To stop it, kill the `wf_server.x86_64` process itself (check `/proc/<pid>/cwd` is the test dir): killing its `timeout` parent leaves it running.

Bot tests (done for the countdown spawn fix, 2026-11-28): a throwaway server like compile-check's (own HOME, `fs_game jcatest`, a free 4449x port) with `+set g_numbots 16 +set sv_maxclients 20 +set g_warmup_timelimit 1` plays 8v8 with bots and needs no client. Bots only spawn when the map has a navigation file (`AI: Can't spawn bots without a valid navigation file`, `bot_spawn.cpp`), and most custom maps have none. The loader only checks the file's version, not which map it's for, so copying a stock one (`navigation/wfca1.nav` from `data0_21.pk3`) to `<test write dir>/navigation/<map>.nav` makes bots spawn on any map. They wander badly and rarely finish rounds, so for spawn tests also patch the test copy to end each round a few seconds after "Fight!" and `G_Print` probes (e.g. telefrags in the `kill` score event, dead players at `roundStarted`). Result on campgrounds, 13 rounds each: before the fix 70 countdown telefrags and 63 players dead at "Fight!", after it 8 telefrags (all respawned) and 0 dead. That fix (spawn-spread.as) was removed on 2026-11-30 because it split teams across the map, which this test didn't measure; for spawn changes also log how far each player spawns from their team's anchor. Run one bot server at a time: two at once on the old 2GB VPS was followed by an outage (turned out to be the host's resize, but don't stack them).

## Maps

The rotation maps are installed (Jazcash's choice, 2026-11-27), plus the texture paks some of them need (see below): `g_maplist` in server.cfg, each in its own pak in `~/warfork/server/basewf`. The stock maps all ship in one pak, `data1_21pure.pk3`, which was moved to `~/warfork/removed-paks/`. It can't be edited to drop maps: its name makes it pure, so clients check it against their own copy. wfca1, the one stock map in the rotation, is in `assets/map_wfca1.pk3` (`scripts/build-wfca1-pak.sh`, deployed by `scripts/deploy.sh`; clients download it once, ~6.6MB, tested with a real client first). Its levelshot, minimap and bot navigation are in `data0_21.pk3`, which stays. The unit's `ExecStartPre` runs `steamcmd app_update` before every start, which may restore the stock pak, so the drop-in `warfork.service.d/no-stock-maps.conf` moves it back out right after (journal line `moved ... out`). To put a stock map back, give it its own pak the same way (a new name no client has been offered), or remove that drop-in and move the pak back for all of them. To add a custom map: its pak into `basewf`, the name into the rotation (jazcash.com/jca/admin/maps once the server has it; see Maps under configs) (and `maps/<name>.txt` if its BSP has no title), then restart when `scripts/rcon.py who` says it's OK (see the hang below).

57 maps were added on 2026-11-27 (the rotation went from 13 to 69 maps). longestyard was taken out of the rotation on 2026-11-30 (Jazcash) but its pak stays installed, so it can still be callvoted. Jazcash tested them on a passworded throwaway server first. Many are Quake 3 / Quake Live conversions that use textures from other paks, found by reading each BSP's shader lump and the shader files against the stock paks and Jazcash's downloads folder. These texture paks were installed with them: `quake3.pk3` (268MB, Quake 3 textures, needed by 28 maps), `texturepack.pk3`, `cw_tex1.pk3`, `cw_tex2.pk3`, `tex_bb2fix.pk3`, `tex_ecel.pk3`, `xcm_tricks2.pk3`, `avrdm1b.pk3`, `speedyctf.pk3`, `outpost.pk3`, `xfdm2.pk3`, `scaled_map_oxodm14.pk3`, `scaled_map_oxodm20.pk3`, `scaled_map_oxodm73.pk3` (Quake Live textures for longestyard, campgrounds, oxodm14_130 and, until it was removed, furiousheights), `map_bipfinal.pk3` (removed 2026-11-29), `map_slide_factory_b1.pk3`, `map_slidehouse_lava.pk3`, `cocaine_b4.pk3`, `Wctc2_003.pk3`, `trespass.pk3`, `rustgrad.pk3`. Several of them contain maps of their own (quake3.pk3 has the q3dm/q3tourney/q3ctf maps, the scaled_map paks have every scale), so those show on jazcash.com/jca/maps as not in rotation. Don't remove them while a rotation map needs them. For maps in several scales only the largest is in the rotation (goldleaf_130, oxodm19_125, oxodm54_125, blood_covenant_125). Some textures weren't in any pak (mostly longestyard's Quake Live pads, campgrounds' sky, sohca1 walls, poundtown windows); Jazcash accepted those. Caveat not yet tested with a real client: clients only download paks on the pure list, and the engine puts a map's own pak there, not texture paks, so a player without e.g. quake3.pk3 probably sees missing textures on those maps. A gametype `G_PureFile` per map (like the flags pak, only during `GT_InitGametype`) would fix that, at the cost of the download. Since 2026-12-06 jazcash.com/jca/maps offers each map with the extra paks it needs, and all of them in one zip (`server/utils/jca/map-downloads.ts` there works out the extras from the BSPs), which covers players who install them by hand. campgrounds (not #q3dm6, "The Campgrounds", which stays) was taken out of the rotation and its pak `campgrounds.pk3` deleted on 2026-11-28 (Jazcash's choice), then put back the same day from a pak Jazcash uploaded (sha1 `c97641c6...`, 27 spawns like before; the old pak wasn't kept, so it's not proven byte-identical to the one clients downloaded: if players report "Pure check failed: basewf/campgrounds.pk3", that's why), back to 69 maps. oxodm14_130 (Furious Heights at 130% scale, from `scaled_map_oxodm14.pk3`, which was already installed for textures; a separate map from `furiousheights`, which has the same title) was added the same day, making 70. The countdown spawn spread (spawn-spread.as) was added for it in between. furiousheights was taken out of the rotation and its pak `ql_furiousheights.pk3` (only that map and its levelshot) moved to `~/warfork/removed-paks/` on 2026-11-29 (Jazcash's choice), making 69; `scaled_map_oxodm14.pk3` stays, oxodm14_130 needs it. bipbeta2 (rotation) and bipfinal (not in rotation; `map_bipfinal.pk3` was listed as a texture pak but only held that map) were removed the same way, same day (Jazcash's choice): `bipbeta2.pk3` and `map_bipfinal.pk3` to `~/warfork/removed-paks/`, `maps/bipbeta2.txt` deleted, making 67 (the count of 68 written then was off by one). Their one texture, `textures/50u1ca1/stone001.jpg`, is also in `50u1ca1.pk3`. campgrounds was taken out of the rotation and `campgrounds.pk3` moved to `~/warfork/removed-paks/` (by `scripts/restart-when-empty.sh`, queued 2026-11-30 23:31 UTC while 12 people were on; it restarted the server at 23:40 UTC once it emptied, the script's first real run, and both HTTP binds came up) on 2026-11-30 (Jazcash's choice, after players reported it broken that evening; the cause wasn't looked into: candidates are the pure check mismatch above and its countdown telefrags), making 66. The Quake Live texture paks listed for it stay: longestyard and others still use them. cwL3 (War-Sand), cwM5, cwM6 (LLtdm3) and cwS1 were added on 2026-12-03 (Jazcash uploaded them with `cw_tex2.pk3`, which was already installed and byte-identical), making 70. Their paks keep the names they came with (`cwL3.pk3` etc., from the same 2009 "cw" pack as cwM1-3/cwL2), so clients that already have them don't download again. Three of their shaders aren't in any pak on the server or in `~/warfork/removed-paks` (cwL3 `textures/ladelulaku/lighttest`, cwM6 `textures/team0ups/glass` and `textures/wdm4/blx_ecel_bounce_nooffset`); accepted like the ones above. cwM5 and cwS1 have no BSP title and cwM6's is `^7LLtdm^13^7v24 - 01/25/09`, hence their `maps/*.txt`. Their levelshots are in `jca_levelshots_v2.pk3` (2026-12-06) and v3 (the same pictures under `gfx/jca_levelshots/`, see CLAUDE.md map vote). On 2026-12-06 13 more map paks were installed in basewf and added to the rotation later that day (Jazcash), with a forced restart while people were on (Jazcash said OK): `aow-fragland_b7-1.pk3`, `bubdm1.pk3`, `firstrebirth.pk3`, `jaxdm8.pk3`, `lastarena.pk3`, `map-burning1.pk3` (map `burning1`), `map_oxodm3.pk3` (map `oxodm3`), `q3ngiarena2.pk3`, `reactor.pk3`, `revolve.pk3`, `sf3dm1.pk3`, `storm3tourney8.pk3`, `ts_ca1.pk3`. None defines a `levelshots/` shader and no BSP name clashes with an installed one; every shader their BSPs use is on the server except invisible tool ones (`textures/common/hintskip`, `watercaulk`, `woodclip`, `full_woodclip`); most lean on `quake3.pk3`/`texturepack.pk3`/`xcm_tricks2.pk3` and a few other installed paks, so the pure-list caveat above applies to them too. aow-fragland_b7-1 and oxodm3 have no BSP title, hence their `maps/*.txt` (oxodm3's .arena calls it "cs_assault for Quake 3"). Their screenshots (and the cw ones) are in `~/jca-data/map-images` and `jca_levelshots_v2.pk3` (v3 for the vote page). New maps are added from Jazcash's PC with the `warfork-add-maps` Claude skill there (`~/.claude/skills/warfork-add-maps`): it makes both image sizes, builds the next levelshots pak from the previous one, uploads and installs, never touching the rotation. Bumping `LEVELSHOTS_PROBE`/`VERSION`, committing the pak to `assets/` and the restart + deploy are then done here. `precache()` pure-lists the previous levelshots version (`LEVELSHOTS_PROBE_PREV`) while the new pak isn't loaded yet, so the deploy can go out before the restart. Titles for maps whose BSP has none are in `server/home/basewf/maps/` (named from the file name, Jazcash can rename them).

firstrebirth was replaced by `firstrebirth_visfix` (`firstrebirth_visfix.pk3`, sha1 `7e15cc48...`) on 2026-12-22 (Jazcash; he has the author Gelenkbusfahrer's permission to modify it). Players in midair were invisible, mostly in the middle of the atrium: Warfork's renderer leaves BSP leaves without drawable faces out of `visleafs` (`Mod_CreateVisLeafs`, `r_model.c`), so `R_VisCullSphere` hides a player who is entirely inside such leaves, although the server sends them. The new BSP gives each of those leaves in the playable area a reference to an existing nearby face (only the leafs and leaffaces lumps differ); it has a new name because clients have the old pak. Checked by simulating the culling, not yet seen in a real client. Any map with big open or hint-split areas can have this; `r_novis 1` on the client works around it. The old `firstrebirth.pk3` goes to `~/warfork/removed-paks` on each server at its next empty restart (`restart-when-empty.sh --move-pak`). firstrebirth was taken out of the rotation at 00:00 that day (Jazcash); firstrebirth_visfix was added to it in the afternoon (Jazcash's request). The map vote picture under the new name is in levelshots v4, deployed 2026-12-22 as `3f8a7c7`: that's the code commit cherry-picked onto the then live 2d437d0, because master also had Flags v3 (14af630), which was still marked not deployed. Deploying master later is fine, and brings Flags v3 with it. The website's copy is `map-images/firstrebirth_visfix.jpg`, and `firstrebirth.jpg` stays for old games.

oxodm1 (Dust 2) was replaced by `oxodm1_spawnfix` (`map_oxodm1_spawnfix.pk3`, sha1 `25da9881...`) on 2026-12-22 and added to the rotation (Jazcash). Only the entity lump differs: the 26 scattered `info_player_deathmatch` are now 16, 8 in de_dust2's CT spawn (around `268 2352 -100`) and 8 in its T spawn (around `-720 -800 156`). `setupSpawnPoints` takes a random spawn and the one furthest from it, so two clusters always put the teams at opposite ends, and each cluster has room for `spawnpointRadius` to spread 8 players (simulated, not yet played). The old `map_oxodm1.pk3` goes to `removed-paks` at each server's next empty restart. Queuing `restart-when-empty.sh --install` for a server replaces its pending job, so repeat any `--move-pak` still waiting.

Every game node must have exactly the hub's maps (the site's maps page and downloads read the hub's paks, and the shared rotation names them): after installing or removing paks or `maps/*.txt` here, run `scripts/sync-node-maps.sh [--dry-run]`, which copies every non-Steam pak and the titles to each node in `~/jca-data/nodes.json` and moves paks the hub doesn't have to the node's `~/warfork/removed-paks`. New paks then need a restart on each node too (`scripts/rcon.py --server <id> who` first). Since the agent (2026-12), the rotation file the site writes is `~/jca-data/shared/stats/jca-rotation.txt`, and the agents copy it into each game's `stats/`: edit that one, not the game's copy, which the agent overwrites.

`maplist rebuild` hang (2026-11-27, 22:29 UTC): with the 76 new paks copied into `basewf` while the server was up, `scripts/rcon.py maplist rebuild` froze the live server with 12 players on (all threads in futex waits, no CPU, no log output, no rcon) until `systemctl restart warfork`. The restart loaded the paks fine. Rcon commands sent right after it in the same second also never arrived. So for new paks, restart instead (when empty or with Jazcash's OK).

Map titles must fit in 64 bytes together with the map name: the gametype's `ML_GetMapByNum` (`asFunc_ML_GetMapByNum` in the engine's `g_ascript.cpp`) passes a `MAX_QPATH` buffer for `"<name>\0<title>"` and doesn't check the returned size, so a longer pair comes back as garbage. befca1_beta_056's BSP title ("This map is beta don't spread, copy or change it!") did that and put control characters into `stats/jca-maps.json`, which jazcash.com then can't parse (it falls back to scanning the paks and server.cfg, so the page still worked). Hence `maps/befca1_beta_056.txt`. Titles from `maps/*.txt` don't reach the engine's map list at a plain restart either: the map list is cached in `~/.cache/warfork-2.1/basewf/cache/mapcache.txt` (`MLIST_CACHE`, written at shutdown) and a cached map keeps its cached title. To pick up new titles: `sudo systemctl stop warfork`, delete that file, `sudo systemctl start warfork` (it's rebuilt from the paks). Pending as of 2026-11-27: the 25 titles added that day (airking etc.) are still untitled in the engine, so `servermaplist` hides those maps from the callvote menu (typing `callvote map <name>` works, and jazcash.com reads titles itself).

HTTP port bind failure (2026-11-27, 23:18 UTC): on a `systemctl restart` the new process logged `Error: Couldn't open TCP socket: bind` for 44444 and only listened on `[::]:44444`. IPv4 clients then couldn't download the newly deployed `jca_mapvote_v4.pk3` and got "Pure check failed: basewf/jca_mapvote_v4.pk3", so nobody new could join (players already holding the pak, like Jazcash after testing, were affected too until reconnecting to a good process). `systemctl stop`, a few seconds, `systemctl start` bound both. After any restart, check `ss -ltnp | grep 44444` shows `0.0.0.0:44444` (and no `[::]:44444`, since IPv6 is off), especially when a new pak is on the pure list. It happened again on 2026-11-29 (23:00 UTC) after a stop, 3s wait, start; a second stop, 8s wait, start bound both, so wait longer than 3s.

### IPv6 is off

`server.cfg` sets `sv_ip6 ""` (Jazcash, 2026-12-23), so the game and HTTP ports only open on IPv4, from each server's first restart after that date. Reason: in the logs up to then, players who joined over IPv6 and needed a pak mostly got "Pure check failed" (nbg: 21 of 177 such connections got in, against 423 of 523 over IPv4; nbg2: 1 of 31), usually with no transfer ever starting. IPv6 players who already had every pak got in normally. Likely cause, not proven with a capture: `SV_Web_AllowGameClientAddress` (`sv_web.c`) drops an HTTP connection whose address isn't exactly the game connection's, and IPv6 devices often use several addresses. The startup log line `Error: invalid IPv6 address:` is expected.

## Multiple servers and the agent

Since 2026-12 JCA can run on several boxes with shared stats (London on this OVH box, Nuremberg on netcup, more later). The
website (the **hub**, whichever box jazcash.com points at) never reads a game's own files: every game server, including
the one on the hub's box, runs `agent/jca-agent.mjs` (systemd `jca-agent.service`, from `agent/jca-agent.service` with the
box's user filled in; settings and its token in `/etc/jca-agent.env`, mode 600). It copies the event log, the console
log, live.json, maps.json and finished demos up to `https://jazcash.com/api/jca/agent/*`, and writes the files the site
makes for the game (the hub ratings, countries, announce, rotation, tips, map titles) into the write dir. How the site
side works: `~/jazcash.com` README "Multiple servers". The hub's list of servers is `~/jca-data/servers.json` there.

- Each server's identity: `g_jca_server_id` (in that box's `server-secrets.cfg`, e.g. `nbg`; empty on London, the legacy
  server). It's added to every stats line and to live.json as `srv`. The site goes by the agent's token, not this.
- Ratings: each server rates its own rounds into its own `ratings/jca.txt`, and `RatingSystem.mergeHub()` (ratings.as)
  takes a player's line from `ratings/jca-hub.txt` (the site's, ~5s behind) when it has more rounds, at every map load
  and round start. Never edit `jca-hub.txt` by hand: the agent overwrites it.
- The agent never sends a byte twice and never skips one: the hub appends only at the offset it already has (409 with its
  size otherwise), the agent keeps a base per log in `~/.local/state/jca-agent.json`, a deleted and recreated
  `wfconsole.log` (new inode) carries on after the hub's copy, and if the hub ever has more than the local file it only
  sends what the file gets next. If the hub is down the game is unaffected and the agent catches up. Logs:
  `journalctl -u jca-agent` (one line per kind of failure a minute).
- `agent/test/run.sh` tests all of that against a stand-in hub (`agent/test/mockhub.mjs`, ~50s); run it after any change
  to the agent.
- Users differ per box (ubuntu in London, jaz in Nuremberg): never hardcode `/home/ubuntu` in anything a node installs.
- Each node has a `~/CLAUDE.md` (from `~/jazcash-server/node/CLAUDE.md`, installed by `setup-game-node.sh`) telling a Claude
  session there what the box is, the restart rule and that the repos and docs are here on the hub. Keep it in step
  when what runs on a node changes.
- Nodes as of 2026-12-08: `london` (this box, user ubuntu, the hub too) and `nbg` (netcup Nuremberg, 62.83.178.14, user
  jaz, Debian 13, 2 vCPU / 3.8GB, Node 20 from Debian). Each server's browser name is `g_jca_hostname` in its own
  `server-secrets.cfg` (`JCA - EU (London)`, `JCA - EU (Nuremberg)`).
- Setting up a node, the relays, moving the hub: `~/jazcash-server` README ("Adding a game node", `scripts/setup-game-node.sh`,
  `scripts/relays.sh`, `scripts/adopt-agent.sh`). `setup-game-node.sh` registers each remote node in the hub's
  `~/jca-data/nodes.json` (`[{"id": "nbg", "ssh": "jaz@62.83.178.14"}]`; the hub's own server isn't listed), which
  `scripts/nodes.sh` reads for `deploy.sh`, `deploy-config.sh` and `sync-node-maps.sh`: they do this box first, then each
  node over SSH with the hub's key (`JCA_NODES_JSON` points them at another list, `JCA_NO_NODES=1` skips the nodes).
  Paths on a node are the same as here, relative to its user's home. Each node keeps its own `server-secrets.cfg`
  (rcon password, `g_jca_server_id`, `g_jca_hostname`).
- rcon to a node: `scripts/rcon.py --server <id> <command>` (address and password from `~/jca-data/servers.json`); `who`
  works the same way and counts clients without a steam id (relays, the camera) as not human.

## Data files: handle with care

- `stats/jca-events.jsonl`: append-only, live player data, the source of everything on jazcash.com. Never truncate or rewrite it. If you change the line format, bump `STATS_VERSION` in stats.as and update `~/jazcash.com/server/utils/jca/ingest.ts`.
- `ratings/jca.txt`: one player per line, `<steam_id> <mu> <sigma> <rounds> <name>`. Live player data: don't delete or overwrite it without asking. `ratings/jca-hub.txt` beside it is the site's copy of everyone's latest rating, written by the agent (see Multiple servers above).
- `demos/server/*.wfdz22` (in the write directory): the engine records a demo of every game by itself (`g_autorecord`, on by default; from the end of warmup to POSTMATCH) and keeps the newest `g_autorecord_maxdemos` (200, ~1.4GB, about a week), deleting older ones. jazcash.com/jca/watch/<game> plays them in the browser and offers them for download (`~/jazcash.com/server/utils/jca/demos.ts`, website docs "Watch page"). Raising the limit costs ~7MB of disk per game. A `.rec` file is one being recorded.
- `~/jca-data/`: the website's SQLite db (derived from the event log, can be rebuilt), session secret, GeoIP database, IP backfill. See the website docs.

## Deploying config

`server/` mirrors where each file lives: `server/install/...` → `~/warfork/server/...`, `server/home/...` → `~/.local/share/warfork-2.1/...`, `server/systemd/...` → `/etc/systemd/system/...` (via sudo). Files ending `.example` aren't deployed. To add a new config file (another map title, a new drop-in), put it at the matching path under `server/`.

`scripts/deploy-config.sh [--dry-run] [--force] [<commit>]` (default HEAD) works like deploy.sh: it deploys the commit's files (never the working tree), moves the `deployed-config` tag, logs to `~/warfork/jca-deploys.log`, and stops if the live files differ from the tag (someone edited the server directly: copy those edits into `server/`, commit, rerun with `--force`). A file deleted from `server/` since the last config deploy is deleted on the server. Rolling back is `scripts/deploy-config.sh <older-commit>`. `--dry-run` shows each change as a diff (secret values blanked). Ask Jazcash before a real deploy, as with the gametype.

It never restarts the server or changes the map; it says what each change needs:
- `server.cfg`: runs only at startup, so it applies at the next restart. Most cvars can be applied now with `scripts/rcon.py <cvar> <value>` (not latched ones like `sv_maxclients`, ports).
- `jca.cfg`: at the next map load.
- `maps/*.txt`: `scripts/rcon.py maplist rebuild` (safe).
- systemd files: it runs `sudo systemctl daemon-reload` (doesn't restart anything); they apply at the next restart.
For anything needing a restart, wait until `scripts/rcon.py who` exits 0 (the script checks and tells you) or Jazcash OKs it.

Then the same files go to every node in `~/jca-data/nodes.json` (see [Multiple servers](#multiple-servers-and-the-agent)): `install/` and `home/` into the node user's home, `systemd/` with `/home/ubuntu` and `User=ubuntu` swapped for the node's own (via `/tmp` and `sudo cp`, then `daemon-reload`), deletions too. `.example` files never go to a node, and its `server-secrets.cfg` is never touched. `--dry-run` lists each node's changes (rsync `-i` lines). A node it can't reach is reported; deploy the same commit again later. Restart a node only when `scripts/rcon.py --server <id> who` says so.

The env vars `JCA_CFG_INSTALL`, `JCA_CFG_HOME`, `JCA_CFG_SYSTEMD`, `JCA_CFG_SUDO` (empty = no sudo, no daemon-reload) and `JCA_DEPLOY_LOG` point it elsewhere for testing; test in a `git clone` of the repo so the real tag isn't moved.

## Crash logging

Since 2026-12-09 (Jazcash, after the player b1tbyt3s said "bye bye server" and the Nuremberg server segfaulted ~14s
later, leaving only `Received signal 11`: no core, no backtrace, nothing in the logs about what they sent). On every
box, hub and nodes alike, all from this repo (`server/install/jca-crash/`, `server/systemd/`) through
`scripts/deploy-config.sh`. None of it is in the game's hot path.

- **Backtrace and core**: `jca-server/start.sh` (warfork.service's ExecStart) preloads `~/warfork/server/jca-crash/jca-crash.so`
  (`LD_PRELOAD`, through `/usr/bin/env` so steamcmd doesn't get it). The engine catches SIGSEGV/SIGBUS/SIGILL/SIGFPE/
  SIGABRT/SIGTRAP itself (`source/unix/unix_sys.c` `InitSig`: prints `Received signal N`, returns, faults again and
  `_exit(1)`s), so the library installs its own handler and ignores the engine's `sigaction` calls for those signals.
  On a crash it writes `~/warfork/crash/crash-<unix time>-<pid>.txt` (signal, fault address, `rip`, backtrace,
  `/proc/self/maps`) and lets the signal kill the process, so the kernel writes `~/warfork/crash/core`
  (`core_pattern` is `core` on both boxes; `LimitCORE=infinity` in `crash-logging.conf`). systemd restarts it as
  before (`Restart=on-failure`). The binaries and `libs/*.so` have debug info: `addr2line -f -C -e
  ~/warfork/server/wf_server.x86_64 <addr>` names functions (for a `.so`, subtract its start address in the maps).
  For the game module the maps point at `tempmodules_*/libgame_x86_64.so` in the write dir, a temporary copy.
  For a full investigation install gdb (not on either box as of 2026-12-09) and `gdb wf_server.x86_64 core`.
  Rebuild with `scripts/build-crash-shim.sh` and commit the `.so` with the `.c`. Tested 2026-12-09 on a throwaway
  hub server (`kill -SEGV`: report and an 85MB core) and on a program that faults with an engine-style handler.
- **Memory/CPU samples**: `warfork-monitor.service` (`jca-crash/monitor.sh`, nice 19, pure bash, no process per
  sample) appends one line every 10s to `~/warfork/crash/monitor/<day>.log` (14 days kept): RSS, peak RSS, cgroup
  memory, threads, cumulative CPU ticks (100 = one core-second), the box's UDP `RcvbufErrors`. The crashed run had
  peaked at 1000MB (normally ~300MB) and there was no way to tell when.
- **Packets in**: `warfork-pcap.service` runs tcpdump (nice 19, `CPUWeight=10`) on `udp and dst port 44400`, any
  interface, into a ring of 8 x 25MB files `/var/log/warfork-pcap/in.pcap0..7` (root and `tcpdump` only; `-Z root` segfaults Ubuntu's tcpdump 4.99.4; tcpdump's AppArmor profile
  allows `*.pcap[0-9]*` anywhere). Only what clients send, not the server's replies. **It holds rcon commands with
  the rcon password in clear** (files owned by the `tcpdump` user, mode 600): never copy it off the box carelessly, and treat crash folders the same.
- **Snapshot**: `crash-logging.conf` runs `jca-crash/snapshot.sh` as root after every stop (`ExecStopPost=+`). A
  clean stop (`SERVICE_RESULT=success`) does nothing; anything else makes `~/warfork/crash/<date>_<time>/` (mode 700):
  the crash report and core, the packet ring (tcpdump gets SIGUSR2 first to flush its buffer), the last 6h of
  monitor samples, 30 min of the unit's journal, the last 5000 console log lines and `info.txt`. Newest 5 kept.
- New units: after the first deploy, `sudo systemctl enable --now warfork-pcap warfork-monitor` on each box
  (deploy-config only installs unit files). The preload and the snapshot take effect at the next restart of
  `warfork.service`.

## Livestream

**Retired 2026-12-03** (Jazcash: the browser viewer replaced it on jazcash.com/jca/live). `warfork-camera` and `warfork-mediamtx` were stopped and disabled and their units removed from `server/systemd/` (deploy-config deletes them from /etc/systemd/system at the next config deploy). `scripts/camera.sh` and `camera/` are left as they were (`~/warfork/camera`, with the mediamtx binary and the camera's HOMEs, was deleted the same day: download mediamtx v1.22.0 again to bring it back), and the site's player is in its git history, so it can come back, e.g. for restreaming to Twitch/YouTube: restore the two units from git and the site's `JcaStreamPlayer.vue` and `/jca/stream` proxy. The rest of this section describes it as it ran.

Since 2026-12-02 (Jazcash's request): video of the server on jazcash.com, following the highest-rated player still alive. Jazcash watched it working on the passworded test server and `/jca/live-test` on 2026-12-02 before it went to the live server and `/jca/live`. Possibly restreamed to Twitch/YouTube later (a `runOnReady` ffmpeg push in mediamtx.yml, then embed their player).

Running it:
- Two services, both in `server/systemd/` (deploy-config installs them; enable them once with `sudo systemctl enable --now warfork-mediamtx warfork-camera`): `warfork-mediamtx` (the relay) and `warfork-camera` (`scripts/camera.sh --stream jca`, from this checkout, so script/camera/ edits apply at its next restart). Restarting or stopping either never touches the game server or players: `sudo systemctl stop warfork-camera` takes the stream off; the site then shows it offline.
- camera.sh only runs the client while a human is on (live.json shows a non-bot player or spectator; the camera itself isn't in it) and stops it after 5 minutes with nobody (`CAMERA_IDLE_SECS`), so overnight the server is empty and the CPU free. `--always` skips that (tests). It restarts the client and ffmpeg if they die, and on stop TERMs then KILLs everything (ffmpeg can hang in x11grab once Xvfb is gone). Logs: `journalctl -u warfork-camera`, `journalctl -u warfork-mediamtx`.
- Limits: the camera unit has `CPUQuota=250%`, `MemoryMax=1200M`, nice 10; mediamtx `MemoryMax=300M`. Measured with everything running beside the live server: client ~1.1 cores, ffmpeg 0.2-0.5, ~800MB RAM.
- A test stream against another server: `scripts/camera.sh --server 127.0.0.1:<port> --password <pw> --stream jcatest --live-json <that server's jca-live.json> --display 98 --always` (mediamtx already accepts `jcatest`; the site's `?server=test` / `/jca/live-test` were removed when it went live, so add a page again if needed). Different `--display` and `--stream` from the live camera.
- If players report the camera client (named `JCA TV`) misbehaving, or the server lags: `sudo systemctl stop warfork-camera` first, investigate after.

How it works:
- **Camera client**: `scripts/camera.sh` runs the real Linux client (`~/warfork/server/warfork.x86_64`, same build as the server) on an Xvfb virtual screen, with its own HOME (`~/warfork/camera/home-<stream>`) and the settings in `camera/autoexec.cfg`. It connects over loopback as a WarforkTV relay (the `LD_PRELOAD` shim `camera/tvconnect.c`, built by camera.sh into `~/warfork/camera/tvconnect.so`, flips the TV bit in the connect packet), which is the only way past Steam auth without Steam in the live build, so no Steam account is involved. The gametype's `camera.as` recognises it and drives its chasecam (CLAUDE.md, "Livestream camera"). libqfakeclient was considered and can't work: it has no renderer.
- **Rendering**: the VPS has no GPU (Cirrus VGA), so it's Mesa llvmpipe. Measured 2026-12-02 on a bot server: default quality got 11-15 fps at 720p on 2-3 cores; the low-quality autoexec holds 30 fps at 720p on ~1.3 cores (480p ~0.8), client RSS ~600MB. `cl_sleep 1` matters: without it the client busy-waits and uses a full core whatever `cl_maxfps` is.
- **Encoding**: ffmpeg `x11grab` -> x264 veryfast/zerolatency 2.5 Mbit/s, keyframe every second, ~0.2 cores and ~140MB at 720p, pushed as RTMP to mediamtx, with AAC 128k sound.
- **Sound** (since 2026-12-02, after Jazcash noticed the stream was silent): the client's only sound module is OpenAL (`s_module 1`, `libsnd_openal` -> the system libopenal1, OpenAL Soft 1.23), and there's no PulseAudio on the box. camera.sh points OpenAL Soft at its "wave" backend (`ALSOFT_CONF` -> `~/warfork/camera/alsoft-<stream>.conf`, 48kHz 16-bit stereo), which writes the mix in real time into a named pipe (`~/warfork/camera/sound-<stream>.fifo`). `camera/audio-relay.py` reads the pipe, strips the WAV headers and feeds ffmpeg raw 16-bit stereo on stdin, which is ffmpeg's first input. The client and relay+ffmpeg run as a pair (`stream_loop`): when either exits, everything is killed and restarted. The reasoning for each ffmpeg flag is in camera.sh's comment above `setup_sound`; what went wrong on the way: (1) ffmpeg reading the pipe directly got EOF whenever the client restarted its sound system (a latched `s_module` change at startup does that), stalled video behind the dead audio input, and mediamtx dropped the RTMP connection after its 10s read timeout ("i/o timeout"), so the pipe is held open by a second, idle handle (camera.sh's fd 3 then, the relay now); (2) wall-clock timestamps on both inputs were tried to line sound and picture up, and caused (3) and (5); (3) with wall-clock audio, ffmpeg's default constant-frame-rate video sync dropped ~85% of the frames (`-fps_mode:v passthrough` stays). (4) The first live version looked laggy (Jazcash, the same day): every ~0.5s the screen capture stalled ~0.47s and then caught up with a burst of identical frames (~2 real fps). The client itself rendered a smooth 30 fps (a separate x11grab of the same display was fine). Cause: ffmpeg opens its inputs in order, and with x11grab first it started its capture clock, then waited seconds in the wav probe for the client's first sound (client and ffmpeg start together), and the capture never recovered. It didn't show in tests that started the client 15s before ffmpeg. Fix: the audio pipe is ffmpeg's first input (`-map 1:v -map 0:a`). (5) Then the sound cut in and out (~0.4s on, ~2s off; Jazcash). ffmpeg had a seconds-long audio backlog: x11grab's default probe read frames for up to 5s while the client's sound piled up, the pipe then sat full (65536 bytes) for the whole session, and with wall-clock audio timestamps the resampler turned the late reads into padded silence. Fix: no probing on either input (`-probesize 32 -analyzeduration 0`) and back to plain sample-count audio timestamps (no `-copyts`/`-use_wallclock_as_timestamps`/`aresample`); the wave backend is paced by the system clock, so they don't drift. Healthy: the pipe holds 0-25KB (check with FIONREAD on the fifo, opened O_NONBLOCK and closed without reading) and the sound is continuous. (6) The sound was then ~0.35s late in tests (Jazcash heard 0.5-1s on live). Audio timestamps count from the client's first sample, video from ffmpeg's first frame, and everything the client played while ffmpeg was starting up became a permanent delay. The relay fixes it by dropping sound ffmpeg isn't reading (non-blocking writes through a one-page pipe while ffmpeg starts, grown to 64KB after 5s of steady reading), so ffmpeg's first sample is "now". It also always reads, so the client never blocks. Measured after: sound within a frame of the picture. How to measure: on a test server with music stopped, bind a key in the test client's autoexec to `music sounds/misc/timer_ploink.wav; toggleconsole` (`play` is compiled out of release builds), press it with xdotool every few seconds, record from mediamtx, and compare audio onsets (astats RMS per 5ms) with the first frame of each console change (`select='gt(scene,0.01)'`). The relay logs `audio-relay: dropped ...` to the camera's journal when ffmpeg stalls after startup. While testing, 41 one-frame video hitches in 15s on live turned out to be load from leftover test processes: an A/B with and without the relay under the same load gave none for either. The x11grab `-thread_queue_size 64` was added while hunting it and didn't help on its own, but is harmless. To check the stream for this: record 15s back (`ffmpeg -i rtmp://127.0.0.1:1935/jca -t 15 -c copy x.flv`) and look at video packet gaps (`ffprobe -select_streams v -show_entries packet=pts_time`; good is no gap over 50ms) and unique frames (`-vf mpdecimate`). `cg_showFPS` doesn't draw anything with the camera's HUD. Because ffmpeg never sees EOF on the pipe it won't exit on TERM while blocked reading it, so stopping always ends with a KILL; a test run under `timeout` (which TERMs the whole process group, so the loop dies before camera.sh lists its children) leaves an orphaned ffmpeg, while systemd's stop cleans up the whole cgroup. Loudness on live with players: about -19 dB mean. The site's player plays with sound by default and keeps each viewer's mute/volume in a cookie (falling back to muted until the first click when the browser blocks sound; ~/jazcash.com .claude/CLAUDE.md "Livestream"). Voice chats (vsay) are muted on the camera (`cg_volume_voicechats 0`, Jazcash 2026-12-02).
- **Chat stays on screen longer** (since 2026-12-02, Jazcash): the client hides each chat line after a hard-coded 3s (cgame `GAMECHAT_NOTIFY_TIME`) unless chat is open (`con_messageMode`, the cvar the client sets while typing), when it shows the recent history. camera.sh's `chat_holder` tails the server's `wfconsole.log` and, on a chat line the camera can see (public `<name>^2: ...`, vsays included, and `^3[SPEC]`; not `[TEAM]`), presses F11 with xdotool, bound in autoexec.cfg to `set con_messageMode 1`, then F12 (`0`) after `CHAT_HOLD_SECS` (10) without chat. It needs `logconsole_flush 1` on the server (server.cfg), or the log is written in batches. The client's own log can't be used: cgame prints chat with `Con_PrintSilent`, which skips the log file. Chat mode makes the stock HUD draw a black box and a typing bubble, so the camera uses its own HUD (`cg_specHUD jcatv`): `camera/huds/jcatv.hud` is the stock `huds/default.hud` from data0_21.pk3 with `include chat` swapped for `inc/jcatv_chat.hud` (the stock chat block, transparent and without the bubble). camera.sh copies `camera/huds/` into the camera's HOME; loose files load fine on a pure server (they're searched after pure paks). Tested on the stream test server: a chat line stayed up 9s+, gone at 15s, no box. rcon `say` isn't written to the server log, so to test, `say` (for the text on screen) and append a `^7Name^2: text` line to the test server's log.
- **Frozen client** (2026-12-02, ~20:20-20:41 UTC, 12 players on, cwM3): the server logged a plain `JCA TV disconnected` mid-round (no kick, vote or timeout, so the client disconnected itself, probably an internal error), and the client then sat on its last frame: the window stopped redrawing (even the console wouldn't open), its main thread idled in `cl_sleep`, it never reconnected, and ffmpeg kept streaming the still frame. live.json said `camera: false`, so the site showed offline. Killing the client process fixed it (`stream_loop` restarts client and ffmpeg). Cause unknown: the client logged nothing then. Since then the client logs its console to `<camera HOME>/.local/share/warfork-2.1/basewf/jcatv-console.log` (overwritten at each client start, so copy it before restarting), and camera.sh's `camera_watchdog` kills the client when live.json is fresh but has said `camera: false` for `CAMERA_LOST_SECS` (90). There's no gdb on the box for stack traces.
- **Map changes**: the camera reconnects on every map change, so live.json's `camera` is false for a few seconds while ffmpeg keeps streaming the loading screen. The site's player waits 30s of `camera: false` before it shows "offline"; it used to stop and restart the video at every map change (Jazcash noticed the stream "dying for a second").
- **mediamtx** (`~/warfork/camera/mediamtx`, v1.22.0 static binary from GitHub, sha256 checked against the release digest; config `camera/mediamtx.yml`, used in place): RTMP in on 127.0.0.1:1935, low-latency HLS out on 127.0.0.1:8897 (not 8888, which Caddy uses for `/spotify/*`) (`/jca/index.m3u8`, `/jcatest/index.m3u8`). Every other protocol is off; MoQ listens publicly by default in this version, so it's disabled explicitly. jazcash.com proxies the HLS (see its CLAUDE.md).
- Everything in camera.sh runs at nice 10 so the game server wins the CPU.

Gotchas found while prototyping:
- A `vid_mode` line in the client's autoexec forces a restart into 640x360. Use `vid_width`/`vid_height` only.
- A window as big as the whole Xvfb screen fails to open and the client silently falls back to 640x360, so the screen is 1920x1080 and ffmpeg captures the window's region at 0,0.
- When the server's `fs_game` isn't basewf (compile-check-style servers use `jcatest`), the client switches game dir on connect and loads `<fs_game>/config.cfg`, so settings must be in that dir too (camera.sh writes autoexec.cfg into every game dir in the camera's HOME).
- The client opens its in-game menu after every map load for spectators and the server can't close it; camera.sh presses Escape once per `cameraJoined` change in live.json. Only a change counts: Escape is a toggle, and pressing it for the value left over from before a restart (while the client was still loading) left the menu open on the stream (2026-12-02).
- `pkill -f warfork` (or `ps | grep 'Xvfb :98'`) matches your own shell's command line; use `pkill -x warfork.x86_64` / `ps -C Xvfb`. And never `pkill -x Xvfb` while the live camera runs: on 2026-12-02 that took the live stream down (its Xvfb is `:99`, tests use `--display 98`).
- A throwaway bot server crashed with `G_Spawn: no free edicts` after a map change; use `g_scorelimit 0 g_timelimit 0` for long bot tests.

## Browser viewer

Since 2026-12-03, jazcash.com/jca/live shows the live scoreboard with the Warfork client itself running in
the browser (WebAssembly build of warfork-qfusion's `wasm-client` branch, built here) in place of the stream: an iframe of `/jca/webclient/?embed=1` (the site's `components/JcaWebClient.vue`).
It was tried out at /jca/live-test (now a redirect) and replaced the livestream the same day. Nothing of it is in this repo; it lives in `~/warfork-web`:

- Relays, one per JCA server, on the hub (since 2026-12-08; before that a single `warfork-webrelay.service` watching
  127.0.0.1:44400, `PartOf=warfork.service`): the template `warfork-webrelay@<id>.service` (source
  `~/jazcash-server/systemd/warfork-webrelay@.service`) runs `~/warfork-web/relay/wftv_server.x86_64` (WarforkTV relay)
  through `~/jazcash-server/scripts/relay-run.sh`, with `RELAY_UPSTREAM` (the server's `addr`) and `RELAY_PORT` (its
  `tvPort`: london 44491, nbg 44492, the next one 44493...) from `/etc/jca-relay/<id>.env`, and HOME
  `~/warfork-web/tvhome-<id>` (its `tvserver_autoexec.cfg` overrides the install's). `~/jazcash-server/scripts/relays.sh`
  writes all of that from `~/jca-data/servers.json`, enables each relay and gives the bridge (`warfork-webbridge`) an
  `--allow` for every relay port (drop-in `warfork-webbridge.service.d/relays.conf`); re-run it after adding a server or
  changing an `addr`. Each listens on 127.0.0.1 and ::1 only, `tv_public 0`, and joins its game as "JCA TV" (`tv_name`).
  `+set tv_maxmvclients 64` in the unit (the default 4 can only be raised at startup): past that many, browser viewers
  get the relay's single view and can't pick players. It takes one of the game's `sv_maxmvclients` (4) slots, like the
  camera. The gametype leaves it out of human counts through `isBroadcaster` (camera.as: any `client.tv`, since a
  remote server's relay connects from the hub's address); `rcon.py who` counts it under relay(s)/camera.
  A relay reconnects by itself after map changes and timeouts, but when the server says "Server quit" (a
  `systemctl stop/restart warfork`) it drops its upstream for good and keeps running with nothing behind it: browsers
  hang on "Loading the map..." (2026-12-04: dead from a 15:48 UTC restart until Jazcash noticed at 17:40). A remote
  server's restart can't restart a unit here, so `relay-run.sh` reads the relay's output and, on
  `Disconnected: Server disconnected`, kills it and exits 1; `Restart=always` starts a fresh one, which retries every 3s
  until the server is back. The relay is run under `stdbuf -oL`: into a pipe its output was block-buffered, so that line
  never arrived (2026-12-08, Nuremberg's first restart left its relay dead).
  Ports 44400-44499 are reserved (`net.ipv4.ip_local_reserved_ports`, `~/jazcash-server/sysctl/60-warfork-ports.conf`)
  so nothing gets them as a random local port: on 2026-12-08 the site's own UDP socket was given 44492 and the
  Nuremberg relay could only bind ::1, so the bridge's 127.0.0.1:44492 reached the site. Check a relay:
  `sudo ss -uanp | grep 4449` shows each port held by `wftv_server` on 127.0.0.1 and ::1, `journalctl -u
  warfork-webrelay@<id>` shows `<addr>: Connected`, and `scripts/rcon.py [--server <id>] who` counts a relay.
- Delay (2026-12-03, Jazcash: "as little delay as possible", in step with the page scoreboard): the stock relay
  holds everything back 30s (`RELAY_GLOBAL_DELAY` in a public build) with a 3s floor, so the relay is our own
  build of the live server's source (2.15, commit 82128e31, worktree `~/warfork-web/relay-src` on branch
  `relay-2.15` of the client checkout) with the floor removed and connect's delay argument taking fractions;
  the unit connects with delay `0`. Build: `~/warfork-web/relay-src/build-relay.sh` (gcc, the relay's own file
  list; the 2.15 CMake setup needs desktop libraries the relay doesn't), copy `build/wftv_server.x86_64` to
  `~/warfork-web/relay/`, restart the unit. A relay built from the client's newer tree is refused by the server
  (different protocol). The view now runs about 0.1s behind the game (the relay and the client each buffer one
  50ms frame). The page scoreboard keeps step: live.as writes the snapshot as it changes, up to 10 times a
  second, and the site pushes each one (`/api/jca/live-stream`, server-sent events) 50ms after it lands.
- Source and build: `~/warfork-web/src`, a sparse checkout of warfork-qfusion on the local branch
  `wasm-client` (since 2026-12-03 its only home besides Jazcash's PC: it has no remote it can push to, so commit
  there and keep it). `~/warfork-web/web` and `~/warfork-web/assets` link into it. `web/deploy.sh` builds the
  client (`web/build.sh`: emsdk 7.0.1 in `~/emsdk`, CMake and Ninja in `~/tools`, 2 jobs at `nice 19` beside
  the game server; output and logs in `src/build-web`), packs the boot data (`web/stage.sh --no-bundles`) and
  installs it (`web/install.sh`: each file and its .gz into place by rename, index.html last, so a page that
  loads mid-install never caches a half-written file). It leaves `site.js` and `assets/` alone. Only the
  browser client is built from this tree; the game server is the stock install.
- `warfork-webbridge.service`: `~/warfork-web/web/ws-bridge.mjs` (WebSocket <-> UDP) on 127.0.0.1:27961,
  allowed to reach only the relay. Caddy sends `/jca/webclient/ws` to it.
- Static files in `/var/www/jca-webclient` (= `~/warfork-web/www`; Caddy `handle_path /jca/webclient/*`, /etc/caddy/Caddyfile):
  the client (`web/deploy.sh`), `site.js` (this server's bridge/relay settings) and `assets/`: per-map bundles
  built by `cd ~/warfork-web/src && nice python3 web/bundles.py /var/www/jca-webclient --pk3-dir
  ~/warfork/server/basewf --always "jca_*.pk3" all` from the server's paks plus the base data in `src/assets`
  (caches in `src/build-web`). Re-run it after adding map paks.
- The browser client connects as a WarforkTV client (`cl_tvconnect`, connect type bit 1) and asks for multiview
  (`web/autoexec.cfg`), so it gets every player's view and picks one locally. Until 2026-12-03 it did neither and
  only ever saw the relay's own view.
- Render size (2026-12-04, Jazcash wanted fullscreen sharp): the engine can't change its render size while
  running (a mode change in `GLimp_SetMode` destroys the GL context, and cgame/UI only take the size at init), so
  fullscreen, resizing and rotating never re-render at a new size; the canvas (`object-fit: contain`) scales it.
  So the embedded page renders from the start at the largest 16:9 that fits the screen in device pixels (dpr
  capped at 2, width at 2560, 1280 on phones/tablets), which is what fullscreen shows, and phones use the
  landscape size even when held upright (before this a phone held upright rendered 390x219). The browser build
  skips the engine's clamp of vid_width/vid_height to SDL's only display mode, the screen in CSS pixels
  (`#ifndef __EMSCRIPTEN__` in `client/cl_vid.c`, commit c32e9c79 in `~/warfork-web/src`). A real live resize
  would need the renderer to resize the canvas and its screen-sized framebuffers in place and cgame/UI to take a
  new size. The previous client files are in `~/warfork-web/backup-client-20261204-2035` (copy them back into
  /var/www/jca-webclient, with fresh .gz copies, to roll back). The site's fullscreen button
  (`JcaWebClient.vue`) toggles, locks Android to landscape, and on iPhones (no element fullscreen) fills the window.
- Viewer controls since 2026-12-25 (Jazcash), replacing the click-to-focus, mouse wheel and Free cam parts below: clicks
  never give the view the keyboard (the site's iframe is `pointer-events-none`), only fullscreen does; free cam is gone
  from the site and index.html (the cgame's `freecam` command is still there); `{ type: 'scores', on }` holds the
  scoreboard; the hotkeys hint shows in fullscreen on desktops only. "Third person" on opening the live view, sometimes
  for good, was the relay's own slot: a new viewer starts on playerNum 0, usually "JCA TV", which is chasing a player, so
  the view sat inside that player's head with their model drawn. It stayed there when the visitor clicked the view before
  the first `follow` applied, or when nobody was followed. cgame now only ever shows a player's own view
  (`CG_IsPlayersOwnView`, cg_ents.cpp: not PM_SPECTATOR or PM_CHASECAM; the relay slot's POVnum is rewritten to itself, so
  only pm_type tells), and shows the chased player's instead. Previous client files: `~/warfork-web/backup-client-20261225-controls`.
- Viewer controls (2026-12-03): clicking into the view lets the visitor step through players with the mouse wheel
  (the page stops steering it until they click outside); scoreboard eyes (red: on screen) switch to a living player
  until they die, by live.json players[].num; a "Free cam" button flies the cgame's demo free fly camera around
  (`freecam`; WASD, Space/C, Shift; a click captures the mouse to look around).
  Since 2026-12-06 (Jazcash) the browser build never uses the cgame's third-person chase camera
  (`chaseCam.mode` forced to `CAM_INEYES` in `CG_SetupViewDef`, `CG_SwitchChaseCamMode` a no-op, both
  `#ifdef __EMSCRIPTEN__` in `source/cgame/cg_view.cpp`, commit 92375d6e in `~/warfork-web/src`): it showed up now
  and then and was rarely wanted. Free cam is the page's button. Deployed the same day; the cgame is a side module
  inside `warfork-data.data`, so that's the file that changes. Previous client files: `~/warfork-web/backup-client-20261206-chasecam`.
  Jazcash still saw about a second of third person on first load: that was the view before the page's follow took
  effect. The site's first `follow` reaches the client before the cgame is loaded (so `chaseplayer` is dropped)
  and JcaWebClient.vue only resends it every 2s; until then the client shows the relay's own spectator view or the
  cgame's fallback player. index.html (commit after 92375d6e) now keeps the last follow (`followNum`), re-runs
  `chaseplayer` whenever the cgame reports a different POV (`viewShown`, from `wfPov`), and live keeps the loading
  overlay up until the followed player is on screen (`revealView`, `VIEW_WAIT_MS` 3s at most). Installed 2026-12-06; previous index.html in `~/warfork-web/backup-client-20261206-follow`.
- The page steers the embedded client with postMessage: it follows live.json `follow` (the camera director's
  pick, camera.as) first person through the client's `chaseplayer <playerNum>` command (a TV viewer has every
  player's view and picks locally), sets the volume (10% default, cookie `jcaClientAudio`) and gets told
  when the game is on screen for its LIVE badge (viewer count: `/api/jca/stream-viewers` kind "client").
  The client ignores mouse and keys when embedded (`unbindall`): clicks would switch camera modes.
  Since 2026-12-04 (Jazcash) \` opens the console there: index.html's key filter lets \` through always, and
  every key while the console is open (the engine export `WF_ConsoleOpen` in `sdl/sdl_sys.c` says when), so
  Esc closes it. The client's settings are `web/autoexec.cfg` in `~/warfork-web/src` (packed into the boot data by
  stage.sh): team colours relative to the followed player, sharper textures, shadows, no vsays, and since
  2026-12-04 no team locations list (`cg_showTeamLocations 0`, Jazcash). Text typed without a command is `say`, which the relay only passes to its other viewers
  (`TV_Cmd_Say_f`), never into the game.
  Hotkeys (2026-12-04 in fullscreen only; since 2026-12-05 always, Jazcash): index.html binds Tab `+scores` and
  Enter, KP_Enter, T and Y to `messagemode` from engine start (`applyBinds`) and always lets those keys through its
  filter, so they work whenever the view has the keyboard: after a click into it, or on going fullscreen (the site
  posts `{ type: 'fullscreen', on }` and focuses the view; the message now only shows the hint). Enter in fullscreen
  was confirmed working by Jazcash on 2026-12-05; the 2026-12-04 version did nothing outside fullscreen, which is
  what made it look broken. Client files before the 2026-12-05 change: `~/warfork-web/backup-client-20261205-hotkeys`
  (index.html only; install a new index.html and its .gz by rename, as web/install.sh does, no rebuild needed).
  Viewer chat never showed up at first (2026-12-05): the stock relay sends a multiview client
  (`cmd multiview 1`, which the browser view uses) only the upstream server's game commands
  (`SNAP_RelayMultiPOVCommands` in `qcommon/snap_write.c`), never the relay's own commands for that client,
  so `tvch` (viewer chat, `TV_Downstream_Msg`) and `pr` were dropped. Our relay build now also writes those
  (`SNAP_WriteClientGameCommands`, target byte 0 = every POV), commits in `~/warfork-web/relay-src`. Only the ones
  flagged `relayLocal` (set by `TV_Downstream_Msg`): the client's list also holds a copy of every upstream command
  (`TV_Module_GameCmd`, for non-multiview viewers), and sending all of it printed game chat twice (first attempt,
  fixed the same day).
  Previous binary: `~/warfork-web/relay/wftv_server.x86_64.bak-20261205`. The running binary can't be
  overwritten in place ("Text file busy"): copy to a .new name and `mv` it over, then restart the unit
  (browser viewers reconnect by themselves; the game only sees "JCA TV" rejoin).
  Viewer names (2026-12-05, Jazcash): a visitor signed in on the site gets their latest alias (or Steam name) as
  the view's `name` (the site posts `{ type: 'name', name }`, index.html strips it to printable ASCII without
  `" \ ;` and runs `name "<x>"`); the relay's `TV_Downstream_FixName` still applies (uniqueness, length).
  Otherwise the engine's random name (`CL_RandomName`, no Steam in the browser) stays.
  Free cam's tab "closing itself" (2026-12-05): free cam bound Left Ctrl to `+movedown`, so flying down while moving
  forward was Ctrl+W, which Chrome always handles itself (closes the tab; pages can't block it). Measured first, with
  Claude in Chrome on Jazcash's browser: memory stayed at 256MB and 240fps even flying outside the map, so it wasn't
  memory or GPU. The bind is gone (C and Space only). Never bind Ctrl (or other browser-shortcut modifiers) in the
  browser view. When measuring the view from devtools or Claude in Chrome, read `wasmMemory.buffer.byteLength`, never
  `Module.HEAPU8`: it isn't exported, and the getter calls `abort()`, which kills the engine. That chat is viewer-only (the relay's `TV_Cmd_Say_f`, anonymous, the relay's flood limit is
  the only moderation; Jazcash chose this knowing it never reaches the game). T/Y are plain `say` too: a viewer has
  no team, and the relay would print an unknown `say_team` literally. `WF_ConsoleOpen` returns 1 for the chat line
  (`key_message`) as well as the console, so every key (Esc included) reaches the engine while typing. Client
  files before this change: `~/warfork-web/backup-client-20261204-hotkeys`.
- Replays (2026-12-05, Jazcash): `?embed=1&demourl=/jca/demos/<game id>.wfdz22` plays a game's demo instead of
  connecting (jazcash.com/jca/watch/<game>, website docs "Watch page"). index.html fetches the file (only `/jca/demos/`
  paths are accepted) while the engine loads, holding the engine's start with a run dependency (`Module.preRun`), writes
  it to `/basewf/demos/jca_replay.wfdz22` and starts with `+demo jca_replay`; map bundles then come on demand as for the
  live view (cl_web.c's precache wait). It posts `{ type: 'wf-demo', playing, paused, time, duration }` every 250ms
  (`WF_GetDemoState`; time = ms since the demo's first frame) and takes `{ type: 'demo', cmd, value }`: pause/play
  (`demopause` toggles, so it tracks the state), jump/seek (`demojump`; the engine only jumps while playing, so these
  unpause first), speed (`timescale`), restart. Space and the arrow keys do pause and ±5s inside the view too. No chat
  binds in a replay. No engine rebuild was needed: demo playback and the demo state export were already in the build.
  Previous index.html: `~/warfork-web/backup-client-20261205-replays`.
- Alive-count icons in the HUD (2026-12-05, Jazcash noticed the enemy side missing): the client is built from newer
  source, which inserted `CS_MOVEMENT` at configstring 32, so it moves every configstring from a 2.15 stream up by one
  (`CL_ParseConfigstringCommand`, `cl_legacyConfigstrings`). The gametype's `STAT_MESSAGE_ALPHA/BETA` hold configstring
  *indices* (CS_GENERAL, the alive counts the HUD draws with `drawStringRepeatConfigString`), which weren't moved: the
  alpha count read an empty slot and the beta side showed the alpha count. cgame now adds 1 to `STAT_MESSAGE_*` values
  >= CS_MOVEMENT on its own copies of each snapshot (`CG_RemapLegacyStats`, cg_ents.cpp; never on the client's, which
  is the next delta's base), told by the cvar `cl_legacyConfigstrings` (cgame looks it up with no flags: `Cvar_Get`
  with CVAR_READONLY resets an existing cvar to the default, which hid the flag in the first try). Any other stat or
  value that carries a configstring index from a 2.15 server needs the same. Previous client files:
  `~/warfork-web/backup-client-20261205-hudcs`.
- JazHUD (2026-12-17, Jazcash): the browser view uses JazHUD for players and spectators (`cg_clientHUD` and
  `cg_specHUD jazhud_web` in `web/autoexec.cfg`). `web/stage.sh` unpacks the newest `jca_jazhud_v*.pk3` from
  `~/warfork/server/basewf` into the boot data, with `huds/jazhud.hud` renamed `jazhud_web.hud` and its
  `MESSAGE_OTHER` check changed from 3751 to 3752: the remap above moves the JCA flag up one in this cgame. The
  remap must stay, because 3751 in this build's numbering is the replay marks configstring (`CS_GENERAL + 6`),
  which the stock team message would draw. Stage fails if the HUD's check changes. After a new JazHUD version, re-run
  `web/stage.sh --no-bundles && web/install.sh` (no engine rebuild). Previous client files:
  `~/warfork-web/backup-client-20261217-jazhud`.
- Every web client reaches the relay from one address (the bridge), so the relay tells them apart by qport.
  The browser build picks it at random (net_chan.c); with the engine's clock-based value they were all 0 and a
  second viewer took over the first one's connection (the page hung on "Connecting to the server").
- Remove: disable and delete both units, restore the Caddyfile backup from 2026-12-03, delete
  /var/www/jca-webclient, ~/warfork-web, ~/emsdk and ~/tools, and give the site's live page something else to show.
  g++ was installed with apt for the relay build (2026-12-03).
