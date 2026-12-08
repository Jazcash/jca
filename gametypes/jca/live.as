// Live scoreboard snapshot for jazcash.com/jca/live.
//
// Every LIVE_INTERVAL_MS the current scoreboard is built, and written (overwritten, not appended) to
// LIVE_FILE as one JSON object when it changed or LIVE_HEARTBEAT_MS has passed. The site pushes each new
// snapshot to the page as it lands, in step with the browser viewer, which plays with almost no delay.
// It treats a snapshot older than a few heartbeats as "server offline", so nothing needs clearing when
// the gametype unloads.
//
// Format (v = LIVE_VERSION):
//   v, t (unix seconds), server, map, matchState ("warmup" | "countdown" | "playtime" | "postmatch"),
//   roundState ("none" | "countdown" | "round" | "finished" | "post"), round (rounds started this match),
//   roundTimeMs (time into the current round, 0 outside ROUND), vamp (g_jca_vamp percent),
//   anon (g_jca_anon mode 0-3; hidden players have name "Anonymous" (blank in game), id "", and skill is "-" for everyone),
//   maxPerTeam (g_teams_maxplayers), camera (the livestream camera client is connected, camera.as),
//   follow (playerNum the camera director picks: the best living player, -1 for none; camera.as),
//   cameraJoined (unix time the camera last entered the game, 0 if not this map; camera.sh uses it),
//   teams[]: team (2 alpha, 3 beta), name, score, ping, players[]
//   specs[]: name, id, ping, queue (position in the join queue from 1, 0 if not queued), bot
//   players[]: name (with ^colour codes), id (steam id, "" for bots/no Steam), score, k, d, a, dg, dr,
//              mvp, skill (in-game Skill column without colour codes, "-" if unrated), ping, alive,
//              ready, bot, cam (the camera director's pick: the livestream camera follows them when connected),
//              num (playerNum: the browser viewer at jca/live switches its view to a player by it)
//   The camera itself is left out of specs[].

const String LIVE_FILE = "stats/jca-live.json";
const int LIVE_VERSION = 1;
const uint LIVE_INTERVAL_MS = 100;
const uint LIVE_HEARTBEAT_MS = 2000;

class LiveScoreboard {
    uint lastBuild = 0;
    uint lastWrite = 0;
    String lastSnapshot = "";

    void think() {
        if (this.lastBuild != 0 && realTime - this.lastBuild < LIVE_INTERVAL_MS) {
            return;
        }
        this.lastBuild = realTime == 0 ? 1 : realTime;
        String snapshot = this.snapshot();
        if (snapshot == this.lastSnapshot && realTime - this.lastWrite < LIVE_HEARTBEAT_MS) {
            return;
        }
        this.lastSnapshot = snapshot;
        this.lastWrite = this.lastBuild;
        G_WriteFile(LIVE_FILE, snapshot);
    }

    String matchStateName() {
        switch (match.getState()) {
        case MATCH_STATE_WARMUP: return "warmup";
        case MATCH_STATE_COUNTDOWN: return "countdown";
        case MATCH_STATE_PLAYTIME: return "playtime";
        }
        return "postmatch";
    }

    String roundStateName() {
        switch (caRound.state) {
        case CA_ROUNDSTATE_PREROUND: return "countdown";
        case CA_ROUNDSTATE_ROUND: return "round";
        case CA_ROUNDSTATE_ROUNDFINISHED: return "finished";
        case CA_ROUNDSTATE_POSTROUND: return "post";
        }
        return "none";
    }

