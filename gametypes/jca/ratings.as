// Player skill ratings using the Weng-Lin Bayesian approximation (Bradley-Terry
// full-pairing model, as used by OpenSkill). Every player has a skill estimate
// (mu) and an uncertainty (sigma). Ratings are updated once per round from the
// round result, so players can join and leave at any time.
//
// Ratings persist in a flat text file, one player per line:
//   <steam_id> <mu> <sigma> <rounds> <last known name>

const String RATINGS_FILE = "ratings/jca.txt";

// Ratings from every JCA server (README "Multiple servers"): jazcash.com writes each player's latest rating from
// any server here, in RATINGS_FILE's format, and this server's agent copies it down. mergeHub() takes a player's
// line when its <rounds> is higher than ours: a rated round adds one to it on whichever server it's played on, and
// nobody plays on two servers at once, so the higher count is the newer rating. Checked at map load and at the
// start of every round.
const String HUB_RATINGS_FILE = "ratings/jca-hub.txt";

const double RATING_MU = 25.0;
const double RATING_SIGMA = RATING_MU / 3.0;
// Per-round performance noise: the bigger it is, the closer to 50% every prediction is
// (and the smaller each round's rating change). It was RATING_MU / 6 (the OpenSkill default)
// until 2026-12-09, when 7,956 logged rounds showed the predictions were overconfident
// (favourites called at 75-90% won 5-6 points less often than that). Refitting it on those
// rounds' own pre-round ratings put the best value at about 6.4; RATING_MU / 4 is just under.
const double RATING_BETA = RATING_MU / 4.0;
const double RATING_TAU = RATING_MU / 300.0;   // added uncertainty per round, stops ratings freezing
const double RATING_KAPPA = 0.0001;            // lower bound on sigma shrink factor

// Displayed rating is the conservative estimate (mu - 3 sigma: the player is
// very likely at least this good), shifted so a brand new player shows 0:
//
//   ((mu - 3 sigma) - (baseline - 3 RATING_SIGMA)) * RATING_DISPLAY_SCALE
//
// baseline is the average mu of all rated players. New players start at 0 and
// climb as the system becomes confident in them; an established average player
// sits around 80. Only very weak players go negative.
//
// Team strength is the sum of player mu, so in uneven rounds (3v2) the average
// mu effectively becomes "how much an extra player is worth" and the whole
// population drifts until that matches reality. Displaying relative to the
// average, and starting new players at the average, cancels that drift out.
const double RATING_DISPLAY_SCALE = 4.0;

const double RATING_CONSERVATIVE_SIGMAS = 3.0;

// Scales every update (mu change and sigma shrink). Rounds are short and noisy,
// so each one should move ratings less than a whole match would.
const double RATING_UPDATE_WEIGHT = 0.5;

// Rounds are only rated when both teams started with at least this many players
// (2v2, 2v3, ...). 1v1 and 1vN rounds are too easy to farm, e.g. against an AFK opponent.
const int RATING_MIN_TEAM_SIZE = 2;

const double RATING_E = 2.718281828459045; // the script API has pow() but no exp()

// Automatic balancing when the predicted win chances at the start of a round's countdown
// are more than this many percentage points apart (30 = worse than 65% - 35%). 0 = off.
// Teams are fully balanced when a new game starts (unless this is 0), and by callvote
// rebalance. Mid-game, so teams stay the same for the whole game, the automatic balance
// only moves newcomers: players who joined from spectator less than
// AUTOBALANCE_NEWCOMER_ROUNDS rounds ago (see TeamManager). If moving them can't help,
// the teams stay as they are and chat suggests callvote rebalance (except in a 1v1).
Cvar g_jca_autobalance = Cvar("g_jca_autobalance", "30", 0);

const int AUTOBALANCE_NEWCOMER_ROUNDS = 3;
const double AUTOBALANCE_TIE_POINTS = 4.0;      // splits this close count as equally fair: fewer moves wins
const double AUTOBALANCE_MIN_GAIN_POINTS = 5.0; // don't move anyone for less improvement than this
const uint AUTOBALANCE_MAX_MOVABLE = 10;        // search limit (2^10 splits)

// Lopsided games: one settled pair may swap teams (see balanceNewcomers).
const double AUTOSWAP_TRIGGER_POINTS = 60.0; // 80% - 20% or worse
const double AUTOSWAP_TARGET_POINTS = 35.0;  // only if it gets to 67.5% - 32.5% or better
// (was 20, i.e. 60%: in a 3v3 at 97% the best swap reached 67% and was refused, 2026-11-30)
const double AUTOSWAP_MIN_CUT = 0.5;         // ...or if it at least halves the gap (2026-12-02: a 3v4 at
// 95% stayed that way because the best swap reached 67.65%, just short of the target)
const int AUTOSWAP_COOLDOWN_ROUNDS = 0;      // a swapped player isn't swapped again for this many rounds
// (0 = no cooldown: Jazcash is testing without it since 2026-12-01; it was 10)

