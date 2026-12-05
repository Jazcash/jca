// Empty-server map reset (Jazcash, 2026-12-05): once no humans have been on the server for
// g_jca_empty_map_delay seconds, load g_jca_empty_map (wfca1), so the next person to join
// starts there rather than wherever the last game ended.
//
// "Humans" are clients that aren't bots or broadcasters (the JCA TV relay and the retired camera,
// cameraDirector.isBroadcaster), counted from CS_CONNECTING up, so players still loading in after a
// map change (the engine puts everyone back to CS_CONNECTED) keep the server from counting as empty.
// The delay lets someone whose game crashed reconnect without losing the map. Nothing happens when
// the map is already the empty map. g_jca_empty_map "" turns it off.

Cvar g_jca_empty_map = Cvar("g_jca_empty_map", "wfca1", 0);
Cvar g_jca_empty_map_delay = Cvar("g_jca_empty_map_delay", "30", 0); // seconds

const uint EMPTY_MAP_CHECK_MS = 1000;

class EmptyMapReset {
    uint nextCheck = 0;
    uint emptySince = 0; // levelTime the server was first seen empty, 0 while someone is on
    bool changing = false;

    bool humansOn() {
        for (int i = 0; i < maxClients; i++) {
            Client@ client = @G_GetClient(i);
            if (@client == null || client.state() < CS_CONNECTING || client.isBot()
                || cameraDirector.isBroadcaster(client)) {
                continue;
            }
            return true;
        }
        return false;
    }

    // Called every frame from GT_ThinkRules.
    void think() {
        if (this.changing || levelTime < this.nextCheck) {
            return;
        }
        this.nextCheck = levelTime + EMPTY_MAP_CHECK_MS;

        String target = g_jca_empty_map.string;
        if (target.len() == 0 || target.tolower() == Cvar("mapname", "", 0).string.tolower()
            || this.humansOn()) {
            this.emptySince = 0;
            return;
        }
        if (this.emptySince == 0) {
            this.emptySince = levelTime;
            return;
        }
        if (levelTime - this.emptySince < uint(g_jca_empty_map_delay.integer) * 1000) {
            return;
        }
        this.changing = true;
        G_Print("Server empty: loading " + target + "\n");
        G_CmdExecute("gamemap \"" + target + "\"\n");
    }
}

EmptyMapReset emptyMapReset;
