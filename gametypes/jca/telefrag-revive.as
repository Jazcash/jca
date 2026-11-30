// Respawns players telefragged at the start of a round.
//
// At each PREROUND stock CA respawns a whole team on one spawn point (cCARound.alphaSpawn/betaSpawn)
// and the engine tries to nudge each player clear (G_OffsetSpawnPoint in g_spawnpoints.cpp: random
// tries within gametype.spawnpointRadius, rejecting walls, missing floor and other players). On maps
// with cramped spawns (campgrounds) every try can fail, and then KillBox (g_utils.cpp) telefrags
// whoever is already standing there, teammates included (DAMAGE_NO_PROTECTION skips team-damage
// rules). Countdown ghost move (join-rules.as) doesn't help: it only changes what blocks movement,
// KillBox ignores it, and it runs before GT_PlayerRespawn anyway.
//
// Enemies can do it too when the two teams' spawn points are close or the same (setupSpawnPoints puts
// the other team on the farthest spot, which on a one-spawn map is the same one).
//
// So anyone telefragged by anyone within TELEFRAG_REVIVE_WINDOW_MS of the round's PREROUND
// starting is respawned next frame (not from inside the engine's damage code), at most
// TELEFRAG_REVIVE_MAX times per player per round so a chain of telefrags can't loop. The respawn goes
// through the normal spawn selection, so it may land somewhere else on the team's spawn.
//
// History: from 2026-11-28 to 2026-11-30 spawn-spread.as gave every player their own spawn point at
// the countdown instead. That split teams across the map on maps that were fine (sandboxb5: the
// team's spawn points ranged 400-1700 units from its anchor), so Jazcash had it removed in favour
// of stock spawns plus this.

const uint TELEFRAG_REVIVE_WINDOW_MS = 500;
const int TELEFRAG_REVIVE_MAX = 3;

class TelefragRevive {
    bool[] revive;
    int[] revives;

    TelefragRevive() {
        // fixed size: maxClients may not be set yet when globals are constructed
        this.revive.resize(256);
        this.revives.resize(256);
        this.reset();
    }

    // called on the switch to PREROUND
    void reset() {
        for (uint i = 0; i < this.revive.length(); i++) {
            this.revive[i] = false;
            this.revives[i] = 0;
        }
    }

    bool inWindow() {
        return caRound.state == CA_ROUNDSTATE_PREROUND
            && levelTime - caRound.roundStateStartTime <= TELEFRAG_REVIVE_WINDOW_MS;
    }

    // from the "kill" score event
    void playerKilled(Entity@ target, int mod) {
        if (mod != MOD_TELEFRAG || !this.inWindow()) {
            return;
        }
        if (@target == null || @target.client == null) {
            return;
        }
        int n = target.playerNum;
        if (n >= 0 && n < int(this.revive.length()) && this.revives[n] < TELEFRAG_REVIVE_MAX) {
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

TelefragRevive telefragRevive;