// Even more lopsided games with uneven team sizes: one settled player may move from the
// bigger team to the smaller one (4v3 -> 3v4), with the same fairness tests as a swap.
// 2026-12-05, Jazcash: a 4v3 at 97% stayed that way because the best swap reached 79%,
// while moving one player alone would have made it 58%. Only at 90%+ (Jazcash's choice).
const double AUTOMOVE_TRIGGER_POINTS = 80.0; // 90% - 10% or worse

class PlayerRating {
    String steamId;
    String name;
    double mu;
    double sigma;
    int rounds;

    PlayerRating() {
        this.mu = RATING_MU;
        this.sigma = RATING_SIGMA;
        this.rounds = 0;
    }
}

// One participant of the round being played, captured when the round starts.
class RoundParticipant {
    int team;
    PlayerRating@ rating; // null for players without a steam id (unrated)
    Client@ client;       // only used for the end-of-round console message
}

class RatingSystem {
    array<PlayerRating@> players;
    Dictionary index; // steamId -> position in players
    array<RoundParticipant@> participants;
    double baseline; // average mu, recalculated on load so values stay stable during a map
    String hubSeen;  // HUB_RATINGS_FILE as last merged, so an unchanged file is skipped

    // Outcome of the last roundFinished(), for the stats log.
    double lastWinChance; // alpha's predicted win chance, -1 if not computed
    bool lastRated;       // ratings actually changed

    RatingSystem() {
        this.baseline = RATING_MU;
        this.lastWinChance = -1;
        this.lastRated = false;
    }

    int displayValue(PlayerRating@ r) {
        return rint(this.exactDisplayValue(r));
    }

    // displayValue before rounding, for showing a round's change to one decimal place.
    double exactDisplayValue(PlayerRating@ r) {
        double conservative = r.mu - RATING_CONSERVATIVE_SIGMAS * r.sigma;
        double newPlayer = this.baseline - RATING_CONSERVATIVE_SIGMAS * RATING_SIGMA;
        return (conservative - newPlayer) * RATING_DISPLAY_SCALE;
    }

    // A rating change as "+0.3" / "-1.2" (always signed, one decimal place).
    String formatChange(double change) {
        int tenths = rint(change * 10.0);
        String sign = "+";
        if (tenths < 0) {
            sign = "-";
            tenths = -tenths;
        }
        return sign + (tenths / 10) + "." + (tenths % 10);
    }

    // Best skill estimate for a client; unrated clients count as average.
    double muOf(Client@ client) {
        PlayerRating@ r = this.find(this.steamIdOf(client));
        return (@r == null) ? this.baseline : r.mu;
    }

    double sigmaSqOf(Client@ client) {
        PlayerRating@ r = this.find(this.steamIdOf(client));
        double sigma = (@r == null) ? RATING_SIGMA : r.sigma;
        return sigma * sigma;
    }

    // Chance that a team with the given totals beats the other one.
    double winChance(double muA, double sigmaSqA, double muB, double sigmaSqB) {
        double c = sqrt(sigmaSqA + sigmaSqB + 2.0 * RATING_BETA * RATING_BETA);
        return 1.0 / (1.0 + pow(RATING_E, (muB - muA) / c));
    }

    // Splits everyone on alpha/beta into two teams (sizes differ by at most one)
    // with the closest total skill, moving as few players as possible. Returns how many
    // players were moved.
    // beforeRespawn: everyone is respawned right after (new game / countdown), so moved
    // players don't need to wait as ghosts.
    // reason: for automatic balancing. If set, nothing is printed when nobody moves,
    // otherwise it is printed in front of the result.
    int balanceTeams(bool beforeRespawn = false, String reason = "") {
        array<Client@> clients;
        array<double> mus;
        for (int t = TEAM_ALPHA; t <= TEAM_BETA; t++) {
            Team@ team = @G_GetTeam(t);
            for (int j = 0; @team.ent(j) != null; j++) {
                Client@ client = @team.ent(j).client;
                if (@client != null) {
                    clients.insertLast(client);
                    mus.insertLast(this.muOf(client));
                }
            }
        }

        uint n = clients.length();
        if (n < 2) {
            return 0;
        }

        // bit i of an assignment set = client i goes to alpha
        uint bestMask = 0;
        if (n <= 14) {
            double bestDiff = -1;
            int bestMoves = 0;
            uint small = n / 2;
            for (uint mask = 0; mask < (uint(1) << n); mask++) {
                uint count = 0;
                double diff = 0;
                int moves = 0;
                for (uint i = 0; i < n; i++) {
                    bool alpha = (mask & (uint(1) << i)) != 0;
                    if (alpha) {
                        count++;
                        diff += mus[i];
                    } else {
                        diff -= mus[i];
                    }
                    if (alpha != (clients[i].team == TEAM_ALPHA)) {
                        moves++;
                    }
                }

                if (count != small && count != n - small) {
                    continue;
                }

                diff = abs(diff);
                if (bestDiff < 0 || diff < bestDiff - 0.0001 || (diff < bestDiff + 0.0001 && moves < bestMoves)) {
                    bestDiff = diff;
                    bestMoves = moves;
                    bestMask = mask;
                }
            }
        } else {
            // too many players to try every split: hand out strongest first
            // to whichever team is currently weaker (and not full)
            array<bool> used(n);
            double sumAlpha = 0, sumBeta = 0;
            uint countAlpha = 0, countBeta = 0;
            uint cap = n - n / 2;
            for (uint k = 0; k < n; k++) {
                int best = -1;
                for (uint i = 0; i < n; i++) {
                    if (!used[i] && (best < 0 || mus[i] > mus[uint(best)])) {
                        best = i;
                    }
                }
                used[uint(best)] = true;
                if (countBeta >= cap || (countAlpha < cap && sumAlpha <= sumBeta)) {
                    bestMask |= uint(1) << uint(best);
                    sumAlpha += mus[uint(best)];
                    countAlpha++;
                } else {
                    sumBeta += mus[uint(best)];
                    countBeta++;
                }
            }
        }

        // keep the current teams unless the new split is actually closer (the greedy split
        // for big games ignores the current teams, and ties could otherwise swap players back
        // and forth every round)
        uint currentMask = 0;
        uint currentAlpha = 0;
        double currentDiff = 0, newDiff = 0;
        for (uint i = 0; i < n; i++) {
            if (clients[i].team == TEAM_ALPHA) {
                currentMask |= uint(1) << i;
                currentAlpha++;
                currentDiff += mus[i];
            } else {
                currentDiff -= mus[i];
            }
            newDiff += ((bestMask & (uint(1) << i)) != 0) ? mus[i] : -mus[i];
        }
        bool currentSizesOk = currentAlpha == n / 2 || currentAlpha == n - n / 2;
        if (currentSizesOk && abs(newDiff) >= abs(currentDiff) - 0.0001) {
            bestMask = currentMask;
        }

        teamManager.settleAll(); // everyone was just placed on purpose, so later auto-balances leave them be
        return this.applySplit(clients, mus, bestMask, beforeRespawn, reason, "Teams balanced by rating. ");
    }

