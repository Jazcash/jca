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
| Files jazcash.com writes for the game | `<write dir>/stats/jca-announce.txt`, `<write dir>/stats/jca-countries.txt` |
| Map titles for BSPs without one | `<write dir>/maps/<name>.txt`, from `server/home/basewf/maps/` |
| systemd unit and drop-ins | `/etc/systemd/system/warfork.service{,.d/memory.conf,.d/no-stock-maps.conf}`, from `server/systemd/` |
| Stock map pak, taken off the server | `~/warfork/removed-paks/data1_21pure.pk3` (see [Maps](#maps)) |
| Deploy history | `~/warfork/jca-deploys.log` (config deploys are the `config` lines), the `deployed` (gametype) and `deployed-config` git tags |
| Engine source | `~/warfork/engine-src` (don't clone it again, never into `/tmp`) |
| steamcmd | `~/warfork/steamcmd` |

Ports: game UDP 44400 (IPv4 and IPv6), HTTP downloads `sv_http_port` 44444/tcp. Throwaway test servers use 44490.

## The service

systemd unit `warfork.service` (`systemctl cat warfork`): runs as `ubuntu` in `~/warfork/server`, `ExecStartPre` updates the game through steamcmd (so every start can pull an engine update), `ExecStart=wf_server.x86_64 +exec server.cfg`, `Restart=on-failure`.

- Status: `systemctl status warfork`, `journalctl -u warfork -n 100`.
- Restart: `sudo systemctl restart warfork`. **Run `scripts/rcon.py who` first** and only go ahead if it exits 0 (empty, or only Jazcash) or Jazcash has explicitly OK'd this restart. A restart takes a while (steamcmd update first), and players have to reconnect.
- A restart is only needed for: `sv_pps`, `sv_maxclients`, engine updates, new paks (don't use `maplist rebuild` for those, see [Maps](#maps)), or a hung server. Gametype deploys don't need one.
- Snapshot rate: `sv_pps` can only be set on the command line, i.e. in ExecStart (`+set sv_pps ...`). It's unset, so the engine default of 20 applies (40 was tried and reverted while checking whether it hurt players' connections).
- Memory: the VPS (OVH "VPS Le-4": 4 vCPU, 3.8GB RAM usable, 80GB disk, 1Gbit/s; upgraded on 2026-11-28 from Le-2: 2 vCPU, 1.9GB, 40GB, 500Mbit/s, partly because of the swapping below) also builds jazcash.com and runs the Claude Code sessions. The upgrade was a reboot with the IP, data and services unchanged; cloud-init grew the root partition to the new disk by itself at boot. A drop-in `/etc/systemd/system/warfork.service.d/memory.conf` gives the server `MemoryLow=350M`, `MemorySwapMax=0` and `OOMScoreAdjust=-900` (plus `MemoryLow=350M` on `system.slice` via `systemctl set-property`, needed for the protection to apply), so other processes get swapped or OOM-killed first. `MemoryLow` alone didn't stop it being swapped: on 2026-11-28 over half the server was in swap (the kernel breaches `MemoryLow` when nothing else is reclaimable, see `memory.events` `low` in `/sys/fs/cgroup/system.slice/warfork.service/`), giving ~1 major page fault/s and 196k UDP `RcvbufErrors` in `/proc/net/snmp` (packets dropped while the server stalled), which players felt as lag. Hence `MemorySwapMax=0`. Check `grep VmSwap /proc/$(pgrep -f 'wf_server.*server.cfg')/status` is 0 and the UDP `RcvbufErrors` counter if lag is reported again. Its peak is ~300MB. Idle Claude Code sessions use 75-270MB each; archive them before heavy work.

## Who's online

`scripts/rcon.py who` runs rcon `status` and prints each connected human (name, steam_id, ping or CNCT while connecting) and the bot count. Exit codes: 0 restart OK (empty, or only Jazcash, steam_id `76561197998402796`), 1 other people connected, 2 no answer. `stats/jca-live.json` (`t` is a Unix timestamp; older than 15s means the gametype isn't running) and jazcash.com/jca/live show the same from the gametype's side, but miss clients that are still connecting, so use `who` for restart decisions.

## rcon

`scripts/rcon.py <command ...>` sends any console command to 127.0.0.1:44400 and prints the reply. It reads `rcon_password` from server-secrets.cfg itself (falling back to server.cfg): never print, log or commit the password. Most cvars can be changed live this way, e.g. `scripts/rcon.py g_jca_autobalance 25`. A cvar set over rcon lasts until the next restart (or until jca.cfg sets it again at the next gametype load), so also put lasting changes in the right config file.

Useful commands: `status`, `serverinfo`, `map <name>` (changes map now: interrupts players, same rule as a restart), `maplist rebuild` (rescans paks and map titles; fine for new `maps/*.txt` titles, but it hung the live server when 76 new paks were on disk, see [Maps](#maps)), `maplist <pattern>` (lists matching maps in the engine's map list, with titles), `kick <num>`, `cvarlist g_jca`.

## Config files

All of them are in git under `server/` and deployed with `scripts/deploy-config.sh` (see [Deploying config](#deploying-config)). Edit the repo copy, never the live file, and don't make `.bak` copies any more: git is the history. (The old `.bak*` files next to the live configs predate this and contain the rcon password; leave them or delete them, never commit them.)

- **server.cfg** (`~/warfork/server/basewf/`, repo `server/install/basewf/server.cfg`): runs once at startup. Sets `g_gametype "jca"`, hostname (overwritten by the gametype, see below), Steam auth, ports, `sv_http`, `sv_maxclients 256` (engine maximum; restart to change), the map list and votes, and runs `exec server-secrets.cfg`.
  - Secrets: `rcon_password` and `password` (join password, empty) are only in `~/warfork/server/basewf/server-secrets.cfg` (mode 600, gitignored; template in `server/install/basewf/server-secrets.cfg.example`). `exec` finds it through the engine's search paths. The HTTP server (`sv_http`) only serves paks and demos, so it can't leak it. To change the rcon password, edit that file on the server, run `scripts/rcon.py exec server-secrets.cfg` (applies it live), and nothing else needs to change. deploy-config.sh refuses a commit whose `server/` sets either, and refuses to run if the secrets file is missing.
  - Votes: gametype, `numbots` and `maxteamplayers` votes are off (a `numbots 99` + `maxteamplayers 50` + `rebalance` spam hung the engine in `SNAP_WriteFrameSnapToClient`), `g_votable_gametypes` is just `jca`. Map votes are on but limited by `g_enforce_map_pool 1` to `g_map_pool`.
  - Maps: configured once, as `g_maplist` (with `g_maprotation`). The gametype copies `g_maplist` into `g_map_pool` at load and whenever it changes ([map-pool.as](../../gametypes/jca/map-pool.as)), so never set `g_map_pool` anywhere. Since 2026-11-28 `g_enforce_map_pool` is 0 (Jazcash: let players callvote any map), so the pool is unused and `callvote map` takes any installed map, including the extra maps in texture paks (quake3.pk3's q3dm/q3ctf maps, every scale in the scaled_map paks); `servermaplist` then lists every titled installed map. Set it back to 1 to limit votes to the rotation. `servermaplist` hides pool maps without a title and some BSPs have none, so add `<write dir>/maps/<name>.txt` (first token is the title) for those and run `maplist rebuild`.
  - Hostname: the gametype keeps `sv_hostname` equal to `g_jca_hostname` (default `JCA London`) plus ` - Vamp` while vamp is on, so change the name in `g_jca_hostname`, not `sv_hostname` ([server-title.as](../../gametypes/jca/server-title.as)).
- **jca.cfg** (`<write dir>/configs/server/gametypes/`, repo `server/home/basewf/configs/server/gametypes/jca.cfg`): runs every time the gametype loads (every map). Sets `g_inactivity_maxtime 30`, `g_antilag_maxtimedelta 250`, `g_vote_cooldowntime 30` (engine default 5; the `g_callvote_*` names don't exist), `g_teams_maxplayers 8`, `g_jca_autoteam`, `g_jca_maxping` (0 = off). `g_jca_autobalance` isn't in it, so its script default applies. Plain cvars that must survive map loads (`g_jca_vamp`, `g_jca_hof_seq`, `g_jca_hostname`) must stay out of it. If jca.cfg doesn't exist, `GT_InitGametype` writes a default one.

## Deploying the gametype

`scripts/deploy.sh [--dry-run] [--force] [<commit>]` (default HEAD). Ask Jazcash before running it: it changes the live server, though it doesn't interrupt anyone.

- It copies the commit's `gametypes/jca*` files (never the working tree, so commit first) to the server, plus `assets/*.pk3` into `~/warfork/server/basewf` (never deleting any). It moves the `deployed` tag and appends to `~/warfork/jca-deploys.log`.
- It takes effect at the next map load: the server recompiles the gametype on every `SpawnServer`. The current game carries on. Forcing it sooner with rcon `map` interrupts players (same rule as a restart).
- Rolling back is `scripts/deploy.sh <older-commit>`. Don't hand-copy files or make backup folders.
- If the live copy differs from the `deployed` tag (someone edited the server directly) it stops. Commit those changes into the repo, then rerun with `--force`.
- A pak the server hasn't seen before only loads after `scripts/rcon.py maplist rebuild` (`FS_Rescan`) or a restart; the script says when. With many new paks prefer a restart when the server is empty: `maplist rebuild` with 76 new paks on disk hung the live server (see [Maps](#maps)).
- After the next map change, check the log for compile errors: `grep -n -A5 -i "error\|warning" ~/.local/share/warfork-2.1/basewf/wfconsole.log | tail -40`. If the gametype fails to compile the server falls back and players notice, so roll back straight away.

## Compile-check

There's no compiler outside the game. Before deploying, run `scripts/compile-check.sh` (working tree) or `scripts/compile-check.sh <commit>`, outside the sandbox. It starts a private server with its own HOME on port 44490 for ~20s, prints the script compiler's output (`ERROR: jca/<file>.as <line>:<col>: ...` on failure, `Gametype 'Jaz's Clan Arena' initialized` on success) and exits 1 if the build failed. It only proves the scripts compile; behaviour still needs reasoning or a test with a client.

The live server owns 44400 and 44444, so never use those. For changes to how paks are delivered to clients (pure list, HTTP downloads), also test end to end with a real client on a throwaway server before going live: the flags pak locked everyone out once (see the flags notes in [../CLAUDE.md](../CLAUDE.md)). The same goes for `jca_mapvote_v<N>.pk3` (map vote page), delivered the same way.

A joinable test server for Jazcash (done for the map vote, 2026-11-26): its own HOME (`~/jca-mapvote-test`, with `.steam` symlinked to `~/.steam` so Steam auth works) whose `.local/share/warfork-2.1/basewf` holds `git archive HEAD` of the gametype, the new pak, a copy of jca.cfg with test tweaks (`g_scorelimit 1`, so one round ends the game, and `g_numbots 1`; Jazcash's choice) and a `test.cfg` (port 44490, `sv_http_port` 44491, `sv_public 0`, join `password` always `fish` (Jazcash's choice, so he doesn't need a new one each time), random `rcon_password`, mode 600). Run `HOME=<dir> ./wf_server.x86_64 +exec test.cfg +map wfca1` from `~/warfork/server` under `timeout`. ufw only allows the live ports, so open `44490/udp` and `44491/tcp` with `sudo ufw allow ... comment '... (temp)'` and delete those rules (`sudo ufw delete allow 44490/udp`, same for 44491/tcp) and the directory when done. A plain curl of the HTTP port gets an empty reply, live too: it only serves connected clients.

A test server that needs a different set of install paks (done for removing the stock maps, 2026-11-27): the install dir's `basewf` is shared with the live server, so build a separate one (`~/jca-nodata1-test/install`) of hard links to `~/warfork/server`'s files and `basewf` files (symlinks for `libs`, `steamapps`), leaving out the paks under test and `server.cfg`/`server-secrets.cfg`, put `test.cfg` in its `basewf`, and run `./wf_server.x86_64` from there. To stop it, kill the `wf_server.x86_64` process itself (check `/proc/<pid>/cwd` is the test dir): killing its `timeout` parent leaves it running.

Bot tests (done for the countdown spawn fix, 2026-11-28): a throwaway server like compile-check's (own HOME, `fs_game jcatest`, a free 4449x port) with `+set g_numbots 16 +set sv_maxclients 20 +set g_warmup_timelimit 1` plays 8v8 with bots and needs no client. Bots only spawn when the map has a navigation file (`AI: Can't spawn bots without a valid navigation file`, `bot_spawn.cpp`), and most custom maps have none. The loader only checks the file's version, not which map it's for, so copying a stock one (`navigation/wfca1.nav` from `data0_21.pk3`) to `<test write dir>/navigation/<map>.nav` makes bots spawn on any map. They wander badly and rarely finish rounds, so for spawn tests also patch the test copy to end each round a few seconds after "Fight!" and `G_Print` probes (e.g. telefrags in the `kill` score event, dead players at `roundStarted`). Result on campgrounds, 13 rounds each: before the fix 70 countdown telefrags and 63 players dead at "Fight!", after it 8 telefrags (all respawned) and 0 dead. Run one bot server at a time: two at once on the old 2GB VPS was followed by an outage (turned out to be the host's resize, but don't stack them).

## Maps

The rotation maps are installed (Jazcash's choice, 2026-11-27), plus the texture paks some of them need (see below): `g_maplist` in server.cfg, each in its own pak in `~/warfork/server/basewf`. The stock maps all ship in one pak, `data1_21pure.pk3`, which was moved to `~/warfork/removed-paks/`. It can't be edited to drop maps: its name makes it pure, so clients check it against their own copy. wfca1, the one stock map in the rotation, is in `assets/map_wfca1.pk3` (`scripts/build-wfca1-pak.sh`, deployed by `scripts/deploy.sh`; clients download it once, ~6.6MB, tested with a real client first). Its levelshot, minimap and bot navigation are in `data0_21.pk3`, which stays. The unit's `ExecStartPre` runs `steamcmd app_update` before every start, which may restore the stock pak, so the drop-in `warfork.service.d/no-stock-maps.conf` moves it back out right after (journal line `moved ... out`). To put a stock map back, give it its own pak the same way (a new name no client has been offered), or remove that drop-in and move the pak back for all of them. To add a custom map: its pak into `basewf`, the name into `g_maplist` (and `maps/<name>.txt` if its BSP has no title), then restart when `scripts/rcon.py who` says it's OK (see the hang below).

57 maps were added on 2026-11-27 (the rotation went from 13 to 69 maps). Jazcash tested them on a passworded throwaway server first. Many are Quake 3 / Quake Live conversions that use textures from other paks, found by reading each BSP's shader lump and the shader files against the stock paks and Jazcash's downloads folder. These texture paks were installed with them: `quake3.pk3` (268MB, Quake 3 textures, needed by 28 maps), `texturepack.pk3`, `cw_tex1.pk3`, `cw_tex2.pk3`, `tex_bb2fix.pk3`, `tex_ecel.pk3`, `xcm_tricks2.pk3`, `avrdm1b.pk3`, `speedyctf.pk3`, `outpost.pk3`, `xfdm2.pk3`, `scaled_map_oxodm14.pk3`, `scaled_map_oxodm20.pk3`, `scaled_map_oxodm73.pk3` (Quake Live textures for longestyard, campgrounds, oxodm14_130 and, until it was removed, furiousheights), `map_bipfinal.pk3`, `map_slide_factory_b1.pk3`, `map_slidehouse_lava.pk3`, `cocaine_b4.pk3`, `Wctc2_003.pk3`, `trespass.pk3`, `rustgrad.pk3`. Several of them contain maps of their own (quake3.pk3 has the q3dm/q3tourney/q3ctf maps, the scaled_map paks have every scale), so those show on jazcash.com/jca/maps as not in rotation. Don't remove them while a rotation map needs them. For maps in several scales only the largest is in the rotation (goldleaf_130, oxodm19_125, oxodm54_125, blood_covenant_125). Some textures weren't in any pak (mostly longestyard's Quake Live pads, campgrounds' sky, sohca1 walls, poundtown windows); Jazcash accepted those. Caveat not yet tested with a real client: clients only download paks on the pure list, and the engine puts a map's own pak there, not texture paks, so a player without e.g. quake3.pk3 probably sees missing textures on those maps. A gametype `G_PureFile` per map (like the flags pak, only during `GT_InitGametype`) would fix that, at the cost of the download. campgrounds (not #q3dm6, "The Campgrounds", which stays) was taken out of the rotation and its pak `campgrounds.pk3` deleted on 2026-11-28 (Jazcash's choice), then put back the same day from a pak Jazcash uploaded (sha1 `c97641c6...`, 27 spawns like before; the old pak wasn't kept, so it's not proven byte-identical to the one clients downloaded: if players report "Pure check failed: basewf/campgrounds.pk3", that's why), back to 69 maps. oxodm14_130 (Furious Heights at 130% scale, from `scaled_map_oxodm14.pk3`, which was already installed for textures; a separate map from `furiousheights`, which has the same title) was added the same day, making 70. The countdown spawn spread (spawn-spread.as) was added for it in between. furiousheights was taken out of the rotation and its pak `ql_furiousheights.pk3` (only that map and its levelshot) moved to `~/warfork/removed-paks/` on 2026-11-29 (Jazcash's choice), making 69; `scaled_map_oxodm14.pk3` stays, oxodm14_130 needs it. Titles for the 24 new maps whose BSP has none are in `server/home/basewf/maps/` (named from the file name, Jazcash can rename them).

`maplist rebuild` hang (2026-11-27, 22:29 UTC): with the 76 new paks copied into `basewf` while the server was up, `scripts/rcon.py maplist rebuild` froze the live server with 12 players on (all threads in futex waits, no CPU, no log output, no rcon) until `systemctl restart warfork`. The restart loaded the paks fine. Rcon commands sent right after it in the same second also never arrived. So for new paks, restart instead (when empty or with Jazcash's OK).

Map titles must fit in 64 bytes together with the map name: the gametype's `ML_GetMapByNum` (`asFunc_ML_GetMapByNum` in the engine's `g_ascript.cpp`) passes a `MAX_QPATH` buffer for `"<name>\0<title>"` and doesn't check the returned size, so a longer pair comes back as garbage. befca1_beta_056's BSP title ("This map is beta don't spread, copy or change it!") did that and put control characters into `stats/jca-maps.json`, which jazcash.com then can't parse (it falls back to scanning the paks and server.cfg, so the page still worked). Hence `maps/befca1_beta_056.txt`. Titles from `maps/*.txt` don't reach the engine's map list at a plain restart either: the map list is cached in `~/.cache/warfork-2.1/basewf/cache/mapcache.txt` (`MLIST_CACHE`, written at shutdown) and a cached map keeps its cached title. To pick up new titles: `sudo systemctl stop warfork`, delete that file, `sudo systemctl start warfork` (it's rebuilt from the paks). Pending as of 2026-11-27: the 25 titles added that day (airking etc.) are still untitled in the engine, so `servermaplist` hides those maps from the callvote menu (typing `callvote map <name>` works, and jazcash.com reads titles itself).

HTTP port bind failure (2026-11-27, 23:18 UTC): on a `systemctl restart` the new process logged `Error: Couldn't open TCP socket: bind` for 44444 and only listened on `[::]:44444`. IPv4 clients then couldn't download the newly deployed `jca_mapvote_v4.pk3` and got "Pure check failed: basewf/jca_mapvote_v4.pk3", so nobody new could join (players already holding the pak, like Jazcash after testing, were affected too until reconnecting to a good process). `systemctl stop`, a few seconds, `systemctl start` bound both. After any restart, check `ss -ltnp | grep 44444` shows both `0.0.0.0:44444` and `[::]:44444`, especially when a new pak is on the pure list.

## Data files: handle with care

- `stats/jca-events.jsonl`: append-only, live player data, the source of everything on jazcash.com. Never truncate or rewrite it. If you change the line format, bump `STATS_VERSION` in stats.as and update `~/jazcash.com/server/utils/jca/ingest.ts`.
- `ratings/jca.txt`: one player per line, `<steam_id> <mu> <sigma> <rounds> <name>`. Live player data: don't delete or overwrite it without asking.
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

The env vars `JCA_CFG_INSTALL`, `JCA_CFG_HOME`, `JCA_CFG_SYSTEMD`, `JCA_CFG_SUDO` (empty = no sudo, no daemon-reload) and `JCA_DEPLOY_LOG` point it elsewhere for testing; test in a `git clone` of the repo so the real tag isn't moved.
