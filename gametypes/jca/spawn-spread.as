// Pre-round spawn spreading: stops teammates telefragging each other at the countdown.
//
// Stock CA respawns a whole team on ONE spawn point (cCARound.alphaSpawn/betaSpawn) at every
// PREROUND. The engine then tries to nudge each player clear (G_OffsetSpawnPoint in
// g_spawnpoints.cpp: random tries within gametype.spawnpointRadius, rejecting walls, missing
// floor and other players), and if every try fails it leaves them on the spot, where KillBox
// (g_utils.cpp) telefrags whoever is already standing there, teammates included
// (DAMAGE_NO_PROTECTION skips team-damage rules). So it happens on maps whose spawns are in
// cramped places, however many spawns the map has (campgrounds had 27 and was the worst).
// Countdown ghost move (join-rules.as) doesn't help: it only changes what blocks movement,
// KillBox ignores it.
//
// Fix: setup() splits the map's info_player_deathmatch spots between the teams, each spot going
// to the team whose anchor it's nearer, ordered nearest-first. During PREROUND,
// GT_SelectSpawnPoint gives each player the least-used spot on their side (ties go to the one
// nearest the anchor), so a team only doubles up once it has more players than spots, and then
// spreads the doubling across all its spots instead of stacking everyone on one.
// Safety net: anyone telefragged during PREROUND anyway is respawned next frame (at most
// SPAWN_REVIVE_MAX times per player per round, so a chain of telefrags can't loop).

const int SPAWN_REVIVE_MAX = 3;

class SpawnSpread {
    array<Entity@> alphaSpots;
    array<Entity@> betaSpots;
    array<int> alphaUses;
    array<int> betaUses;
    bool[] revive;
    int[] revives;

    SpawnSpread() {
        // fixed size: maxClients may not be set yet when globals are constructed
        this.revive.resize(256);
        this.revives.resize(256);
        this.resetRevives();
    }

    void resetRevives() {
        for (uint i = 0; i < this.revive.length(); i++) {
            this.revive[i] = false;
            this.revives[i] = 0;
        }
    }

    // insert s into list, keeping dists (the parallel array of distances to the anchor) ascending
    void insertByDistance(array<Entity@>@ list, array<float>@ dists, Entity@ s, float d) {
        uint at = list.length();
        for (uint i = 0; i < list.length(); i++) {
            if (d < dists[i]) {
                at = i;
                break;
            }
        }
        list.insertAt(at, s);
        dists.insertAt(at, d);
    }

    // called by cCARound.setupSpawnPoints at every PREROUND, once the team anchors are picked
    void setup(Entity@ alphaAnchor, Entity@ betaAnchor) {
        this.alphaSpots.resize(0);
        this.betaSpots.resize(0);
        this.resetRevives();

        if (@alphaAnchor == null || @betaAnchor == null) {
            this.alphaUses.resize(0);
            this.betaUses.resize(0);
            return;
        }

        bool shared = @alphaAnchor == @betaAnchor; // a one-spawn map: both teams get every spot
        array<float> alphaDists;
        array<float> betaDists;
        array<Entity@>@ spawns = G_FindByClassname("info_player_deathmatch");

        for (uint i = 0; i < spawns.length(); i++) {
            Entity@ s = spawns[i];
            float dA = s.origin.distance(alphaAnchor.origin);
            float dB = s.origin.distance(betaAnchor.origin);
            if (shared || dA <= dB) {
                this.insertByDistance(this.alphaSpots, alphaDists, s, dA);
            }
            if (shared || dB < dA) {
                this.insertByDistance(this.betaSpots, betaDists, s, dB);
            }
        }

        this.alphaUses.resize(this.alphaSpots.length());
        for (uint i = 0; i < this.alphaUses.length(); i++) {
            this.alphaUses[i] = 0;
        }
        this.betaUses.resize(this.betaSpots.length());
        for (uint i = 0; i < this.betaUses.length(); i++) {
            this.betaUses[i] = 0;
        }
    }

    // the least-used spot on the team's side, or null if it has none
    Entity@ pick(int team) {
        if (team == TEAM_ALPHA) {
            return this.pickFrom(this.alphaSpots, this.alphaUses);
        }
        if (team == TEAM_BETA) {
            return this.pickFrom(this.betaSpots, this.betaUses);
        }
        return null;
    }

    Entity@ pickFrom(array<Entity@>@ spots, array<int>@ uses) {
        int best = -1;
        for (uint i = 0; i < spots.length(); i++) {
            // strictly fewer, so among equally used spots the nearest the anchor wins
            if (best < 0 || uses[i] < uses[best]) {
                best = int(i);
            }
        }
        if (best < 0) {
            return null;
        }
        uses[best]++;
        return @spots[best];
    }

    // from the "kill" score event
    void playerKilled(Entity@ target, int mod) {
        if (caRound.state != CA_ROUNDSTATE_PREROUND || mod != MOD_TELEFRAG) {
            return;
        }
        if (@target == null || @target.client == null) {
            return;
        }
        int n = target.playerNum;
        if (n >= 0 && n < int(this.revive.length()) && this.revives[n] < SPAWN_REVIVE_MAX) {
            this.revive[n] = true; // respawn next frame, not from inside the engine's damage code
        }
    }

    // called every frame
    void think() {
        for (int i = 0; i < maxClients; i++) {
            if (!this.revive[i]) {
                continue;
            }
            this.revive[i] = false;
            if (caRound.state != CA_ROUNDSTATE_PREROUND) {
                continue;
            }
            Entity@ ent = @G_GetClient(i).getEnt();
            if (@ent != null && ent.inuse && ent.team >= TEAM_ALPHA) {
                this.revives[i]++;
                ent.client.respawn(false);
            }
        }
    }
}

SpawnSpread spawnSpread;