    // Moves clients[i] to alpha if bit i of mask is set, else to beta, and prints
    // reason + action + the resulting win chance, e.g. "Teams are uneven (A 92% favoured).
    // Swapping X with Y to balance. (now B 55% favoured)" (nothing if reason is set and
    // nobody moved). Returns how many moved.
    int applySplit(array<Client@>@ clients, array<double>@ mus, uint mask, bool beforeRespawn, const String &in reason,
        const String &in action) {
        uint n = clients.length();
        uint bestMask = mask;
        int moved = 0;
        double muAlpha = 0, muBeta = 0, sigmaSqAlpha = 0, sigmaSqBeta = 0;
        for (uint i = 0; i < n; i++) {
            int newTeam = ((bestMask & (uint(1) << i)) != 0) ? TEAM_ALPHA : TEAM_BETA;
            if (newTeam == TEAM_ALPHA) {
                muAlpha += mus[i];
                sigmaSqAlpha += this.sigmaSqOf(clients[i]);
            } else {
                muBeta += mus[i];
                sigmaSqBeta += this.sigmaSqOf(clients[i]);
            }

            if (clients[i].team != newTeam) {
                moved++;
                clients[i].team = newTeam;
                if (beforeRespawn) {
                    clients[i].respawn(true); // everyone on a team is respawned right after this
                    continue;
                }
                // during a match the round is restarted, so wait as a ghost
                bool ghost = match.getState() == MATCH_STATE_PLAYTIME;
                clients[i].respawn(ghost);
                if (ghost) {
                    clients[i].getEnt().spawnqueueAdd(); // teammate chasecam, as in teams.as put()
                }
            }
        }

        if (!reason.empty() && moved == 0) {
            return 0;
        }

        double pAlpha = this.winChance(muAlpha, sigmaSqAlpha, muBeta, sigmaSqBeta);
        G_PrintMsg(null, reason + action + "(now " + this.favouredText(pAlpha) + S_COLOR_WHITE + ")\n");
        return moved;
    }

    // "<team> 55% favoured" (team name and % coloured), or "evenly matched" at 50%.
    String favouredText(double pAlpha) {
        int favoured = (pAlpha >= 0.5) ? TEAM_ALPHA : TEAM_BETA;
        int percent = rint(100.0 * ((favoured == TEAM_ALPHA) ? pAlpha : 1.0 - pAlpha));
        if (percent <= 50) {
            return "evenly matched";
        }
        return G_GetTeam(favoured).name + S_COLOR_WHITE + " " + S_COLOR_YELLOW + percent + "%" + S_COLOR_WHITE + " favoured";
    }

    // "A", "A and B", "A, B and C" from display names.
    String joinNames(array<Client@>@ list) {
        String names = "";
        for (uint i = 0; i < list.length(); i++) {
            if (i > 0) {
                names += S_COLOR_WHITE + ((i + 1 == list.length()) ? " and " : ", ");
            }
            names += displayName(list[i]);
        }
        return names + S_COLOR_WHITE;
    }

    void updateBaseline() {
        double total = 0;
        int count = 0;
        for (uint i = 0; i < this.players.length(); i++) {
            if (this.players[i].rounds > 0) {
                total += this.players[i].mu;
                count++;
            }
        }

        this.baseline = (count > 0) ? total / count : RATING_MU;
    }

