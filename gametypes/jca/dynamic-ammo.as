// Dynamic ammo: `callvote dynamic_ammo <0-1>` (Jazcash, 2026-12-10). While it's on, everyone spawns with
// DYNAMIC_AMMO_BASE of each weapon's ammo per player on the enemy team, so in a 2v3 the two get 3x and the
// three get 2x (EB: 15 each vs 10 each). The gunblade keeps its normal count.
//
// Applied in GT_PlayerRespawn (via ammoFor) and again on every alive player at "Fight!" (roundStarted):
// teams can still change during the countdown (late joiners, team switches), and shooting is disabled
// until Fight!, so nobody has used any ammo yet when it's reset. It isn't recounted when enemies die or
// leave mid-round. In warmup an empty enemy team counts as 1.
//
// Counts are capped at DYNAMIC_AMMO_MAX: the engine sends ammo to clients as one byte
// (snap_write.c MSG_WriteByte(ps->inventory[i])), so 256 would show, and predict, as 0. Only LG
// (50 a head) reaches it, at 6+ enemies.
//
// Like vamp and anon, the mode is a plain cvar, so it survives map changes (don't set it in jca.cfg), and
// it's reset when the last human leaves. Vamp's infinite ammo overrides it. Rounds are still rated.

Cvar g_jca_dynamic_ammo = Cvar("g_jca_dynamic_ammo", "0", 0);

const int DYNAMIC_AMMO_MAX = 255;
// per enemy, in g_class_strong_ammo order: GB MG RG GL RL PG LG EB. -1 = leave the cvar's count
const array<int> DYNAMIC_AMMO_BASE = { -1, 30, 5, 5, 10, 30, 50, 5 };

class DynamicAmmo {
    bool enabled() {
        return g_jca_dynamic_ammo.integer == 1;
    }

    int enemies(int team) {
        if (team != TEAM_ALPHA && team != TEAM_BETA) {
            return 1;
        }
        Team@ other = @G_GetTeam(team == TEAM_ALPHA ? TEAM_BETA : TEAM_ALPHA);
        int n = 0;
        for (int j = 0; @other.ent(j) != null; j++) {
            n++;
        }
        return n < 1 ? 1 : n;
    }

    // the count for an ammo tag, or -1 to keep the normal one
    int ammoFor(Entity@ ent, int ammoTag) {
        if (!this.enabled()) {
            return -1;
        }
        int w = ammoTag - AMMO_GUNBLADE;
        if (w < 0 || uint(w) >= DYNAMIC_AMMO_BASE.length() || DYNAMIC_AMMO_BASE[w] < 0) {
            return -1;
        }
        int count = DYNAMIC_AMMO_BASE[w] * this.enemies(ent.team);
        return count > DYNAMIC_AMMO_MAX ? DYNAMIC_AMMO_MAX : count;
    }

    void apply(Entity@ ent) {
        for (uint w = 0; w < DYNAMIC_AMMO_BASE.length(); w++) {
            int tag = AMMO_GUNBLADE + int(w);
            int count = this.ammoFor(ent, tag);
            if (count >= 0 && ent.client.inventoryCount(tag) > 0) {
                ent.client.inventorySetCount(tag, count);
            }
        }
    }

    // on the switch to ROUND: recount with the teams as they are at Fight!
    void roundStarted() {
        if (!this.enabled()) {
            return;
        }
        for (int t = TEAM_ALPHA; t <= TEAM_BETA; t++) {
            Team@ team = @G_GetTeam(t);
            for (int j = 0; @team.ent(j) != null; j++) {
                Entity@ ent = @team.ent(j);
                if (@ent.client != null && !ent.isGhosting() && ent.health > 0) {
                    this.apply(ent);
                }
            }
        }
        G_PrintMsg(null, S_COLOR_YELLOW + "Dynamic ammo" + S_COLOR_WHITE
            + " is on: ammo scales with the size of the enemy team. Disable it with "
            + S_COLOR_YELLOW + "callvote dynamic_ammo 0\n");
    }

    bool validate(Client@ client, const String &in arg) {
        if (arg != "0" && arg != "1") {
            client.printMessage("Callvote dynamic_ammo expects 1 (on) or 0 (off)\n");
            return false;
        }
        if ((arg == "1") == this.enabled()) {
            client.printMessage(this.enabled() ? "Dynamic ammo is already on\n" : "Dynamic ammo is already off\n");
            return false;
        }
        return true;
    }

    void passed(const String &in arg) {
        g_jca_dynamic_ammo.set(arg == "1" ? 1 : 0);
        if (this.enabled()) {
            G_PrintMsg(null, S_COLOR_YELLOW + "Dynamic ammo" + S_COLOR_WHITE
                + " on: you spawn with ammo for each player on the enemy team (EB 5, RG 5, GL 5, RL 10, MG 30, PG 30, LG 50 each). Starts next round\n");
        } else {
            G_PrintMsg(null, "Dynamic ammo off: normal ammo from next round\n");
        }
    }

    // Called from the "disconnect" score event (the leaving client still counts as connected then).
    void clientLeft(Client@ leaving) {
        if (!this.enabled()) {
            return;
        }
        for (int i = 0; i < maxClients; i++) {
            Client@ client = @G_GetClient(i);
            if (@client == null || client is leaving || client.state() < CS_CONNECTING || client.isBot()
                || cameraDirector.isBroadcaster(client)) {
                continue;
            }
            return; // a human is still here
        }
        g_jca_dynamic_ammo.set(0);
        G_Print("Server empty: dynamic ammo disabled\n");
    }
}

DynamicAmmo dynamicAmmo;
