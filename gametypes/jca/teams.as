// Team assignment: player cap, join queue and skill-based placement.
//
// The engine's "join", "enterqueue" and "leavequeue" commands are replaced by this file
// (registering an existing command name from script routes it to GT_Command instead; the
// engine re-registers its own commands on every map load, so this can't leak into other
// gametypes). The engine's own challengers queue only runs between matches, which is no use
// for a team gametype, so the queue lives here.
//
// - At most g_teams_maxplayers per team (8 = 8v8). Spectators are unlimited (sv_maxclients).
// - A spectator who joins while both teams are full goes into a first-come first-served
//   queue, and is put in as soon as a slot frees up. Mid-round they wait as a ghost for the
//   next round, like any other mid-round join.
// - Joiners go to the team with fewer players, or if equal, the one with less total skill
//   (sum of rating mu), so the newcomer goes where they help the most.
// - g_jca_autoteam 1 (default): players can't pick a team, and can only switch if it makes
//   the teams fairer (switchHelps). Between rounds the
//   bigger team gives a player to the smaller one if they differ by 2 or more. 0 lets
//   players pick a team (still subject to the cap and g_teams_allow_uneven).
// - Newcomers: roundsPlayed counts the rounds each player has started on a team since
//   they last joined from spectator (team switches don't reset it). Mid-game automatic
//   balancing (ratings.balanceNewcomers, evenTeams) only moves players with fewer than
//   AUTOBALANCE_NEWCOMER_ROUNDS, so established teams stay together until a new game or
//   callvote rebalance (both of which mark everyone as settled).
// - Our own bot (isHouseBot) leaves as soon as a second human joins. Joiners are placed as if it
//   weren't there, so the second human takes its side and its team isn't left empty, which would
//   make the engine abort the match and change the map. houseBotLeft() is the fallback.

Cvar g_jca_autoteam = Cvar("g_jca_autoteam", "1", 0);
Cvar g_teams_maxplayers = Cvar("g_teams_maxplayers", "0", 0);     // engine cvar, set in jca.cfg
Cvar g_teams_allow_uneven = Cvar("g_teams_allow_uneven", "1", 0); // engine cvar, set in jca.cfg

class TeamManager {
    array<int> queue; // playerNums, front is next in
    array<int> roundsPlayed; // by playerNum
    array<int> swappedRound; // by playerNum: caRound.numRounds when last auto-swapped

    TeamManager() {
        // fixed size: maxClients may not be set yet when globals are constructed
        this.roundsPlayed.resize(256);
        this.swappedRound.resize(256);
        for (uint i = 0; i < this.roundsPlayed.length(); i++) {
            this.roundsPlayed[i] = 0;
            this.swappedRound[i] = -AUTOSWAP_COOLDOWN_ROUNDS;
        }
    }

    bool canSwap(Client@ client) {
        return caRound.numRounds - this.swappedRound[uint(client.playerNum)] >= AUTOSWAP_COOLDOWN_ROUNDS;
    }

    void markSwapped(Client@ client) {
        this.swappedRound[uint(client.playerNum)] = caRound.numRounds;
    }

    bool isNewcomer(Client@ client) {
        return this.roundsPlayed[uint(client.playerNum)] < AUTOBALANCE_NEWCOMER_ROUNDS;
    }

    // a player joined a team from spectator (or the slot changed hands)
    void resetNewcomer(Client@ client) {
        this.roundsPlayed[uint(client.playerNum)] = 0;
        this.swappedRound[uint(client.playerNum)] = -AUTOSWAP_COOLDOWN_ROUNDS;
    }

    // after a full balance: nobody counts as a newcomer any more, and swap cooldowns end
    // (numRounds restarts at a new game)
    void settleAll() {
        for (uint i = 0; i < this.swappedRound.length(); i++) {
            this.swappedRound[i] = -AUTOSWAP_COOLDOWN_ROUNDS;
        }
        for (int t = TEAM_ALPHA; t <= TEAM_BETA; t++) {
            Team@ team = @G_GetTeam(t);
            for (int j = 0; @team.ent(j) != null; j++) {
                if (@team.ent(j).client != null) {
                    this.roundsPlayed[uint(team.ent(j).client.playerNum)] = AUTOBALANCE_NEWCOMER_ROUNDS;
                }
            }
        }
    }