    // Returns the client's steam id, or "" if the client can't be rated.
    String steamIdOf(Client@ client) {
        if (@client == null || client.isBot()) {
            return "";
        }

        String steamId = client.getUserInfoKey("steam_id");
        if (steamId.empty() || steamId == "0") {
            return "";
        }

        return steamId;
    }

    PlayerRating@ find(const String &in steamId) {
        int64 i;
        if (steamId.empty() || !this.index.get(steamId, i)) {
            return null;
        }

        return this.players[uint(i)];
    }

    PlayerRating@ findOrCreate(Client@ client) {
        String steamId = this.steamIdOf(client);
        if (steamId.empty()) {
            return null;
        }

        PlayerRating@ rating = this.find(steamId);
        if (@rating == null) {
            @rating = PlayerRating();
            rating.steamId = steamId;
            rating.mu = this.baseline;
            this.index.set(steamId, int64(this.players.length()));
            this.players.insertLast(rating);
        }

        rating.name = client.name.removeColorTokens();

        return rating;
    }

    void load() {
        this.players.resize(0);
        this.index.deleteAll();
        this.baseline = RATING_MU;

        // No early return without the file: a new server's first map load must still merge the hub's ratings and work
        // out the baseline from them. Returning here (until 2026-12-08) left Nuremberg's baseline at RATING_MU (25)
        // while everyone's average was 22.55, so its scoreboard showed every rating 10 lower until the next map.
        String content = "";
        if (G_FileExists(RATINGS_FILE)) {
            content = G_LoadFile(RATINGS_FILE);
        }
        array<String@>@ lines = StringUtils::Split(content, "\n");

        for (uint i = 0; i < lines.length(); i++) {
            String line = lines[i].trim();
            if (line.empty()) {
                continue;
            }

            String steamId = line.getToken(0);
            if (steamId.empty() || this.index.exists(steamId)) {
                continue;
            }

            PlayerRating@ rating = PlayerRating();
            rating.steamId = steamId;
            rating.mu = line.getToken(1).toFloat();
            rating.sigma = line.getToken(2).toFloat();
            rating.rounds = line.getToken(3).toInt();
            rating.name = "";
            for (uint t = 4;; t++) {
                String token = line.getToken(t);
                if (token.empty()) {
                    break;
                }
                rating.name += (t > 4 ? " " : "") + token;
            }

            if (rating.sigma <= 0) {
                continue; // corrupt line
            }

            this.index.set(steamId, int64(this.players.length()));
            this.players.insertLast(rating);
        }

        G_Print("Loaded " + this.players.length() + " player ratings from " + RATINGS_FILE + "\n");

        this.hubSeen = "";
        this.mergeHub();
        this.updateBaseline();
    }

    // Takes newer ratings from the other servers (HUB_RATINGS_FILE). Doesn't move the baseline: that's only
    // recalculated at map load, so displayed ratings stay steady during a map.
    void mergeHub() {
        if (!G_FileExists(HUB_RATINGS_FILE)) {
            return;
        }
        String content = G_LoadFile(HUB_RATINGS_FILE);
        if (content == this.hubSeen) {
            return;
        }
        this.hubSeen = content;

        array<String@>@ lines = StringUtils::Split(content, "\n");
        uint taken = 0;
        for (uint i = 0; i < lines.length(); i++) {
            String line = lines[i].trim();
            String steamId = line.getToken(0);
            if (steamId.empty()) {
                continue;
            }
            double mu = line.getToken(1).toFloat();
            double sigma = line.getToken(2).toFloat();
            int rounds = line.getToken(3).toInt();
            if (sigma <= 0) {
                continue; // corrupt line
            }

            PlayerRating@ rating = this.find(steamId);
            if (@rating == null) {
                @rating = PlayerRating();
                rating.steamId = steamId;
                rating.name = "";
                for (uint t = 4;; t++) {
                    String token = line.getToken(t);
                    if (token.empty()) {
                        break;
                    }
                    rating.name += (t > 4 ? " " : "") + token;
                }
                rating.rounds = -1; // always older than the hub's
                this.index.set(steamId, int64(this.players.length()));
                this.players.insertLast(rating);
            }
            if (rounds <= rating.rounds) {
                continue;
            }
            rating.mu = mu;
            rating.sigma = sigma;
            rating.rounds = rounds;
            taken++;
        }

        if (taken > 0) {
            this.save();
            G_Print("Took " + taken + " newer player ratings from " + HUB_RATINGS_FILE + "\n");
        }
    }

    void save() {
        String content = "";
        for (uint i = 0; i < this.players.length(); i++) {
            PlayerRating@ r = this.players[i];
            content += r.steamId + " " + float(r.mu) + " " + float(r.sigma) + " " + r.rounds + " " + r.name + "\n";
        }

        if (!G_WriteFile(RATINGS_FILE, content)) {
            G_Print("^1Failed to write " + RATINGS_FILE + "\n");
        }
    }

