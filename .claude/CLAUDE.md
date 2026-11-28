# JCA (Jaz's Clan Arena)

JCA is a custom **gametype for Warfork**, a Quake-style arena FPS built on the qfusion engine. It's a variant of Clan Arena: two teams, rounds, everyone spawns with every weapon and there are no pickups, and the last team standing wins the round. It's written entirely in **AngelScript**, the engine's gametype scripting language. There is no build step, test suite or package manager. The `.as` files are compiled by the game server when it loads the gametype.

`README.md` is the player-facing description of the rules and the rating system. Read it first, and keep it in sync when you change gameplay behaviour.

`CHANGELOG.md` is the player-facing changelog shown on jazcash.com/jca/changes (the site reads the file directly). When deploying a change players will notice, add a bullet under today's `## YYYY-MM-DD` heading (newest first).

## Rules (from Jazcash, the owner: follow them in every session)

All work on the Warfork server, the JCA gametype and the JCA side of jazcash.com is done by AI agents. Jazcash doesn't edit, commit or deploy by hand, so these docs are the only memory between sessions.

1. **Commit every change as you go**, in whichever repo it's in (`~/warfork/jca`, `~/jazcash.com`): one commit per logical step, with a message saying what and why. Git is the change history and the rollback mechanism (`scripts/deploy.sh <older-commit>`, `git revert`), so nothing should sit uncommitted at the end of a turn. Commit locally; don't push unless asked. Before committing, check `git status` for changes that aren't yours (another session may be mid-task in the same checkout): commit only your own files and leave theirs alone.
2. **Never restart the live server while other people are playing**, unless Jazcash explicitly says that's OK for this restart. Check with `scripts/rcon.py who` immediately before: it lists connected humans and exits 0 only when the server is empty or the only human is Jazcash (steam_id `76561197998402796`). In that case restarting is fine without asking. The same goes for anything else that kicks or interrupts players: forcing a map change over rcon, killing the process, `systemctl stop`.
3. **Always keep the `.claude` docs updated** in the same commit as the change: this file for the gametype, [docs/server.md](docs/server.md) for server operations, `~/jazcash.com/.claude/CLAUDE.md` for the website. Write what a future agent needs to work without re-deriving it: where things are, why they're that way, what went wrong before. Fix anything you find out of date.
4. **Update the player-facing changelog and About page** whenever a change to the gametype, the website or the server is something players will notice: a bullet in `CHANGELOG.md` here (shown at jazcash.com/jca/changes) and the lists in `~/jazcash.com/pages/jca/about.vue` (shown at jazcash.com/jca/about, a site deploy is needed for it). Keep `README.md` in step with About too.