    // a round went live: everyone alive on a team played one more round
    void roundStarted() {
        for (int t = TEAM_ALPHA; t <= TEAM_BETA; t++) {
            Team@ team = @G_GetTeam(t);
            for (int j = 0; @team.ent(j) != null; j++) {
                Entity@ ent = @team.ent(j);
                if (@ent.client != null && !ent.isGhosting() && this.roundsPlayed[uint(ent.playerNum)] < 1000) {
                    this.roundsPlayed[uint(ent.playerNum)]++;
                }
            }
        }
    }

    int maxPerTeam() {
        int cap = g_teams_maxplayers.integer;
        return (cap > 0) ? cap : maxClients;
    }

    int count(int team) {
        return G_GetTeam(team).numPlayers;
    }

    int houseBots(int team) {
        int n = 0;
        Team@ t = @G_GetTeam(team);
        for (int j = 0; @t.ent(j) != null; j++) {
            if (isHouseBot(t.ent(j).client)) {
                n++;
            }
        }
        return n;
    }

    double teamMu(int team) {
        double total = 0;
        Team@ t = @G_GetTeam(team);
        for (int j = 0; @t.ent(j) != null; j++) {
            if (@t.ent(j).client != null) {
                total += ratings.muOf(t.ent(j).client);
            }
        }
        return total;
    }

    double teamSigmaSq(int team) {
        double total = 0;
        Team@ t = @G_GetTeam(team);
        for (int j = 0; @t.ent(j) != null; j++) {
            if (@t.ent(j).client != null) {
                total += ratings.sigmaSqOf(t.ent(j).client);
            }
        }
        return total;
    }

    // How far the predicted alpha win chance is from 50%, optionally with `mover` moved
    // from their team to the other one. Empty teams count as maximally unfair.
    double unfairness(Client@ mover) {
        double muA = this.teamMu(TEAM_ALPHA);
        double muB = this.teamMu(TEAM_BETA);
        double sA = this.teamSigmaSq(TEAM_ALPHA);
        double sB = this.teamSigmaSq(TEAM_BETA);
        if (@mover != null) {
            double mu = ratings.muOf(mover);
            double s = ratings.sigmaSqOf(mover);
            if (mover.team == TEAM_ALPHA) {
                muA -= mu; sA -= s; muB += mu; sB += s;
            } else {
                muB -= mu; sB -= s; muA += mu; sA += s;
            }
        }
        if (sA <= 0.0001 || sB <= 0.0001) {
            return 0.5;
        }
        return abs(ratings.winChance(muA, sA, muB, sB) - 0.5);
    }

    // With autoteam on, a player may still switch sides if it makes the game fairer:
    // it closes a size gap, or (sizes staying within one) it brings the predicted win
    // chance closer to 50%. This lets players fix lopsided teams themselves mid-round
    // instead of waiting for evenTeams at the next countdown.
    bool switchHelps(Client@ client, int team, bool announce) {
        int own = client.team;
        int ownCount = this.count(own);
        int targetCount = this.count(team);
        int gapBefore = abs(ownCount - targetCount);
        int gapAfter = abs((ownCount - 1) - (targetCount + 1));

        bool helps;
        if (targetCount + 1 > this.maxPerTeam() || gapAfter > 1) {
            helps = false;
        } else if (gapAfter < gapBefore) {
            helps = true;
        } else {
            // at least one percentage point better, so nobody flips back and forth
            helps = this.unfairness(client) < this.unfairness(null) - 0.01;
        }

        if (!helps && announce) {
            client.printMessage("Teams are picked automatically to keep them balanced, and switching to "
                + G_GetTeam(team).name + S_COLOR_WHITE + " wouldn't make them fairer. Type "
                + S_COLOR_YELLOW + "spec" + S_COLOR_WHITE + " to stop playing.\n");
        }
        return helps;
    }