    // Called when a round goes live: remember who is playing for which team.
    void roundStarted() {
        this.mergeHub(); // before the round's ratings are read, so a player who just came from another server has theirs
        this.participants.resize(0);

        if (vamp.enabled()) {
            return; // vamp rounds aren't rated (vamp.roundStarted tells everyone)
        }

        for (int t = TEAM_ALPHA; t <= TEAM_BETA; t++) {
            Team@ team = @G_GetTeam(t);
            for (int j = 0; @team.ent(j) != null; j++) {
                Entity@ ent = @team.ent(j);
                if (ent.isGhosting() || @ent.client == null) {
                    continue;
                }

                if (ent.client.isBot()) {
                    // rounds with bots aren't rated at all
                    this.participants.resize(0);
                    return;
                }

                RoundParticipant@ p = RoundParticipant();
                p.team = t;
                @p.client = @ent.client;
                @p.rating = this.findOrCreate(ent.client);
                this.participants.insertLast(p);
            }
        }
    }

    // Discard the current round, e.g. when teams are shuffled mid-round.
    void roundCancelled() {
        this.participants.resize(0);
    }

    // winningTeam is TEAM_ALPHA, TEAM_BETA, or -1 for a draw.
    void roundFinished(int winningTeam) {
        this.lastWinChance = -1;
        this.lastRated = false;

        if (this.participants.length() == 0) {
            return;
        }

        // team totals; unrated participants (no steam id) count as average players.
        // Rated players get tau added to sigma first so it never collapses to zero.
        array<double> teamMu(GS_MAX_TEAMS);
        array<double> teamSigmaSq(GS_MAX_TEAMS);
        array<int> ratedCount(GS_MAX_TEAMS);
        array<int> playerCount(GS_MAX_TEAMS);
        for (int t = 0; t < GS_MAX_TEAMS; t++) {
            teamMu[t] = 0;
            teamSigmaSq[t] = 0;
            ratedCount[t] = 0;
            playerCount[t] = 0;
        }

        for (uint i = 0; i < this.participants.length(); i++) {
            RoundParticipant@ p = this.participants[i];
            playerCount[p.team]++;
            if (@p.rating != null) {
                teamMu[p.team] += p.rating.mu;
                teamSigmaSq[p.team] += p.rating.sigma * p.rating.sigma + RATING_TAU * RATING_TAU;
                ratedCount[p.team]++;
            } else {
                teamMu[p.team] += this.baseline;
                teamSigmaSq[p.team] += RATING_SIGMA * RATING_SIGMA;
            }
        }

        // need someone to rate and an opponent on both sides
        if (teamSigmaSq[TEAM_ALPHA] == 0 || teamSigmaSq[TEAM_BETA] == 0
            || ratedCount[TEAM_ALPHA] + ratedCount[TEAM_BETA] == 0) {
            this.participants.resize(0);
            return;
        }

        // Bradley-Terry update for each of the two teams against the other
        array<double> omega(GS_MAX_TEAMS);
        array<double> delta(GS_MAX_TEAMS);

        double c = sqrt(teamSigmaSq[TEAM_ALPHA] + teamSigmaSq[TEAM_BETA] + 2.0 * RATING_BETA * RATING_BETA);
        double pAlpha = this.winChance(teamMu[TEAM_ALPHA], teamSigmaSq[TEAM_ALPHA], teamMu[TEAM_BETA], teamSigmaSq[TEAM_BETA]);
        this.lastWinChance = pAlpha;

        // too few players on a team (1v1, 1v2, ...): not rated
        bool tooSmall = playerCount[TEAM_ALPHA] < RATING_MIN_TEAM_SIZE || playerCount[TEAM_BETA] < RATING_MIN_TEAM_SIZE;

        // A heavy favourite winning is rated like any other round: the update is already tiny when
        // the result was expected. Until 2026-12-01 a 90%+ favourite winning (RATING_STOMP_THRESHOLD)
        // wasn't rated, which gave the favourites a reason to sit those rounds out.
        if (tooSmall) {
            for (uint i = 0; i < this.participants.length(); i++) {
                RoundParticipant@ p = this.participants[i];
                if (@p.rating != null && @p.client != null && this.steamIdOf(p.client) == p.rating.steamId) {
                    String reason = "needs " + RATING_MIN_TEAM_SIZE + "+ players per team";
                    G_PrintMsg(p.client.getEnt(), "Skill: " + this.displayValue(p.rating) + " (no change, " + reason + ")\n");
                }
            }
            this.participants.resize(0);
            return;
        }

        this.lastRated = true;
        double weight = RATING_UPDATE_WEIGHT;

        for (int t = TEAM_ALPHA; t <= TEAM_BETA; t++) {
            double p = (t == TEAM_ALPHA) ? pAlpha : 1.0 - pAlpha;
            double score = 0.5;
            if (winningTeam == t) {
                score = 1.0;
            } else if (winningTeam != -1) {
                score = 0.0;
            }

            double gamma = sqrt(teamSigmaSq[t]) / c;
            omega[t] = teamSigmaSq[t] / c * (score - p);
            delta[t] = gamma * teamSigmaSq[t] / (c * c) * p * (1.0 - p);
        }

        for (uint i = 0; i < this.participants.length(); i++) {
            RoundParticipant@ p = this.participants[i];
            PlayerRating@ r = p.rating;
            if (@r == null) {
                continue;
            }

            double before = this.exactDisplayValue(r);
            double sigmaSq = r.sigma * r.sigma + RATING_TAU * RATING_TAU;
            double share = sigmaSq / teamSigmaSq[p.team];

            r.mu += weight * share * omega[p.team];
            double shrink = 1.0 - weight * share * delta[p.team];
            if (shrink < RATING_KAPPA) {
                shrink = RATING_KAPPA;
            }
            r.sigma = sqrt(sigmaSq * shrink);
            r.rounds++;

            // The change is shown to one decimal place, from the unrounded values, so a small move
            // reads "+0.3" rather than "+0" (or a misleading "+1" when it just crosses a .5).
            double change = this.exactDisplayValue(r) - before;
            if (@p.client != null && this.steamIdOf(p.client) == r.steamId) {
                G_PrintMsg(p.client.getEnt(), "Skill: " + this.displayValue(r) + " (" + this.formatChange(change) + ")\n");
            }
        }

        this.participants.resize(0);
        this.save();
    }