    String playerJson(Entity@ ent) {
        Client@ client = ent.client;
        int dg = statsCarry.damageGiven(client);
        int dr = statsCarry.damageTaken(client);
        bool hidden = anon.hides(client);
        return "{\"name\":" + jsonString(displayName(client))
            + ",\"id\":" + jsonString(client.isBot() || hidden ? "" : client.getUserInfoKey("steam_id"))
            + ",\"score\":" + client.stats.score
            + ",\"k\":" + statsCarry.frags(client)
            + ",\"d\":" + statsCarry.deaths(client)
            + ",\"a\":" + assists.get(ent.playerNum)
            + ",\"dg\":" + dg
            + ",\"dr\":" + dr
            + ",\"mvp\":" + mvp.get(ent.playerNum)
            + ",\"skill\":" + jsonString(anon.enabled() ? "-" : ratings.scoreboardValue(client).removeColorTokens())
            + ",\"ping\":" + client.ping
            + ",\"alive\":" + jsonBool(!ent.isGhosting())
            + ",\"ready\":" + jsonBool(client.isReady())
            + ",\"bot\":" + jsonBool(client.isBot())
            + ",\"cam\":" + jsonBool(cameraDirector.target == client.playerNum)
            + ",\"num\":" + client.playerNum
            + "}";
    }

    String snapshot() {
        Cvar hostname("sv_hostname", "", 0);
        Cvar mapname("mapname", "", 0);
        Cvar serverId("g_jca_server_id", "", 0);
        Cvar maxPerTeam("g_teams_maxplayers", "0", 0);

        uint roundTime = 0;
        if (caRound.state == CA_ROUNDSTATE_ROUND && levelTime > caRound.roundStateStartTime) {
            roundTime = levelTime - caRound.roundStateStartTime;
        }

        String teams = "";
        for (int t = TEAM_ALPHA; t <= TEAM_BETA; t++) {
            Team@ team = @G_GetTeam(t);
            String players = "";
            for (int i = 0; @team.ent(i) != null; i++) {
                players += (players.empty() ? "" : ",") + this.playerJson(team.ent(i));
            }
            teams += (teams.empty() ? "" : ",") + "{\"team\":" + t
                + ",\"name\":" + jsonString(team.name)
                + ",\"score\":" + team.stats.score
                + ",\"ping\":" + team.ping
                + ",\"players\":[" + players + "]}";
        }

        String specs = "";
        Team@ spec = @G_GetTeam(TEAM_SPECTATOR);
        for (int i = 0; @spec.ent(i) != null; i++) {
            Client@ client = spec.ent(i).client;
            if (cameraDirector.isBroadcaster(client)) {
                continue;
            }
            specs += (specs.empty() ? "" : ",") + "{\"name\":" + jsonString(displayName(client))
                + ",\"id\":" + jsonString(client.isBot() || anon.hides(client) ? "" : client.getUserInfoKey("steam_id"))
                + ",\"ping\":" + client.ping
                + ",\"queue\":" + (teamManager.queuePosition(client) + 1)
                + ",\"bot\":" + jsonBool(client.isBot())
                + "}";
        }

        return "{\"v\":" + LIVE_VERSION
            + ",\"t\":" + statsNow()
            + ",\"server\":" + jsonString(hostname.string)
            + ",\"srv\":" + jsonString(serverId.string)
            + ",\"map\":" + jsonString(mapname.string)
            + ",\"matchState\":\"" + this.matchStateName() + "\""
            + ",\"roundState\":\"" + this.roundStateName() + "\""
            + ",\"round\":" + caRound.numRounds
            + ",\"roundTimeMs\":" + roundTime
            + ",\"vamp\":" + g_jca_vamp.integer
            + ",\"anon\":" + anon.mode()
            + ",\"maxPerTeam\":" + maxPerTeam.integer
            + ",\"camera\":" + jsonBool(@cameraDirector.camera() != null)
            + ",\"follow\":" + cameraDirector.target
            + ",\"cameraJoined\":" + (cameraDirector.joinedAt.empty() ? "0" : cameraDirector.joinedAt)
            + ",\"teams\":[" + teams + "]"
            + ",\"specs\":[" + specs + "]}\n";
    }
}

LiveScoreboard liveScoreboard;