    // Best team for a new player, or -1 if both are full.
    int pickTeam() {
        int cap = this.maxPerTeam();
        int a = this.count(TEAM_ALPHA);
        int b = this.count(TEAM_BETA);

        if (a >= cap && b >= cap) {
            return -1;
        }
        if (a >= cap) {
            return TEAM_BETA;
        }
        if (b >= cap) {
            return TEAM_ALPHA;
        }
        int humansA = a - this.houseBots(TEAM_ALPHA);
        int humansB = b - this.houseBots(TEAM_BETA);
        if (humansA != humansB) {
            return (humansA < humansB) ? TEAM_ALPHA : TEAM_BETA;
        }
        if (a != b) {
            return (a < b) ? TEAM_ALPHA : TEAM_BETA;
        }

        double muA = this.teamMu(TEAM_ALPHA);
        double muB = this.teamMu(TEAM_BETA);
        if (muA < muB - 0.0001) {
            return TEAM_ALPHA;
        }
        if (muB < muA - 0.0001) {
            return TEAM_BETA;
        }
        return ((rand() & 1) == 0) ? TEAM_ALPHA : TEAM_BETA;
    }

    // Whether a player may choose to move to `team` (g_jca_autoteam 0 only).
    bool canChoose(Client@ client, int team, bool announce) {
        int joining = this.count(team) + 1;
        if (joining > this.maxPerTeam()) {
            if (announce) {
                client.printMessage("Team " + G_GetTeam(team).name + S_COLOR_WHITE + " is full\n");
            }
            return false;
        }

        if (g_teams_allow_uneven.integer == 0) {
            int other = (team == TEAM_ALPHA) ? TEAM_BETA : TEAM_ALPHA;
            int otherCount = this.count(other);
            if (client.team == other) {
                otherCount--;
            }
            if (joining > otherCount + 1) {
                if (announce) {
                    client.printMessage("Can't join " + G_GetTeam(team).name + S_COLOR_WHITE + ": teams would be uneven\n");
                }
                return false;
            }
        }

        return true;
    }

    bool pingAllowed(Client@ client) {
        if (g_jca_maxping.integer <= 0 || client.isBot() || client.ping <= g_jca_maxping.integer) {
            return true;
        }
        client.printMessage(S_COLOR_YELLOW + "Your ping (" + client.ping + ") is above this server's limit of "
            + g_jca_maxping.integer + ". You can still spectate.\n");
        return false;
    }

    // Puts a player on a team. During the countdown they spawn straight away and play
    // the coming round; at any other point of a match they wait as a ghost for the next one.
    void put(Client@ client, int team) {
        bool ghost = match.getState() == MATCH_STATE_PLAYTIME && caRound.state != CA_ROUNDSTATE_PREROUND;
        client.team = team;
        client.respawn(ghost);
        if (ghost) {
            // like the engine's join: the HOLD spawn queue (with deadcam) puts them in a
            // teammate chasecam instead of leaving them in freecam
            client.getEnt().spawnqueueAdd();
        }
        G_PrintMsg(null, displayName(client) + S_COLOR_WHITE + " joined the " + G_GetTeam(team).name + S_COLOR_WHITE + " team.\n");
    }

    int queuePosition(Client@ client) {
        return this.queue.find(client.playerNum);
    }

    void tellPosition(Client@ client, int pos) {
        String msg = "You are " + S_COLOR_YELLOW + "#" + (pos + 1) + S_COLOR_WHITE + " in the queue to play";
        client.printMessage(msg + ". Type " + S_COLOR_YELLOW + "leavequeue" + S_COLOR_WHITE + " to leave it.\n");
        G_CenterPrintMsg(client.getEnt(), msg);
    }

    void tellAllPositions() {
        for (uint i = 0; i < this.queue.length(); i++) {
            this.tellPosition(G_GetClient(this.queue[i]), int(i));
        }
    }

    void enqueue(Client@ client) {
        if (this.queuePosition(client) < 0) {
            this.queue.insertLast(client.playerNum);
        }
        this.tellPosition(client, this.queuePosition(client));
    }