    // Alpha's predicted chance of beating beta as the teams stand, or -1 if a team is empty.
    double currentWinChance() {
        array<double> mu(GS_MAX_TEAMS);
        array<double> sigmaSq(GS_MAX_TEAMS);
        for (int t = TEAM_ALPHA; t <= TEAM_BETA; t++) {
            mu[t] = 0;
            sigmaSq[t] = 0;
            Team@ team = @G_GetTeam(t);
            for (int j = 0; @team.ent(j) != null; j++) {
                Client@ client = @team.ent(j).client;
                if (@client != null) {
                    mu[t] += this.muOf(client);
                    sigmaSq[t] += this.sigmaSqOf(client);
                }
            }
        }
        if (sigmaSq[TEAM_ALPHA] == 0 || sigmaSq[TEAM_BETA] == 0) {
            return -1;
        }

        return this.winChance(mu[TEAM_ALPHA], sigmaSq[TEAM_ALPHA], mu[TEAM_BETA], sigmaSq[TEAM_BETA]);
    }

    // Automatic mid-game balancing: like balanceTeams, but only newcomers (see
    // TeamManager.isNewcomer) may change team, so the teams people settled into stay
    // together for the whole game. Picks the fairest split reachable that way, preferring
    // fewer moves when the win chances are within AUTOBALANCE_TIE_POINTS, and only moves
    // anyone if that's at least AUTOBALANCE_MIN_GAIN_POINTS fairer than now.
    //
    // Last resort for lopsided games: if one team is AUTOSWAP_TRIGGER_POINTS or more
    // favoured (80%) and moving newcomers can't get it within AUTOSWAP_TARGET_POINTS (67.5%),
    // one pair of players may also swap teams (on top of any newcomer moves), as long as
    // that gets it within 67.5% (or at least halves the gap, AUTOSWAP_MIN_CUT) and neither
    // was swapped in the last AUTOSWAP_COOLDOWN_ROUNDS.
    // At AUTOMOVE_TRIGGER_POINTS (90%) or worse, when the team sizes differ by one, moving
    // one settled player from the bigger team to the smaller one is also a candidate,
    // under the same tests; the fairest of the swap and the move wins.
    int balanceNewcomers(const String &in reason) {
        array<Client@> clients;
        array<double> mus;
        array<double> sigmaSqs;
        array<uint> movable; // indices into clients
        uint currentMask = 0;
        for (int t = TEAM_ALPHA; t <= TEAM_BETA; t++) {
            Team@ team = @G_GetTeam(t);
            for (int j = 0; @team.ent(j) != null; j++) {
                Client@ client = @team.ent(j).client;
                if (@client == null) {
                    continue;
                }
                uint i = clients.length();
                if (t == TEAM_ALPHA) {
                    currentMask |= uint(1) << i;
                }
                if (teamManager.isNewcomer(client) && movable.length() < AUTOBALANCE_MAX_MOVABLE) {
                    movable.insertLast(i);
                }
                clients.insertLast(client);
                mus.insertLast(this.muOf(client));
                sigmaSqs.insertLast(this.sigmaSqOf(client));
            }
        }

        uint n = clients.length();
        uint k = movable.length();
        if (n < 2 || n > 32) {
            return 0;
        }

        array<bool> swappable(n);
        for (uint i = 0; i < n; i++) {
            swappable[i] = teamManager.canSwap(clients[i]);
        }

        double currentGap = this.splitGap(mus, sigmaSqs, currentMask);
        bool trySwaps = currentGap >= AUTOSWAP_TRIGGER_POINTS;
        bool tryMoves = currentGap >= AUTOMOVE_TRIGGER_POINTS;

        // best split from newcomer moves alone, and best that also swaps one pair
        double bestGap = -1, swapGap = -1;
        int bestMoves = 0, swapMoves = 0;
        uint bestMask = currentMask, swapMask = currentMask;
        int swapA = -1, swapB = -1;
        double moveGap = -1;
        int moveMoves = 0;
        uint moveMask = currentMask;
        for (uint flip = 0; flip < (uint(1) << k); flip++) {
            uint mask = currentMask;
            for (uint b = 0; b < k; b++) {
                if ((flip & (uint(1) << b)) != 0) {
                    mask ^= uint(1) << movable[b];
                }
            }

            uint countAlpha = 0;
            double muA = 0, muB = 0, sA = 0, sB = 0;
            for (uint i = 0; i < n; i++) {
                if ((mask & (uint(1) << i)) != 0) {
                    countAlpha++;
                    muA += mus[i];
                    sA += sigmaSqs[i];
                } else {
                    muB += mus[i];
                    sB += sigmaSqs[i];
                }
            }
            if (countAlpha == 0 || countAlpha == n || abs(int(countAlpha) - int(n - countAlpha)) > 1) {
                continue; // sizes must stay within one
            }

            int moves = this.bitCount(mask ^ currentMask);
            double gap = abs(this.winChance(muA, sA, muB, sB) - 0.5) * 200.0; // percentage points
            if (bestGap < 0 || gap < bestGap - AUTOBALANCE_TIE_POINTS
                || (gap < bestGap + AUTOBALANCE_TIE_POINTS && moves < bestMoves)) {
                bestGap = gap;
                bestMoves = moves;
                bestMask = mask;
            }

            if (tryMoves && countAlpha != n - countAlpha) {
                // one settled player from the bigger team to the smaller one
                bool fromAlpha = countAlpha > n - countAlpha;
                for (uint i = 0; i < n; i++) {
                    bool onAlpha = (mask & (uint(1) << i)) != 0;
                    if (!swappable[i] || onAlpha != fromAlpha) {
                        continue;
                    }
                    uint m = mask ^ (uint(1) << i);
                    double g = onAlpha
                        ? abs(this.winChance(muA - mus[i], sA - sigmaSqs[i], muB + mus[i], sB + sigmaSqs[i]) - 0.5) * 200.0
                        : abs(this.winChance(muA + mus[i], sA + sigmaSqs[i], muB - mus[i], sB - sigmaSqs[i]) - 0.5) * 200.0;
                    int mv = this.bitCount(m ^ currentMask);
                    if (mv == 0) {
                        continue;
                    }
                    if (moveGap < 0 || g < moveGap - AUTOBALANCE_TIE_POINTS
                        || (g < moveGap + AUTOBALANCE_TIE_POINTS && mv < moveMoves)) {
                        moveGap = g;
                        moveMoves = mv;
                        moveMask = m;
                    }
                }
            }

            if (!trySwaps) {
                continue;
            }
            for (uint i = 0; i < n; i++) {
                if (!swappable[i] || (mask & (uint(1) << i)) == 0) {
                    continue; // i: on alpha in this split
                }
                for (uint j = 0; j < n; j++) {
                    if (!swappable[j] || (mask & (uint(1) << j)) != 0) {
                        continue; // j: on beta in this split
                    }
                    uint m = mask ^ (uint(1) << i) ^ (uint(1) << j);
                    double g = abs(this.winChance(muA - mus[i] + mus[j], sA - sigmaSqs[i] + sigmaSqs[j],
                        muB - mus[j] + mus[i], sB - sigmaSqs[j] + sigmaSqs[i]) - 0.5) * 200.0;
                    int mv = this.bitCount(m ^ currentMask);
                    if (mv == 0) {
                        continue;
                    }
                    if (swapGap < 0 || g < swapGap - AUTOBALANCE_TIE_POINTS
                        || (g < swapGap + AUTOBALANCE_TIE_POINTS && mv < swapMoves)) {
                        swapGap = g;
                        swapMoves = mv;
                        swapMask = m;
                        swapA = int(i);
                        swapB = int(j);
                    }
                }
            }
        }

        bool swapped = false;
        bool swapFair = swapGap >= 0 && (swapGap <= AUTOSWAP_TARGET_POINTS || swapGap <= currentGap * AUTOSWAP_MIN_CUT);
        bool moveFair = moveGap >= 0 && (moveGap <= AUTOSWAP_TARGET_POINTS || moveGap <= currentGap * AUTOSWAP_MIN_CUT);
        // the single move only if it's fairer than the swap (or the swap isn't allowed)
        bool useMove = tryMoves && moveFair && (!swapFair || moveGap < swapGap - AUTOBALANCE_TIE_POINTS
            || (moveGap < swapGap + AUTOBALANCE_TIE_POINTS && moveMoves < swapMoves));
        if (trySwaps && bestGap > AUTOSWAP_TARGET_POINTS && (swapFair || useMove)
            && (useMove ? moveGap : swapGap) < bestGap) {
            uint lastResort = useMove ? moveMask : swapMask;
            bestGap = useMove ? moveGap : swapGap;
            bestMask = lastResort;
            swapped = !useMove; // a move is named like any other move in chat
            // the swapped/moved players may have been newcomers moving anyway; only settled
            // players who changed team get the cooldown
            for (uint i = 0; i < n; i++) {
                bool movedNow = ((lastResort ^ currentMask) & (uint(1) << i)) != 0;
                if (movedNow && !teamManager.isNewcomer(clients[i])) {
                    teamManager.markSwapped(clients[i]);
                }
            }
        }

        if (bestMask == currentMask || bestGap < 0 || bestGap > currentGap - AUTOBALANCE_MIN_GAIN_POINTS) {
            return 0;
        }

        // "Swapping A with B and moving C to balance." / "Moving C and D to balance."
        // The swap pair is named only if both of them actually change team (a newcomer
        // flip can cancel one side out, which makes it a plain move).
        uint changed = bestMask ^ currentMask;
        bool pairMoves = swapped && (changed & (uint(1) << uint(swapA))) != 0 && (changed & (uint(1) << uint(swapB))) != 0;
        array<Client@> others;
        for (uint i = 0; i < n; i++) {
            if ((changed & (uint(1) << i)) != 0 && !(pairMoves && (int(i) == swapA || int(i) == swapB))) {
                others.insertLast(clients[i]);
            }
        }
        String action = "";
        if (pairMoves) {
            action = "Swapping " + displayName(clients[uint(swapA)]) + S_COLOR_WHITE + " with "
                + displayName(clients[uint(swapB)]) + S_COLOR_WHITE;
            if (others.length() > 0) {
                action += " and moving " + this.joinNames(others);
            }
        } else {
            action = "Moving " + this.joinNames(others);
        }
        action += " to balance. ";

        return this.applySplit(clients, mus, bestMask, true, reason, action);
    }