The usual flow for a gametype change: edit, `scripts/compile-check.sh` ([docs/server.md](docs/server.md#compile-check)), update README/CHANGELOG/About/docs, commit, then deploy with `scripts/deploy.sh` (ask first; see Deployment below). For a server config change (server.cfg, jca.cfg, map titles, systemd unit): edit the copy under `server/`, commit, `scripts/deploy-config.sh --dry-run`, then deploy it (ask first). For the site: edit, lint, commit, `npm run deploy` (see `~/jazcash.com/.claude/CLAUDE.md`).

## The whole system at a glance

One small VPS (OVH, 4 vCPU, 3.8GB RAM, 80GB disk) runs everything:

```
 Warfork dedicated server (systemd: warfork.service, UDP 44400, HTTP downloads 44444)
   loads ~/warfork/server/basewf/progs/gametypes/jca*  <- scripts/deploy.sh from this repo
   writes  ~/.local/share/warfork-2.1/basewf/
             ratings/jca.txt           player ratings (the gametype reads and writes it)
             stats/jca-events.jsonl    append-only match/round/join log  --->  jazcash.com ingests
             stats/jca-live.json       scoreboard every 2s               --->  jazcash.com/jca/live
             stats/jca-maps.json       installed maps + rotation         --->  jazcash.com/jca/maps
   reads     stats/jca-announce.txt    Hall of Fame medals to print      <---  jazcash.com writes
             stats/jca-countries.txt   scoreboard flags                  <---  jazcash.com writes

 jazcash.com (Nuxt 3 under pm2, repo ~/jazcash.com, SQLite at ~/jca-data/jca.db)
   /jca/* pages: leaderboard, live, rounds, players, maps, Hall of Fame, changes (reads this repo's CHANGELOG.md), about
```

- Server operations (paths, configs, rcon, restarts, logs, compile-check, memory): [docs/server.md](docs/server.md).
- Website: `~/jazcash.com/.claude/CLAUDE.md`.
- Engine source: `~/warfork/engine-src` (see Useful links at the bottom).

## How it differs from stock CA

- No armor. Players spawn with health only (`ent.health` in `GT_PlayerRespawn`, [gt-callins.as](../gametypes/jca/gt-callins.as)). The current value is 300, deliberately above stock CA: its 100hp + 150ra is worth exactly 250, because Warfork armor protection and degradation are both 0.66 (`G_CheckArmor` in the engine), so each armor point stops one damage.
- Assists: any damage to an enemy who later dies in the same round counts, unless you got the kill ([assists.as](../gametypes/jca/assists.as)).
- Custom scoreboard columns: score, kills, deaths, assists, damage ratio (red below 1, green at 1 or above), MVPs (most damage in a round on each team, [mvp.as](../gametypes/jca/mvp.as)), skill rating and ping (`GT_ScoreboardMessage`). The column layout is declared in `GT_InitGametype`.
- Scoreboard stats survive team changes and rebalance/shuffle. The engine zeroes a client's stats on every team change (and rebalance zeroes everyone it doesn't move), and the script can't write frags/deaths/damage back (only `setScore`). [stats-carry.as](../gametypes/jca/stats-carry.as) notices the drop and keeps a carried-over total that the scoreboard (and score = damage given) adds on top. Assists/MVPs just aren't reset; only the per-round data is (`clearRound`/`newRound`). Engine per-weapon accuracy counters are still wiped.
- The killer's HP isn't shown on death.
- 1v1 survivor HP: when a round that was ever 1v1 (`cCARound.reached1v1`, set in `think()` during ROUND) ends with one player alive, `announce1v1Survivor()` (on the switch to ROUNDFINISHED) prints "<name> survived with <hp>HP" to chat, hp rounded up and coloured red <=75, orange <=150, yellow <=225, else green (vamp can go above 300). No message on a draw or the 1v1 time limit.
- OpenSkill (Weng-Lin Bradley-Terry) per-round ratings, plus `callvote rebalance` ([ratings.as](../gametypes/jca/ratings.as)). Auto-balance (`g_jca_autobalance`, default 30): the full `balanceTeams` runs only at every new game (`cCARound.newGame`) and on `callvote rebalance`, and marks everyone settled. At a round's countdown (`RatingSystem.roundCountdown`), when the predicted win chances are more than that many points apart, `balanceNewcomers` only moves newcomers (fewer than `AUTOBALANCE_NEWCOMER_ROUNDS` rounds started since joining from spectator, `TeamManager.roundsPlayed`; team switches don't reset it), so teams stay stable through a game. When a team is 80%+ favoured and newcomers alone can't reach 60%, it may also swap one pair of any players if that reaches 60% (`AUTOSWAP_*`; swapped settled players get a 10-round cooldown, `TeamManager.swappedRound`). `evenTeams` also prefers newcomers. Tuning constants and the reasoning behind them are commented at the top of that file. jazcash.com only counts rated rounds towards lifetime stats and the Hall of Fame (since 2026-11-28), so changing which rounds are rated changes those too. The stats log only says whether a round was rated, not why; jazcash.com works the reason out again (`unratedReason` in `server/utils/jca/rounds.ts` there: vamp, stomp, team size), so change it too if the rules for skipping a round change.
- Countdown ghosting: `PMFEAT_GHOSTMOVE` during PREROUND only. `roundStarted()` (called on the switch to ROUND) clears it for everyone not overlapping another player; overlapping players keep it until clear of the other remaining ghosts, capped at `GHOST_RELEASE_MAX_MS` ([join-rules.as](../gametypes/jca/join-rules.as)). Player-vs-player blocking is decided in pmove, which also runs on clients, so true teammate-only phasing isn't possible from the server; instead, during the countdown anyone with a live enemy within `GHOST_ENEMY_RANGE` (200) loses ghost move each frame (unless they're inside another player), so enemies block each other while teammates elsewhere still phase.
- Countdown spawns ([spawn-spread.as](../gametypes/jca/spawn-spread.as)): stock CA respawns a whole team on one spawn point (`cCARound.alphaSpawn`/`betaSpawn`) at each PREROUND, and the engine's `G_OffsetSpawnPoint` (random tries within `gametype.spawnpointRadius`, 256) is the only thing moving them apart. When its tries fail, which happens on maps whose spawns are in cramped places, `KillBox` telefrags whoever is already there, teammates included (it uses `DAMAGE_NO_PROTECTION`; ghost move doesn't stop it). Spawn count says little: campgrounds had 27 spawns and was the worst. So `SpawnSpread.setup` (called from `setupSpawnPoints`) gives each team the `info_player_deathmatch` spots nearer its anchor than the other team's, and `GT_SelectSpawnPoint` hands each player the least-used one during PREROUND, so a team only shares spots once it has more players than spots. Anyone telefragged during PREROUND anyway is respawned next frame (`SPAWN_REVIVE_MAX`, 3 per player per round). Added 2026-11-28. Tested with 16 bots on campgrounds (docs/server.md, "Bot tests"): 63 players dead at "Fight!" over 13 rounds before, 0 after; about one countdown telefrag every other round still happens and gets respawned, so a cramped map can still show a brief death at the countdown.
- Join ping limit `g_jca_maxping` (currently disabled: default and jca.cfg are 0; it was 150), checked only when a spectator joins a team ([join-rules.as](../gametypes/jca/join-rules.as)).
- Handicap block: the engine's `handicap` userinfo (cuts the player's damage by 1-90%) can't be turned off from script, so `HandicapBlock` ([join-rules.as](../gametypes/jca/join-rules.as)) moves anyone on a team with an effective handicap to spectator, checked on respawn and on the `userinfochanged` score event.
- Welcome message on entering the game: a one-line pointer to jazcash.com/jca, shown in chat and as a centre-print ([welcome.as](../gametypes/jca/welcome.as)).
- Team joining is handled by script ([teams.as](../gametypes/jca/teams.as)): `G_RegisterCommand("join")` overrides the engine's `join`/`enterqueue`/`leavequeue` (an existing command name registered from script is routed to `GT_Command`). Cap per team is the engine cvar `g_teams_maxplayers` (8), extras wait in a FIFO queue filled every frame, placement is by team size then total rating mu. `g_jca_autoteam 1` blocks team choice/switching and evens teams that differ by 2+ at each PREROUND. The engine's challengers queue is unused (it only runs outside PLAYTIME). Callvote `put`/bots still go through the engine directly.
- Callvotes: spectators only count towards the required yes votes if they vote. The engine ignores voters whose `lastActivity` is older than `g_inactivity_maxtime` unless they voted, so `SpectatorVoteFilter` ([vote-filter.as](../gametypes/jca/vote-filter.as)) writes a stale `lastActivity` to every spectator each frame and restores it when they join a team. The engine's `vote` command itself can't be blocked from script (registering it replaces the engine handler).
- Vamp/lifesteal: `callvote vamp <0-100>` ([vamp.as](../gametypes/jca/vamp.as)), stored in the plain cvar `g_jca_vamp` so it survives map loads (keep it out of jca.cfg, which runs every map load) and reset to 0 on the `disconnect` of the last human. Heals the attacker in the `dmg` score event (fires before the target's health drops, so overkill is excluded) up to `VAMP_MAX_HEALTH` (500; spawn health stays `SPAWN_HEALTH` 300, and the engine doesn't cap or decay player health above `max_health`), and sets `gametype.infiniteAmmo` every frame while it's on. `RatingSystem.roundStarted` skips rating while it's on. Script callvotes go through `GT_Command` `callvotevalidate`/`callvotepassed` and always take exactly one argument (engine hardcodes it).
- Anon mode: `callvote anon <0-3>` ([anon.as](../gametypes/jca/anon.as)), plain cvar `g_jca_anon` (survives map loads, reset on the last human's `disconnect`, like vamp). 1 = everyone shown as "Anonymous", Skill and flag columns blank; 2 = a player who dies in ROUND is revealed until the next PREROUND (`anon.playerKilled` from the `kill` score event); 3 = everyone revealed from ROUNDFINISHED (`anon.roundFinished`, before the survivor/MVP prints) to the next PREROUND (`anon.roundCountdown`). Rated as normal (Jazcash's choice). Works by overwriting each player's `CS_PLAYERINFOS + n` configstring every frame (writable from script; the engine dedupes unchanged ones), which is where the client gets every name it draws (scoreboard `%n`, kill feed, chat `ch <entnum>`, crosshair, chasecam). The anon string drops `steam_id` (the scoreboard avatar comes from it, and the client's block list too, so blocks don't apply while anon is on) and `color`. When it's turned off, `playerInfo(client, false)` rebuilds the real string the way `G_UpdatePlayerInfoString` does. Players can't see their own real name: `execGameCommand("cs ...")` doesn't work, game commands go to cgame, which has no `cs` handler. Our own messages use `displayName(client)`; the engine's `players`/`spectators` commands (which print Steam IDs) are replaced by `anon.cmdPlayers`. Known leaks: the engine's own name prints (entered the game, disconnected, renamed, inactivity, callvote kick/mute), a brief real configstring whenever a player's userinfo changes, and jazcash.com's rounds pages (the stats log keeps real names). `jca-live.json` gets an `anon` field with hidden names/ids/skill; Hall of Fame lines aren't printed while it's on. Server title gets " - Anon". Added 2026-11-28; Jazcash tested it with a real client and bots on the passworded test server the same day (all modes worked), then it was deployed live.
- Server title: [server-title.as](../gametypes/jca/server-title.as) keeps `sv_hostname` equal to the plain cvar `g_jca_hostname` (default `JCA London`), plus ` - Vamp` while vamp is on, so change the name there, not `sv_hostname` (server.cfg's value is overwritten at gametype load). Browsers read `sv_hostname` live on every query. The in-game scoreboard header (`CS_HOSTNAME`) is only copied at map load and is write-protected from script, so it lags until the next map. The stats log's `match_start` `server` uses the base name.
- Hall of Fame medal announcements: jazcash.com works out the awards and, after ingesting a round, appends any player's new best place (Gold/Silver/Bronze, `hof_best` table) to `stats/jca-announce.txt` (`server/utils/jca/award-announce.ts` there). [hof-announce.as](../gametypes/jca/hof-announce.as) polls that file every second and prints new lines to chat; the last printed seq is in the plain cvar `g_jca_hof_seq` so map changes don't repeat them. Note `String.locate(str, n)` skips n matches, not n characters.
- Country flags: a `%p` (picture) scoreboard column before the name. jazcash.com writes `stats/jca-countries.txt` (`<steam_id> <cc>`: the Steam profile's `loccountrycode`, else a DB-IP GeoIP lookup of the last IP; `server/utils/jca/countries.ts` there) and [flags.as](../gametypes/jca/flags.as) polls it every 5s and returns `G_ImageIndex("gfx/flags/<cc>")`, or 0 (nothing drawn) when unknown or there's no image. The picture column is drawn as a square one line high at the top of a 1.25-line row, so each PNG is a 4:3 flag in the bottom 3/4 of a transparent square. Images are in `assets/jca_flags_v2.pk3` (`scripts/build-flags.sh`; bump the version if they change, and always use a name no client has been offered before: a client resumes any leftover `downloads/basewf/<name>.tmp` by HTTP range, so a stale one of a different file costs a failed connect. `v1` was only used on the test server). Clients only download paks on the server's pure list, and `CountryFlags.precache()` puts this one there at map load with `G_PureFile` (only works during `GT_InitGametype`), the same way a map's pak gets there. Never give it a `pure`-suffixed name: current clients refuse to download explicitly pure paks ("Refusing to download pure pack file", `CL_InitServerDownload`), so they fail the pure check. On 2026-11-26 `jca_flags_v1_21pure.pk3` did exactly that, and since a pure-named pak is pure just by existing, nobody could join until a restart. With `G_PureFile`, a deploy without it plus a map change takes the pak off the list. Downloads must go over HTTP (`sv_http`, live port 44444/tcp): the engine's UDP download stalled at 0% with the Steam client in testing. Tested end to end with a real client on a throwaway server before going live; do the same for changes to how the pak is delivered.
- Client settings for smurf detection: [client-settings.as](../gametypes/jca/client-settings.as) asks each player's client for about 50 cvars (`CLIENT_SETTINGS_CVARS`: mouse, fov, resolution, crosshair, HUD, volumes, `discord_id`) once per connection and logs one `cvars` stats line. It uses the engine's `cvarcheck <slot> <cvar>` server command (via `G_CmdExecute`). The client answers silently with `cvarinfo "<name>" "<value>"` ("not found" if empty or missing), which arrives in `GT_Command`. One cvar at a time per player (next on reply, or after a 4s timeout), so the reliable command buffers never fill. The script resets on map load, so done slots are kept in the plain cvar `g_jca_settings_done` (`<slot>:<steam_id> ...`), cleared on disconnect. Warfork has one config per install, not per Steam account, so accounts on one PC report the same values; jazcash.com scores rare matches (`settingsMatch` in `server/utils/jca/smurf.ts` there). `discord_id` is the client's archived Discord user ID (set by the Discord rich presence module), so the same value means one person or PC. Not tested with a real client before going live: after deploying, check the events log for `cvars` lines.
- End-of-game map vote ([map-vote.as](../gametypes/jca/map-vote.as)): 3 random `g_maplist` maps (not the current one) shown on our own UI page, `ui/porkui/jca_mapvote_v<N>.rml` (source [ui/jca_mapvote.rml](../ui/jca_mapvote.rml)), opened with the `meop` game command (`CG_SC_MenuOpen` → `menu_open <page> param1 <map1> ... param4 <cs>`; the page reads its URL parameters). The client loads UI pages through its normal filesystem, so a page in a downloaded pak works. The page has no template: the stock `porkui_ingame` template is what draws the in-game menu box. Clicking a map runs `cmd mapvote <n>` (which reaches `GT_Command`), highlights it and leaves the page open; Esc closes it. Votes are secret: the server only tells the voter (`printMessage`), never chat; only the totals are shown (Jazcash's request, 2026-11-28). Chat with the page open (v5): an open UI page takes every key (`key_menu`), so chat binds don't run; the page's `onkeydown` catches Enter/T (`messagemode`) and Y (`messagemode2`), the default binds (the UI script can't read binds), and runs that, which switches the client to `key_message` while the page stays drawn (the UI draws while `menuVisible`, whatever the key dest). Ending the message drops the client to `key_game`, so the page's poll watches `game.cvar("con_messageMode")` and then runs `menu_force 1; menu_force 0` to hand the keys back to the page (`showUI(true)` without pushing a page). Worked out from engine source (`client/keys.c`, `ui/kernel/ui_main.cpp`); Jazcash tested v5 (secret votes, chat keys, cancelling chat) with a real client on the passworded test server on 2026-11-28 and it worked. The page sits on its own dark panel and shows a live bar and count under each map: the server keeps `"<votes1> <votes2> <votes3> <voters>"` in configstring `MAPVOTE_CS` (`CS_GENERAL + 2`; +0/+1 are the alive counts), set only when it changes, and passes that index as the page's `param7` (the UI script has no name for `CS_GENERAL`), which polls it with `game.cs` every 200ms. Pictures are each map's own levelshot via the stock `<levelshot>` element, which falls back to the game's "unknown map" picture when the player doesn't have it (Jazcash didn't want a pictures download; wca3 has no levelshot at all). So the only download is the page, in `assets/jca_mapvote_v<N>.pk3` (a few KB; `scripts/build-mapvote-pak.sh`, whose `VERSION` must match `MAPVOTE_PAGE`), on the pure list via `G_PureFile` like the flags pak. Any change to the page means a new version: a client with a pak of the same name never re-downloads it, and if the contents differ it fails the pure check (`FS_AddPurePak` matches by checksum) and can't connect; the UI also caches pages by name. Retired names, all only offered on the test server: `jca_mapshots_v1/v2.pk3`, `jca_mapvote_v1/v2.pk3` (v2 was briefly deployed live on 2026-11-26 and rolled back before any map change, so never offered; the file is still in the server's basewf). Earlier versions used the stock `mecu` custom menu with `<img>` markup in its button labels (`custom.rml` inserts them as raw RML); that was boxed by the 360dp menu frame, and widening past it needed `clip:none` and a 1024-character budget. `g_jca_mapvote_page 0` (rcon, live) still falls back to `mecu` with plain stacked names. Script can't set `level.forcemap`, so `GT_MatchStateFinished` holds POSTMATCH while the vote runs and the script then runs `gamemap <winner>` itself. Only a game reaching its limit votes (`mapVote.gameFinished`, set only around the `launchState` in `GT_ThinkRules`): `callvote map`/`nextmap`/`restart` also go through POSTMATCH (`G_EndMatch`). No humans or fewer than 2 other maps: no vote, the engine rotation runs. The page waits `g_jca_mapvote_delay` (5s) of final scoreboard (`open` but not `shown`; `think()` calls `show()`), then `g_jca_mapvote_time` (15s) counts from when it's shown. Cvars `g_jca_mapvote`, `g_jca_mapvote_delay`, `g_jca_mapvote_time`, `g_jca_mapvote_page`. Every version was tested by Jazcash with a real client on a passworded test server; the page version (v3) was deployed live on 2026-11-26 (`d909f0c`). v4 (2026-11-27) only adds a gold notice line under the title (`#mv-notice`, Jazcash's wording about the new maps); it's a new pak, so going live needs a restart to load it (not `maplist rebuild`, see docs/server.md#maps) and then the gametype deploy, and until the pak is loaded `precache()` finds no page file and skips `G_PureFile`. v5 (2026-11-28) keeps the notice and adds the chat keys; it needs the same restart-then-deploy as v4. When the notice is no longer wanted, remove it in a new version. If players report a broken vote screen, check the next map change in `wfconsole.log` (`Vote for the next map`, `Offering basewf/jca_mapvote_v5.pk3`) and use `g_jca_mapvote_page 0` or `g_jca_mapvote 0` over rcon while fixing it. When a vote closes, `statsLog.mapVoted` logs a `mapvote` line (`choices`, `votes` per choice at close, `voters` = humans who could vote, `winner`); jazcash.com/jca/maps works out each map's popularity from them (votes it got / votes cast in the votes it was offered in).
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
    stats.as        StatsLogger: per-round/match stats, join/leave session lines (IP, userinfo), cvars lines (for
                    jazcash.com's smurf detection) and mapvote lines (map popularity) appended as JSON lines to stats/jca-events.jsonl
                    (consumed by ~/jazcash.com, see server/utils/jca/ingest.ts there). Round player fields for the Hall of
                    Fame: ks/ksw (fastest kill), air (Air Rocket! awards), cv (clutch size: enemies alive when they became
                    their team's last one alive, tracked by clutchCheck on every kill and every ROUND frame) and eb2
                    (Electrobolt shots killing 2+ enemies: EB kills by one player in the same frame, since EB pierces)
    utils.as        Warmup/countdown setup, formatFloat
    join-rules.as   SpawnGhosting (countdown ghost move), PingLimit (g_jca_maxping), HandicapBlock
    spawn-spread.as SpawnSpread: own spawn spot per player at the countdown, revives countdown telefrags
    vote-filter.as  SpectatorVoteFilter: non-voting spectators don't count towards callvotes
    teams.as        TeamManager: join override, 8v8 cap, join queue, skill-based team placement
    welcome.as      showWelcome: one-line welcome shown to each player on "enterGame" (every map load)
    vamp.as         VampMode: callvote vamp lifesteal, unrated while on
    anon.as         AnonMode: callvote anon, names shown as "Anonymous" (overwrites CS_PLAYERINFOS), displayName()
    server-title.as ServerTitle: sv_hostname = g_jca_hostname (+ " - Vamp" / " - Anon" while those are on)
    map-pool.as     syncMapPool: keeps g_map_pool (callvote map / servermaplist, only used while g_enforce_map_pool is 1;
                    it's 0 since 2026-11-28, so any installed map is votable) equal to g_maplist, and writes
                    stats/jca-maps.json (every installed map from ML_GetMapByNum, plus the g_maplist rotation) at
                    map load and when g_maplist changes, for jazcash.com/jca/maps (server/utils/jca/maps.ts there).
                    The script API has map names only, no titles (ML_GetMapByNum's AS wrapper drops the
                    "name\0title" second half), so the site reads titles from the paks itself
    live.as         LiveScoreboard: overwrites stats/jca-live.json every 2s with the current scoreboard
                    (jazcash.com/jca/live reads it, see server/utils/jca/live.ts there)
    hof-announce.as HallOfFameAnnouncer: prints new Hall of Fame medals that jazcash.com writes to
                    stats/jca-announce.txt (see server/utils/jca/award-announce.ts there)
    map-vote.as     MapVote: end-of-game vote on 3 maps (our own UI page with pictures), loads the winner
    flags.as        CountryFlags: scoreboard flag column from stats/jca-countries.txt (written by
                    jazcash.com, see server/utils/jca/countries.ts there)
    client-settings.as ClientSettings: reads players' client cvars once per connection (cvarcheck) and
                    logs a "cvars" stats line, for jazcash.com's smurf detection
server/           The live server's config files, deployed by scripts/deploy-config.sh. Paths mirror where they go:
  install/          -> ~/warfork/server/ (basewf/server.cfg; secrets are NOT here, see Deployment)
  home/             -> ~/.local/share/warfork-2.1/ (basewf/configs/server/gametypes/jca.cfg, basewf/maps/*.txt)
  systemd/          -> /etc/systemd/system/ (warfork.service, warfork.service.d/memory.conf)
assets/           Paks the server needs, deployed to ~/warfork/server/basewf by scripts/deploy.sh.
                  jca_flags_v2.pk3: flag images (scripts/build-flags.sh builds it)
                  jca_mapvote_v5.pk3: map vote page (scripts/build-mapvote-pak.sh builds it)
                  map_wfca1.pk3: the stock map wfca1 on its own (scripts/build-wfca1-pak.sh), because the stock
                  map pak data1_21pure.pk3 is off the server: only rotation maps (+ their texture paks) are installed (docs/server.md#maps)
  generic/, shared/, legacy/
                  Stock Warfork scripts, copied here for reference and IDE type resolution.
                  The live server loads its own copies from the game's pk3s, so editing these
                  here does NOT change server behaviour.
  as.predefined   Type stubs for the engine's script API (for the angel-lsp VS Code extension only, never loaded by the game)
ui/
  jca_mapvote.rml   The map vote's UI page (packed into the vote pak by scripts/build-mapvote-pak.sh)
scripts/
  deploy.sh         Deploy a commit's gametype to the live server (see Deployment)
  deploy-config.sh  Deploy a commit's server/ configs to the live server (see Deployment)
  compile-check.sh  Compile the gametype on a throwaway server (port 44490)
  rcon.py           rcon to the live server; `rcon.py who` says whether a restart is OK
  build-flags.sh    Builds assets/jca_flags_v*.pk3
  build-mapvote-pak.sh Builds assets/jca_mapvote_v*.pk3 (the vote page)
  build-wfca1-pak.sh Builds assets/map_wfca1.pk3 from the stock map pak
.claude/
  CLAUDE.md         This file: rules, system overview, gametype internals
  docs/server.md    Server operations: paths, service, configs, rcon, deploys, data files
```

`as.predefined` is also the best quick reference for which engine API calls exist. The script API is limited: for example there is `pow()` but no `exp()`, and `String`/`Dictionary`/`array<T>`/`Cvar` are engine types. Its header links to the upstream sources: github.com/TeamForbiddenLLC/warfork-qfusion and the warforkwiki "Gametype Scripting" page.

`.vscode/` recommends the `sashi0034.angel-lsp` extension. `implicitMutualInclusion` is on because, like the game, all files share one global namespace with no includes.

## Conventions and gotchas

- All files compile into one module in the order given in `jca.gt`. Globals declared anywhere are visible everywhere. **If you add a new `.as` file, add it to `jca.gt`**, otherwise it isn't loaded.
- Colour codes in strings: `^1` red, `^2` green, and so on (see `shared/constants.as` `S_COLOR_*`).
- Never put a `"` in a `G_ConfigString` value. The server sends configstrings quoted, so an extra quote breaks every client's parsing ("configstring > MAX_CONFIGSTRINGS") and nobody can connect. For an empty-looking scoreboard title use a bare colour code like `^7`.
- Players are identified for ratings by `client.getUserInfoKey("steam_id")`. Bots and players without a Steam ID aren't rated.
- `/test.as` is gitignored (scratch file).
- Compile errors only show up when the gametype loads, so run `scripts/compile-check.sh` (a throwaway server, ~20s) before every deploy, and check API signatures in `as.predefined`.

## Deployment (this machine)

Full details, paths and history: [docs/server.md](docs/server.md). The essentials:

- Deploy with `scripts/deploy.sh [<commit>]` (default HEAD; `--dry-run` previews). It deploys the commit's files, never the working tree, so commit first. Rolling back is `scripts/deploy.sh <older-commit>`; the `deployed` tag marks what's live. A plain deploy doesn't interrupt anyone (it takes effect at the next map load) but still changes the live server, so ask Jazcash before running it.
- Server configs are in `server/` and deploy with `scripts/deploy-config.sh [--dry-run] [<commit>]`: same commit-only, drift check and rollback rules, tag `deployed-config`. It never restarts; changes to server.cfg or the systemd unit wait for a restart that's OK by `scripts/rcon.py who`. **Secrets (`rcon_password`, `password`) are never in git**: they're in the server-only, gitignored `~/warfork/server/basewf/server-secrets.cfg`, which server.cfg execs. Never print it or copy it into the repo. Details: [docs/server.md](docs/server.md#deploying-config).
- Restarting (`sudo systemctl restart warfork`) or forcing a map change disconnects or interrupts players: only when `scripts/rcon.py who` says it's OK (empty, or only Jazcash), or Jazcash has explicitly said so.
- Compile-check with `scripts/compile-check.sh` before deploying, and check `wfconsole.log` after the next map load.
- `scripts/rcon.py <command>` for live cvar changes; it reads the rcon password itself (never print it).
- Live player data: `stats/jca-events.jsonl` (append-only, never rewrite; bump `STATS_VERSION` and update the ingester if the format changes) and `ratings/jca.txt` (`<steam_id> <mu> <sigma> <rounds> <name>`; don't delete or overwrite without asking).

# Useful links

Warfork Gametypes: https://github.com/Warfork/warfork-gametypes
Warfork Engine: https://github.com/Warfork/warfork-qfusion

**Engine source is already checked out locally at `~/warfork/engine-src`** (a full git clone of github.com/TeamForbiddenLLC/warfork-qfusion, ~3.5GB, on the main disk). Server-side game code (callvotes, svcmds like mute/ban, client commands) is in `source/game/`. Grep it there and `git -C ~/warfork/engine-src pull` if it needs to be newer. Don't clone the engine again, and never into `/tmp`: that's a ~960MB RAM disk that a clone fills completely. The server's build commit is in `~/warfork/server/commit.txt`; it isn't in this checkout's history, so the checkout may not match the running build exactly.