    void leaveQueue(Client@ client, bool announce) {
        int pos = this.queuePosition(client);
        if (pos < 0) {
            if (announce) {
                client.printMessage("You are not in the queue.\n");
            }
            return;
        }
        this.queue.removeAt(uint(pos));
        if (announce) {
            client.printMessage("You left the queue.\n");
        }
        // everyone behind them moved up
        for (uint i = uint(pos); i < this.queue.length(); i++) {
            this.tellPosition(G_GetClient(this.queue[i]), int(i));
        }
    }

    void moveToSpectator(Client@ client) {
        this.leaveQueue(client, false);
        if (client.team == TEAM_SPECTATOR) {
            client.printMessage("You are already a spectator.\n");
            return;
        }
        client.team = TEAM_SPECTATOR;
        client.respawn(true);
        G_PrintMsg(null, displayName(client) + S_COLOR_WHITE + " is now spectating.\n");
    }

    int teamFromName(const String &in name) {
        String n = name.tolower();
        if (n == "spec" || n == "spectator" || n == "spectators") {
            return TEAM_SPECTATOR;
        }
        for (int t = TEAM_ALPHA; t <= TEAM_BETA; t++) {
            Team@ team = @G_GetTeam(t);
            if (n == team.name.removeColorTokens().tolower() || n == team.defaultName.tolower()) {
                return t;
            }
        }
        if (n == "alpha") {
            return TEAM_ALPHA;
        }
        if (n == "beta") {
            return TEAM_BETA;
        }
        return -1;
    }

    // "join" / "join <team>" / "enterqueue"
    void cmdJoin(Client@ client, const String &in argsString) {
        if (cameraDirector.isBroadcaster(client)) {
            return; // the livestream camera and local TV relays only spectate (camera.as)
        }
        String arg = argsString.getToken(0);
        int requested = -1;
        if (!arg.empty()) {
            requested = this.teamFromName(arg);
            if (requested < 0) {
                client.printMessage("No such team.\n");
                return;
            }
            if (requested == TEAM_SPECTATOR) {
                this.moveToSpectator(client);
                return;
            }
        }

        if (match.getState() > MATCH_STATE_PLAYTIME) {
            client.printMessage("Can't join at this moment.\n");
            return;
        }

        bool autoteam = g_jca_autoteam.integer != 0;

        // already playing: a deliberate team switch. With autoteam, only one that makes the
        // teams fairer, and a plain "join" (e.g. the team menu) means the other team.
        if (client.team >= TEAM_ALPHA) {
            if (autoteam) {
                int other = (client.team == TEAM_ALPHA) ? TEAM_BETA : TEAM_ALPHA;
                if (requested >= 0 && requested == client.team) {
                    client.printMessage("You are already in the " + G_GetTeam(client.team).name + S_COLOR_WHITE + " team.\n");
                    return;
                }
                if (this.switchHelps(client, other, true)) {
                    this.put(client, other);
                }
                return;
            }
            if (requested < 0 || requested == client.team) {
                client.printMessage("You are already in the " + G_GetTeam(client.team).name + S_COLOR_WHITE + " team.\n");
                return;
            }
            if (this.canChoose(client, requested, true)) {
                this.put(client, requested);
            }
            return;
        }

        if (!this.pingAllowed(client)) {
            this.leaveQueue(client, false);
            return;
        }

        // nobody skips the queue: if people are waiting, get in line behind them
        if (this.queuePosition(client) >= 0 || this.queue.length() > 0) {
            this.enqueue(client);
            return;
        }

        int team = this.pickTeam();
        if (team < 0) {
            this.enqueue(client);
            return;
        }

        if (autoteam) {
            if (requested >= 0 && requested != team) {
                client.printMessage("Teams are picked automatically to keep them balanced.\n");
            }
        } else if (requested >= 0 && this.canChoose(client, requested, true)) {
            team = requested;
        }

        this.put(client, team);
    }

