// ClientSettings: reads some of each player's client cvars (mouse, fov, resolution, crosshair, HUD,
// volumes, discord_id) once per connection and logs them as a "cvars" stats line, for jazcash.com's
// smurf detection: Warfork keeps one config per install, not per Steam account, so two accounts on
// the same PC usually report identical settings, even through a VPN.
//
// The engine's own "cvarcheck <slot> <cvar>" server command asks the client for a cvar; the client
// answers silently with a "cvarinfo <name> <value>" command ("not found" if it's empty or doesn't
// exist), which reaches GT_Command. One cvar is asked at a time per player, so the reliable command
// buffers never fill up. A player who never answers (a modified client) is skipped after a timeout.
//
// Done slots are kept in the plain cvar g_jca_settings_done ("<slot>:<steam id> ..."), so map loads
// (which reset the script, and fire enterGame again) don't ask again; a disconnect clears the slot.

const array<String> CLIENT_SETTINGS_CVARS = {
    "sensitivity", "m_pitch", "m_yaw", "m_accel", "m_accelStyle", "m_accelOffset", "m_filter", "m_sensCap", "zoomsens",
    "fov", "zoomfov", "cg_handOffset", "cg_gun", "cg_gunbob", "cg_viewBob",
    "vid_width", "vid_height", "vid_fullscreen", "vid_displayfrequency", "r_picmip", "r_swapinterval", "r_gamma",
    "r_texturefilter", "cl_maxfps", "gl_max_texture_size",
    "cg_crosshair", "cg_crosshair_size", "cg_crosshair_color", "cg_crosshair_strong", "cg_crosshair_strong_size",
    "cg_crosshair_damage_color", "cg_clientHUD", "cg_showFPS", "cg_showSpeed", "cg_strafeHUD", "cg_weaponFlashes",
    "cg_outlinePlayers", "cg_forceMyTeamAlpha",
    "cg_teamALPHAmodel", "cg_teamBETAmodel", "cg_teamPLAYERSmodel", "cg_teamALPHAcolor", "cg_teamBETAcolor", "cg_teamPLAYERScolor",
    "s_volume", "s_musicvolume", "cg_volume_effects", "cg_volume_announcer", "cg_volume_hitsound",
    "discord_id"
};
const uint CLIENT_SETTINGS_TIMEOUT_MS = 4000; // per cvar
const uint CLIENT_SETTINGS_START_DELAY_MS = 3000; // after enterGame, so the connect burst is over

Cvar g_jca_settings_done("g_jca_settings_done", "", 0);

class ClientSettingsQuery {
    bool active = false;
    String steamId;
    uint next = 0; // index into CLIENT_SETTINGS_CVARS
    uint sentAt = 0; // 0 = nothing outstanding
    uint startAt = 0;
    array<String> names;
    array<String> values;
}

class ClientSettings {
    array<ClientSettingsQuery> queries;

    ClientSettings() {
        // fixed size: maxClients may not be set yet when globals are constructed
        this.queries.resize(256);
    }

    String doneKey(Client@ client) {
        return client.playerNum + ":" + this.queries[client.playerNum].steamId;
    }

    bool isDone(int slot, const String &in id) {
        String key = slot + ":" + id;
        for (int i = 0;; i++) {
            String token = g_jca_settings_done.string.getToken(i);
            if (token.empty()) {
                return false;
            }
            if (token == key) {
                return true;
            }
        }
        return false;
    }

    void setDone(int slot, const String &in id) {
        String prefix = slot + ":";
        String kept = "";
        for (int i = 0;; i++) {
            String token = g_jca_settings_done.string.getToken(i);
            if (token.empty()) {
                break;
            }
            if (token.substr(0, prefix.length()) != prefix) {
                kept += (kept.empty() ? "" : " ") + token;
            }
        }
        if (!id.empty()) {
            kept += (kept.empty() ? "" : " ") + prefix + id;
        }
        g_jca_settings_done.set(kept);
    }

    // On enterGame. Real players with a Steam ID only (statsLog.steamIdOf skips bots).
    void start(Client@ client) {
        if (@client == null || client.isBot()) {
            return;
        }
        String id = statsLog.steamIdOf(client);
        int slot = client.playerNum;
        if (id.empty() || slot < 0 || slot >= int(this.queries.length()) || this.isDone(slot, id)) {
            return;
        }
        ClientSettingsQuery@ q = this.queries[slot];
        q.active = true;
        q.steamId = id;
        q.next = 0;
        q.sentAt = 0;
        q.startAt = levelTime + CLIENT_SETTINGS_START_DELAY_MS;
        q.names.resize(0);
        q.values.resize(0);
    }

    // On disconnect: the slot may be reused by someone else.
    void reset(Client@ client) {
        if (@client == null || client.playerNum < 0 || client.playerNum >= int(this.queries.length())) {
            return;
        }
        this.queries[client.playerNum].active = false;
        this.setDone(client.playerNum, "");
    }

    void think() {
        for (int i = 0; i < maxClients; i++) {
            ClientSettingsQuery@ q = this.queries[i];
            if (!q.active || levelTime < q.startAt) {
                continue;
            }
            Client@ client = G_GetClient(i);
            if (@client == null || client.state() < CS_SPAWNED || statsLog.steamIdOf(client) != q.steamId) {
                q.active = false;
                continue;
            }
            if (q.sentAt != 0) {
                if (levelTime - q.sentAt < CLIENT_SETTINGS_TIMEOUT_MS) {
                    continue;
                }
                q.next++; // no answer, skip it
                q.sentAt = 0;
            }
            if (q.next >= CLIENT_SETTINGS_CVARS.length()) {
                this.finish(client, q);
                continue;
            }
            G_CmdExecute("cvarcheck " + i + " \"" + CLIENT_SETTINGS_CVARS[q.next] + "\"\n");
            q.sentAt = levelTime;
        }
    }

    // From GT_Command "cvarinfo". Returns false if it wasn't an answer to us.
    bool response(Client@ client, const String &in argsString) {
        if (@client == null || client.playerNum < 0 || client.playerNum >= int(this.queries.length())) {
            return false;
        }
        ClientSettingsQuery@ q = this.queries[client.playerNum];
        String name = argsString.getToken(0);
        if (!q.active || q.sentAt == 0 || q.next >= CLIENT_SETTINGS_CVARS.length() || name != CLIENT_SETTINGS_CVARS[q.next]) {
            return false;
        }
        String value = argsString.getToken(1);
        if (value != "not found") {
            q.names.insertLast(name);
            q.values.insertLast(value);
        }
        q.next++;
        q.sentAt = 0;
        return true;
    }

    void finish(Client@ client, ClientSettingsQuery@ q) {
        q.active = false;
        this.setDone(client.playerNum, q.steamId);
        statsLog.clientSettings(q.steamId, q.names, q.values);
    }
}

ClientSettings clientSettings;
