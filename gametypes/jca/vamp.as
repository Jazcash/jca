// Vamp (lifesteal): `callvote vamp <0-100>` heals attackers by that percentage of the
// damage they deal to enemies, up to VAMP_MAX_HEALTH (spawn health stays SPAWN_HEALTH).
// 0 turns it off.
//
// Rounds that start with vamp on aren't rated (RatingSystem.roundStarted), and chat says so
// at the start of each such round. The value is a plain cvar, so it survives map changes
// (don't set it in jca.cfg, which runs on every map load), and it's reset to 0 when the
// last human leaves the server. While it's on, ammo is infinite (gametype.infiniteAmmo,
// which the engine copies into the game state each frame so client prediction agrees).
// A script callvote always needs exactly one argument (the engine hardcodes
// expectedargs = 1), so a bare `callvote vamp` just prints the usage.

Cvar g_jca_vamp = Cvar("g_jca_vamp", "0", 0);

const int VAMP_MAX = 100;
const float VAMP_MAX_HEALTH = 500.0f; // players still spawn with SPAWN_HEALTH

class VampMode {
    int percent() {
        int p = g_jca_vamp.integer;
        if (p < 0) {
            return 0;
        }
        return p > VAMP_MAX ? VAMP_MAX : p;
    }

    bool enabled() {
        return this.percent() > 0;
    }

    bool validate(Client@ client, const String &in arg) {
        bool digits = arg.len() > 0 && arg.len() <= 3;
        for (uint i = 0; digits && i < arg.len(); i++) {
            String c = arg.substr(i, 1);
            if (c != ("" + c.toInt())) { // String has no ordering operators
                digits = false;
            }
        }
        if (!digits || arg.toInt() > VAMP_MAX) {
            client.printMessage("Callvote vamp expects a lifesteal percentage from 0 to " + VAMP_MAX + " (0 = off)\n");
            return false;
        }

        int value = arg.toInt();
        if (value == this.percent()) {
            client.printMessage(value == 0 ? "Vamp is already off\n" : ("Vamp is already " + value + "%\n"));
            return false;
        }
        return true;
    }

    void passed(const String &in arg) {
        int value = arg.toInt();
        if (value < 0) {
            value = 0;
        } else if (value > VAMP_MAX) {
            value = VAMP_MAX;
        }
        g_jca_vamp.set(value);

        if (value > 0) {
            G_PrintMsg(null, "Vamp set to " + S_COLOR_YELLOW + value + "%" + S_COLOR_WHITE
                + " lifesteal. Rounds won't be rated until it's off (" + S_COLOR_YELLOW + "callvote vamp 0" + S_COLOR_WHITE + ")\n");
        } else {
            G_PrintMsg(null, "Vamp disabled. Rounds are rated again\n");
        }
    }

    // Called from the "dmg" score event, which fires before the target's health is reduced.
    void damaged(Entity@ target, Entity@ attacker, float damage) {
        if (!this.enabled() || @target == null || @attacker == null
                || @target.client == null || @attacker.client == null
                || target is attacker || target.team == attacker.team) {
            return;
        }
        if (attacker.isGhosting() || attacker.health <= 0 || target.health <= 0) {
            return;
        }

        float dealt = damage < target.health ? damage : target.health; // no overkill
        float health = attacker.health + dealt * this.percent() / 100.0f;
        attacker.health = health > VAMP_MAX_HEALTH ? VAMP_MAX_HEALTH : health;
    }

    // every frame, so a passed or reset vote applies straight away
    void think() {
        gametype.infiniteAmmo = this.enabled();
    }

    void roundStarted() {
        if (!this.enabled()) {
            return;
        }
        G_PrintMsg(null, S_COLOR_YELLOW + "Vamp " + this.percent() + "%" + S_COLOR_WHITE
            + " lifesteal is on: this round won't be rated. Disable it with "
            + S_COLOR_YELLOW + "callvote vamp 0\n");
    }

    // Called from the "disconnect" score event (the leaving client is still counted as
    // connected at that point). Map changes don't fire it, so they never reset vamp.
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
        g_jca_vamp.set(0);
        G_Print("Server empty: vamp disabled\n");
    }
}

VampMode vamp;