    // a client connected or disconnected: their slot number can be reused
    void clientChanged(Client@ client) {
        if (@client != null) {
            this.leaveQueue(client, false);
            this.resetNewcomer(client);
        }
    }

    // Our bot disconnected (it is off its team by now). If that left one team empty and two or more
    // players on the other, move the newest one over, or the engine aborts the match on its next check.
    void houseBotLeft() {
        int a = this.count(TEAM_ALPHA);
        int b = this.count(TEAM_BETA);
        if (g_jca_autoteam.integer == 0 || match.getState() > MATCH_STATE_PLAYTIME || (a > 0 && b > 0) || a + b < 2) {
            return;
        }

        Client@ newest = null;
        Team@ team = @G_GetTeam((a > 0) ? TEAM_ALPHA : TEAM_BETA);
        for (int j = 0; @team.ent(j) != null; j++) {
            Client@ client = @team.ent(j).client;
            if (@client != null && (@newest == null
                || this.roundsPlayed[uint(client.playerNum)] < this.roundsPlayed[uint(newest.playerNum)])) {
                @newest = @client;
            }
        }
        if (@newest != null) {
            this.put(newest, (a > 0) ? TEAM_BETA : TEAM_ALPHA);
        }
    }

    // every frame: fill free slots from the front of the queue
    void think() {
        bool changed = false;

        // drop anyone who left, or got onto a team some other way
        for (int i = int(this.queue.length()) - 1; i >= 0; i--) {
            Client@ client = @G_GetClient(this.queue[uint(i)]);
            if (client.state() < CS_SPAWNED || client.team != TEAM_SPECTATOR) {
                this.queue.removeAt(uint(i));
                changed = true;
            }
        }

        if (match.getState() <= MATCH_STATE_PLAYTIME) {
            while (this.queue.length() > 0) {
                int team = this.pickTeam();
                if (team < 0) {
                    break;
                }
                Client@ client = @G_GetClient(this.queue[0]);
                this.queue.removeAt(0);
                changed = true;
                if (this.pingAllowed(client)) {
                    this.put(client, team);
                }
            }
        }

        if (changed) {
            this.tellAllPositions();
        }
    }

    // Called at the start of each round's countdown (before everyone is respawned). If
    // players left and the queue couldn't refill the gap, move players from the bigger
    // team to the smaller one until the sizes differ by at most one, each time picking
    // whoever leaves the total skill closest, from the newcomers if the bigger team has any.
    void evenTeams() {
        if (g_jca_autoteam.integer == 0) {
            return;
        }

        for (int guard = 0; guard < maxClients; guard++) {
            int a = this.count(TEAM_ALPHA);
            int b = this.count(TEAM_BETA);
            if (abs(a - b) < 2) {
                return;
            }

            int big = (a > b) ? TEAM_ALPHA : TEAM_BETA;
            int small = (a > b) ? TEAM_BETA : TEAM_ALPHA;
            double muBig = this.teamMu(big);
            double muSmall = this.teamMu(small);

            Client@ best = null;
            double bestDiff = -1;
            bool bestNewcomer = false;
            Team@ team = @G_GetTeam(big);
            for (int j = 0; @team.ent(j) != null; j++) {
                Client@ client = @team.ent(j).client;
                if (@client == null) {
                    continue;
                }
                bool newcomer = this.isNewcomer(client);
                if (bestNewcomer && !newcomer) {
                    continue;
                }
                double mu = ratings.muOf(client);
                double diff = abs((muBig - mu) - (muSmall + mu));
                if (bestDiff < 0 || diff < bestDiff || (newcomer && !bestNewcomer)) {
                    bestDiff = diff;
                    bestNewcomer = newcomer;
                    @best = @client;
                }
            }

            if (@best == null) {
                return;
            }

            best.team = small;
            best.respawn(true); // the countdown respawns everyone on a team right after this
            G_PrintMsg(null, displayName(best) + S_COLOR_WHITE + " was moved to " + G_GetTeam(small).name
                + S_COLOR_WHITE + " to even the teams.\n");
        }
    }
}

TeamManager teamManager;
