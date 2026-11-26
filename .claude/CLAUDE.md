# JCA (Jaz's Clan Arena)

JCA is a custom **gametype for Warfork**, a Quake-style arena FPS built on the qfusion engine. It's a variant of Clan Arena: two teams, rounds, everyone spawns with every weapon and there are no pickups, and the last team standing wins the round. It's written entirely in **AngelScript**, the engine's gametype scripting language. There is no build step, test suite or package manager. The `.as` files are compiled by the game server when it loads the gametype.

`README.md` is the player-facing description of the rules and the rating system. Read it first, and keep it in sync when you change gameplay behaviour.

`CHANGELOG.md` is the player-facing changelog shown on jazcash.com/jca/changes (the site reads the file directly). When deploying a change players will notice, add a bullet under today's `## YYYY-MM-DD` heading (newest first).

## How it differs from stock CA

- No armor. Players spawn with health only (`ent.health` in `GT_PlayerRespawn`, [gt-callins.as](../gametypes/jca/gt-callins.as)). The current value is 300, deliberately above stock CA: its 100hp + 150ra is worth exactly 250, because Warfork armor protection and degradation are both 0.66 (`G_CheckArmor` in the engine), so each armor point stops one damage.
- Assists: any damage to an enemy who later dies in the same round counts, unless you got the kill ([assists.as](../gametypes/jca/assists.as)).
- Custom scoreboard columns: score, kills, deaths, assists, damage ratio (red below 1, green at 1 or above), MVPs (most damage in a round on each team, [mvp.as](../gametypes/jca/mvp.as)), skill rating and ping (`GT_ScoreboardMessage`). The column layout is declared in `GT_InitGametype`.
- Scoreboard stats survive team changes and rebalance/shuffle. The engine zeroes a client's stats on every team change (and rebalance zeroes everyone it doesn't move), and the script can't write frags/deaths/damage back (only `setScore`). [stats-carry.as](../gametypes/jca/stats-carry.as) notices the drop and keeps a carried-over total that the scoreboard (and score = damage given) adds on top. Assists/MVPs just aren't reset; only the per-round data is (`clearRound`/`newRound`). Engine per-weapon accuracy counters are still wiped.
- The killer's HP isn't shown on death.
- OpenSkill (Weng-Lin Bradley-Terry) per-round ratings, plus `callvote rebalance` ([ratings.as](../gametypes/jca/ratings.as)). Auto-balance (`g_jca_autobalance`, default 30): `balanceTeams` runs at every new game (`cCARound.newGame`) and at a round's countdown (`RatingSystem.roundCountdown`) when the predicted win chances are more than that many points apart. Tuning constants and the reasoning behind them are commented at the top of that file.
- Countdown ghosting: `PMFEAT_GHOSTMOVE` during PREROUND only. `roundStarted()` (called on the switch to ROUND) clears it for everyone not overlapping another player; overlapping players keep it until clear of the other remaining ghosts, capped at `GHOST_RELEASE_MAX_MS` ([join-rules.as](../gametypes/jca/join-rules.as)). Player-vs-player blocking is decided in pmove, which also runs on clients, so true teammate-only phasing isn't possible from the server; instead, during the countdown anyone with a live enemy within `GHOST_ENEMY_RANGE` (200) loses ghost move each frame (unless they're inside another player), so enemies block each other while teammates elsewhere still phase.
- Join ping limit `g_jca_maxping` (currently disabled: default and jca.cfg are 0; it was 150), checked only when a spectator joins a team ([join-rules.as](../gametypes/jca/join-rules.as)).
- Handicap block: the engine's `handicap` userinfo (cuts the player's damage by 1-90%) can't be turned off from script, so `HandicapBlock` ([join-rules.as](../gametypes/jca/join-rules.as)) moves anyone on a team with an effective handicap to spectator, checked on respawn and on the `userinfochanged` score event.
- Welcome message on entering the game: a one-line pointer to jazcash.com/jca, shown in chat and as a centre-print ([welcome.as](../gametypes/jca/welcome.as)).
- Team joining is handled by script ([teams.as](../gametypes/jca/teams.as)): `G_RegisterCommand("join")` overrides the engine's `join`/`enterqueue`/`leavequeue` (an existing command name registered from script is routed to `GT_Command`). Cap per team is the engine cvar `g_teams_maxplayers` (8), extras wait in a FIFO queue filled every frame, placement is by team size then total rating mu. `g_jca_autoteam 1` blocks team choice/switching and evens teams that differ by 2+ at each PREROUND. The engine's challengers queue is unused (it only runs outside PLAYTIME). Callvote `put`/bots still go through the engine directly.
- Callvotes: spectators only count towards the required yes votes if they vote. The engine ignores voters whose `lastActivity` is older than `g_inactivity_maxtime` unless they voted, so `SpectatorVoteFilter` ([vote-filter.as](../gametypes/jca/vote-filter.as)) writes a stale `lastActivity` to every spectator each frame and restores it when they join a team. The engine's `vote` command itself can't be blocked from script (registering it replaces the engine handler).
- Vamp/lifesteal: `callvote vamp <0-100>` ([vamp.as](../gametypes/jca/vamp.as)), stored in the plain cvar `g_jca_vamp` so it survives map loads (keep it out of jca.cfg, which runs every map load) and reset to 0 on the `disconnect` of the last human. Heals the attacker in the `dmg` score event (fires before the target's health drops, so overkill is excluded) up to `VAMP_MAX_HEALTH` (500; spawn health stays `SPAWN_HEALTH` 300, and the engine doesn't cap or decay player health above `max_health`), and sets `gametype.infiniteAmmo` every frame while it's on. `RatingSystem.roundStarted` skips rating while it's on. Script callvotes go through `GT_Command` `callvotevalidate`/`callvotepassed` and always take exactly one argument (engine hardcodes it).
- Server title: [server-title.as](../gametypes/jca/server-title.as) keeps `sv_hostname` equal to the plain cvar `g_jca_hostname` (default `JCA London`), plus ` - Vamp` while vamp is on, so change the name there, not `sv_hostname` (server.cfg's value is overwritten at gametype load). Browsers read `sv_hostname` live on every query. The in-game scoreboard header (`CS_HOSTNAME`) is only copied at map load and is write-protected from script, so it lags until the next map. The stats log's `match_start` `server` uses the base name.
- Hall of Fame medal announcements: jazcash.com works out the awards and, after ingesting a round, appends any player's new best place (Gold/Silver/Bronze, `hof_best` table) to `stats/jca-announce.txt` (`server/utils/jca/award-announce.ts` there). [hof-announce.as](../gametypes/jca/hof-announce.as) polls that file every second and prints new lines to chat; the last printed seq is in the plain cvar `g_jca_hof_seq` so map changes don't repeat them. Note `String.locate(str, n)` skips n matches, not n characters.
- Country flags: a `%p` (picture) scoreboard column before the name. jazcash.com writes `stats/jca-countries.txt` (`<steam_id> <cc>`: the Steam profile's `loccountrycode`, else a DB-IP GeoIP lookup of the last IP; `server/utils/jca/countries.ts` there) and [flags.as](../gametypes/jca/flags.as) polls it every 5s and returns `G_ImageIndex("gfx/flags/<cc>")`, or 0 (nothing drawn) when unknown or there's no image. The picture column is drawn as a square one line high at the top of a 1.25-line row, so each PNG is a 4:3 flag in the bottom 3/4 of a transparent square. Images are in `assets/jca_flags_v2.pk3` (`scripts/build-flags.sh`; bump the version if they change, and always use a name no client has been offered before: a client resumes any leftover `downloads/basewf/<name>.tmp` by HTTP range, so a stale one of a different file costs a failed connect. `v1` was only used on the test server). Clients only download paks on the server's pure list, and `CountryFlags.precache()` puts this one there at map load with `G_PureFile` (only works during `GT_InitGametype`), the same way a map's pak gets there. Never give it a `pure`-suffixed name: current clients refuse to download explicitly pure paks ("Refusing to download pure pack file", `CL_InitServerDownload`), so they fail the pure check. On 2026-11-26 `jca_flags_v1_21pure.pk3` did exactly that, and since a pure-named pak is pure just by existing, nobody could join until a restart. With `G_PureFile`, a deploy without it plus a map change takes the pak off the list. Downloads must go over HTTP (`sv_http`, live port 44444/tcp): the engine's UDP download stalled at 0% with the Steam client in testing. Tested end to end with a real client on a throwaway server before going live; do the same for changes to how the pak is delivered.
- A `fish` client command prints the caller's steam_id (debug helper).

## Layout

```
gametypes/
  jca.gt          Manifest: the ordered list of script files to compile (paths are relative to progs/gametypes/)
  jca.gtd         Title and description shown in the game UI
  jca/            *** The actual JCA code: this is what you'll edit ***
    main.as         Cvars, round-state constants, the global cCARound
    gt-callins.as   Engine callbacks: GT_InitGametype, GT_ThinkRules, GT_PlayerRespawn, GT_ScoreEvent,
                    GT_ScoreboardMessage, GT_Command, match-state hooks
    ca-round.as     cCARound: the round state machine (PREROUND, ROUND, ROUNDFINISHED, POSTROUND),
                    spawn selection, win detection, 1v1 time limit
    ratings.as      RatingSystem: OpenSkill maths, persistence to ratings/jca.txt, rebalance vote
    assists.as      AssistTracker
    mvp.as          MvpTracker (most damage dealt per round)
    stats-carry.as  StatsCarry: keeps kills/deaths/damage across the engine's stat wipes
    stats.as        StatsLogger: per-round/match stats and join/leave session lines (IP, userinfo; for
                    jazcash.com's smurf detection) appended as JSON lines to stats/jca-events.jsonl
                    (consumed by ~/jazcash.com, see server/utils/jca/ingest.ts there)
    utils.as        Warmup/countdown setup, formatFloat
    join-rules.as   SpawnGhosting (countdown ghost move), PingLimit (g_jca_maxping), HandicapBlock
    vote-filter.as  SpectatorVoteFilter: non-voting spectators don't count towards callvotes
    teams.as        TeamManager: join override, 8v8 cap, join queue, skill-based team placement
    welcome.as      showWelcome: one-line welcome shown to each player on "enterGame" (every map load)
    vamp.as         VampMode: callvote vamp lifesteal, unrated while on
    server-title.as ServerTitle: sv_hostname = g_jca_hostname (+ " - Vamp" while vamp is on)
    map-pool.as     syncMapPool: keeps g_map_pool (callvote map / servermaplist) equal to g_maplist
    live.as         LiveScoreboard: overwrites stats/jca-live.json every 2s with the current scoreboard
                    (jazcash.com/jca/live reads it, see server/utils/jca/live.ts there)
    hof-announce.as HallOfFameAnnouncer: prints new Hall of Fame medals that jazcash.com writes to
                    stats/jca-announce.txt (see server/utils/jca/award-announce.ts there)
    flags.as        CountryFlags: scoreboard flag column from stats/jca-countries.txt (written by
                    jazcash.com, see server/utils/jca/countries.ts there)
assets/           Paks the server needs, deployed to ~/warfork/server/basewf by scripts/deploy.sh.
                  jca_flags_v2.pk3: flag images (scripts/build-flags.sh builds it)
  generic/, shared/, legacy/
                  Stock Warfork scripts, copied here for reference and IDE type resolution.
                  The live server loads its own copies from the game's pk3s, so editing these
                  here does NOT change server behaviour.
  as.predefined   Type stubs for the engine's script API (for the angel-lsp VS Code extension only, never loaded by the game)
```

`as.predefined` is also the best quick reference for which engine API calls exist. The script API is limited: for example there is `pow()` but no `exp()`, and `String`/`Dictionary`/`array<T>`/`Cvar` are engine types. Its header links to the upstream sources: github.com/TeamForbiddenLLC/warfork-qfusion and the warforkwiki "Gametype Scripting" page.

`.vscode/` recommends the `sashi0034.angel-lsp` extension. `implicitMutualInclusion` is on because, like the game, all files share one global namespace with no includes.

## Conventions and gotchas

- All files compile into one module in the order given in `jca.gt`. Globals declared anywhere are visible everywhere. **If you add a new `.as` file, add it to `jca.gt`**, otherwise it isn't loaded.
- Colour codes in strings: `^1` red, `^2` green, and so on (see `shared/constants.as` `S_COLOR_*`).
- Never put a `"` in a `G_ConfigString` value. The server sends configstrings quoted, so an extra quote breaks every client's parsing ("configstring > MAX_CONFIGSTRINGS") and nobody can connect. For an empty-looking scoreboard title use a bare colour code like `^7`.
- Players are identified for ratings by `client.getUserInfoKey("steam_id")`. Bots and players without a Steam ID aren't rated.
- `/test.as` is gitignored (scratch file).
- Without a server there's no compiler to check against. Script compile errors only show up in the server console/log when the gametype loads, so be careful with syntax and API signatures (check `as.predefined`).

## Deployment (this machine)

The repo lives at `~/warfork/jca`. The dedicated server is at `~/warfork/server` and runs as the systemd unit `warfork.service`. Its `ExecStartPre` runs a steamcmd update on every start.

- Deployed gametype: `~/warfork/server/basewf/progs/gametypes/{jca.gt,jca.gtd,jca/}`. Only these are copied, not `generic/`/`shared/`/`legacy/`. To compile-check without touching the live server, run a throwaway copy with its own HOME (copy the gametype into `$HOME/.local/share/warfork-2.1/jcatest/progs/gametypes/`) and `+set fs_game jcatest +set sv_port 44490 +set sv_port6 44490 +set sv_http 0 +set sv_public 0 +set masterservers "" +set masterservers_steam "" +set sv_useSteamAuth 0 +map wfca1` under `timeout`; the live server owns 44400 and 44444, and it needs to run outside the sandbox.
- **Deploy with `scripts/deploy.sh [<commit>]`** (default HEAD; `--dry-run` previews). It also copies `assets/*.pk3` into `~/warfork/server/basewf` (never deleting any). A pak the server hasn't seen before is only loaded after `maplist rebuild` over rcon (`FS_Rescan`), or a restart; the script says when. It deploys the commit's files, never the working tree, so commit first. Don't hand-copy files or make backup folders: git is the backup, and rolling back is `scripts/deploy.sh <older-commit>`. The `deployed` git tag marks what's live, with a history in `~/warfork/jca-deploys.log`. If the live copy differs from the tag (someone edited the server directly) the script stops; commit those changes into the repo before rerunning with `--force`.
- No restart is needed to deploy: the server recompiles the gametype on every map load (`SpawnServer` in the log), so a deploy takes effect at the next map change and the current game isn't disturbed. Only restart (`sudo systemctl restart warfork`) for things like `sv_pps`/`sv_maxclients` or engine updates.
- Gametype config: `~/.local/share/warfork-2.1/basewf/configs/server/gametypes/jca.cfg` (write directory, runs each time the gametype loads). Sets `g_inactivity_maxtime 30`, `g_antilag_maxtimedelta 250`, `g_vote_cooldowntime 30` (engine default 5; the `g_callvote_*` names don't exist), `g_teams_maxplayers 8`, `g_jca_autoteam` and `g_jca_maxping` (`g_jca_autobalance` isn't in it, so its default applies). `sv_maxclients` (256, the engine maximum) is in server.cfg and only changes on a restart.
- Memory: the VPS has 1.9GB RAM and also builds jazcash.com (`npm run deploy` there, memory-capped). A drop-in `/etc/systemd/system/warfork.service.d/memory.conf` gives the server `MemoryLow=350M` and `OOMScoreAdjust=-900` (with `MemoryLow=350M` on `system.slice` via `systemctl set-property`, needed for the protection to apply), so other processes get swapped or OOM-killed first. Idle Claude Code sessions use 75-270MB each; archive them before heavy work.
- Snapshot rate: `sv_pps` can only be set on the command line, i.e. in the systemd unit's ExecStart (`+set sv_pps ...`). It's currently unset, so the engine default of 20 applies (40 was tried and reverted while checking whether it hurt players' connections).
- Server config: `~/warfork/server/basewf/server.cfg` (sets `g_gametype "jca"`, Steam auth, votes: gametype, `numbots` and `maxteamplayers` votes are off (a `numbots 99` + `maxteamplayers 50` + `rebalance` spam hung the engine in `SNAP_WriteFrameSnapToClient`) and `g_votable_gametypes` is just `jca`; map votes are on but limited by `g_enforce_map_pool 1` to `g_map_pool`. The map list is configured once, as `g_maplist` (with `g_maprotation`) in server.cfg; jca.cfg doesn't touch either, and the gametype copies `g_maplist` into `g_map_pool` at load and whenever it changes ([map-pool.as](../gametypes/jca/map-pool.as)), so don't set `g_map_pool` anywhere). `servermaplist` hides any pool map without a title, and some BSPs have none, so titles for those come from `maps/<name>.txt` in the write directory (`~/.local/share/warfork-2.1/basewf/maps/`, first token of the file); add one when adding such a map and run `maplist rebuild` over rcon. Most cvars can be changed live without a restart by sending rcon over UDP to 127.0.0.1:44400 (password is `rcon_password` in server.cfg; never print it). Timestamped `.bak` copies sit next to it.
- Server log: `~/.local/share/warfork-2.1/basewf/wfconsole.log`.
- Stats event log: `~/.local/share/warfork-2.1/basewf/stats/jca-events.jsonl`, append-only. jazcash.com tails it into SQLite (`~/jca-data/jca.db`). If you change the line format, bump `STATS_VERSION` and update the ingester. Live player data: never truncate or rewrite it.
- Ratings data: `~/.local/share/warfork-2.1/basewf/ratings/jca.txt` (write directory). Format, one player per line: `<steam_id> <mu> <sigma> <rounds> <name>`. This is live player data, so don't delete or overwrite it without asking.
- Restarting the service, or forcing a map change over rcon to apply a deploy sooner, disconnects or interrupts players on a live public server. Confirm with the user before doing either. A plain deploy is safe but still changes the live server, so check with the user before running it too.

# Useful links

Warfork Gametypes: https://github.com/Warfork/warfork-gametypes
Warfork Engine: https://github.com/Warfork/warfork-qfusion

**Engine source is already checked out locally at `~/warfork/engine-src`** (a full git clone of github.com/TeamForbiddenLLC/warfork-qfusion, ~3.5GB, on the main disk). Server-side game code (callvotes, svcmds like mute/ban, client commands) is in `source/game/`. Grep it there and `git -C ~/warfork/engine-src pull` if it needs to be newer. Don't clone the engine again, and never into `/tmp`: that's a ~960MB RAM disk that a clone fills completely. The server's build commit is in `~/warfork/server/commit.txt`; it isn't in this checkout's history, so the checkout may not match the running build exactly.