    int bitCount(uint x) {
        int c = 0;
        for (; x != 0; x &= x - 1) {
            c++;
        }
        return c;
    }

    // Win chance gap in percentage points for a split (bit i set = clients[i] on alpha).
    double splitGap(array<double>@ mus, array<double>@ sigmaSqs, uint mask) {
        double muA = 0, muB = 0, sA = 0, sB = 0;
        for (uint i = 0; i < mus.length(); i++) {
            if ((mask & (uint(1) << i)) != 0) {
                muA += mus[i];
                sA += sigmaSqs[i];
            } else {
                muB += mus[i];
                sB += sigmaSqs[i];
            }
        }
        if (sA <= 0 || sB <= 0) {
            return 100;
        }
        return abs(this.winChance(muA, sA, muB, sB) - 0.5) * 200.0;
    }

    // Called at the start of each round's countdown, before everyone is respawned:
    // if the predicted win chances are more than g_jca_autobalance points apart, moves
    // newcomers to even them out (balanceNewcomers), otherwise prints the predicted win
    // chance of the stronger team.
    void roundCountdown() {
        double pAlpha = this.currentWinChance();
        if (pAlpha < 0) {
            return;
        }

        int favoured = (pAlpha >= 0.5) ? TEAM_ALPHA : TEAM_BETA;
        int percent = rint(100.0 * ((favoured == TEAM_ALPHA) ? pAlpha : 1.0 - pAlpha));
        int threshold = g_jca_autobalance.integer;
        if (threshold > 0 && percent - (100 - percent) > threshold) {
            String reason = "Teams are uneven (" + G_GetTeam(favoured).name + S_COLOR_WHITE + " "
                + S_COLOR_YELLOW + percent + "%" + S_COLOR_WHITE + " favoured). ";
            if (this.balanceNewcomers(reason) > 0) {
                return;
            }
            // In a 1v1 a rebalance can't change anything, so don't suggest it.
            if (G_GetTeam(TEAM_ALPHA).numPlayers <= 1 && G_GetTeam(TEAM_BETA).numPlayers <= 1) {
                G_PrintMsg(null, G_GetTeam(favoured).name + S_COLOR_WHITE + " is " + S_COLOR_YELLOW + percent + "%"
                    + S_COLOR_WHITE + " favoured\n");
            } else {
                G_PrintMsg(null, G_GetTeam(favoured).name + S_COLOR_WHITE + " is " + S_COLOR_YELLOW + percent + "%"
                    + S_COLOR_WHITE + " favoured. Type " + S_COLOR_YELLOW + "callvote rebalance" + S_COLOR_WHITE
                    + " to rebalance the teams.\n");
            }
            return;
        }

        if (percent <= 50) {
            G_PrintMsg(null, "Teams are evenly matched\n");
        } else {
            G_PrintMsg(null, G_GetTeam(favoured).name + S_COLOR_WHITE + " is " + S_COLOR_YELLOW + percent + "%"
                + S_COLOR_WHITE + " favoured\n");
        }
    }

    // Scoreboard text for a player's rating.
    String scoreboardValue(Client@ client) {
        String steamId = this.steamIdOf(client);
        if (steamId.empty()) {
            return "-";
        }

        PlayerRating@ r = this.find(steamId);
        if (@r == null) {
            return S_COLOR_WHITE + "0";
        }

        return S_COLOR_WHITE + this.displayValue(r);
    }
}

RatingSystem ratings;
