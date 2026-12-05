// Anonymous mode: `callvote anon <0-3>`.
//   0  off
//   1  everyone's (players, spectators, bots) name is blank in the game (scoreboard, kill feed, chat, crosshair),
//      the Skill and flag columns are blank, and our own chat messages call them "Anonymous"
//   2  like 1, but a player who dies in a round is revealed to everyone until the next countdown
//   3  like 1, but everyone is revealed when a round ends, until the next countdown
// Ratings, stats and the events log are unaffected: the server still knows who everyone is.
//
// How: every name the game client draws (scoreboard %n, kill feed, chat "ch <entnum>", crosshair names,
// chasecam) comes from the player's configstring CS_PLAYERINFOS + playerNum, which the engine writes in
// G_UpdatePlayerInfoString (game/p_client.cpp) as "\name\..\steam_id\..\hand\..\color\..\m\..". The script
// may overwrite it (G_ConfigString only protects low indexes), so think() writes an anonymous version
// every frame. The engine dedupes unchanged configstrings, so that only costs traffic when something
// changed. The engine rewrites the real one whenever a player's userinfo changes (name, model, hand...)
// or Steam auth completes; the next think() replaces it in the same frame, but a modified client could
// still see that real string go past.
//   steam_id is left out of the anonymous string: the client fetches the scoreboard avatar from it (and
//   applies its block list by it, so blocks don't work while anon is on). That alone doesn't hide the
//   avatar in the current client (2.15, engine 82128e31): CG_LoadClientInfo only updates the Steam ID
//   and avatar when steam_id is present and non-zero, so the old ones stay. GT_ScoreboardMessage
//   therefore sends maxClients in the avatar column for hidden players, which the client's 'a' column
//   treats as out of range and draws nothing for. color is left out too (a
//   distinctive colour would give people away); "m" (model index, only used for vsays) and hand stay.
//
// Not possible: letting each player see their own name. A per-client "cs" can't be sent from script:
// execGameCommand goes to the client's cgame command list, which has no "cs" (only the client's
// reliable-command parser handles it).
//
// Not covered: the engine's own prints with the real name in them ("entered the game", "disconnected",
// "is now known as", inactivity kicks, callvote kick/mute texts), and the stats log, so jazcash.com's
// rounds pages show who played once a round is ingested. jca-live.json (the site's live page) is
// anonymised here. Hall of Fame medal lines wait until anon is off (they expire after a minute).
//
// The mode is a plain cvar, so it survives map changes, and like vamp it's reset when the last human
// leaves. Script callvotes always take exactly one argument.

Cvar g_jca_anon = Cvar("g_jca_anon", "0", 0);

const int ANON_MAX = 3;
const String ANON_NAME = "Anonymous"; // in our own messages, the players command and jca-live.json
// The name in the anonymous configstring: blank (Jazcash, 2026-12-05; it was ANON_NAME). A bare colour code,
// because the client (CG_LoadClientInfo) turns an empty name into "badname". Its cleanname is then empty,
// which the client handles (cg_cmds name completion skips it). Side effect: a chat line containing "^7"
// flashes the taskbar of every hidden player (cg_chat.cpp's own-name highlight), as "anonymous" did before.
const String ANON_INFO_NAME = "^7";

class AnonMode {
    array<bool> revealed; // by playerNum. mode 2: died this round
    bool revealAll = false; // mode 3: the round has ended
    int lastMode = 0;

    AnonMode() {
        this.revealed.resize(maxClients);
    }

    int mode() {
        int m = g_jca_anon.integer;
        return (m < 0 || m > ANON_MAX) ? 0 : m;
    }

    bool enabled() {
        return this.mode() > 0;
    }

    // whether this client's name is hidden right now
    bool hides(Client@ client) {
        if (!this.enabled() || @client == null) {
            return false;
        }
        if (this.revealAll) {
            return false;
        }
        int n = client.playerNum;
        return n < 0 || uint(n) >= this.revealed.length() || !this.revealed[n];
    }

    String modeText(int m) {
        switch (m) {
        case 1: return "names are hidden";
        case 2: return "names are hidden, players are revealed when they die";
        case 3: return "names are hidden, all players are revealed when the round ends";
        }
        return "off";
    }

    bool validate(Client@ client, const String &in arg) {
        if (arg.len() != 1 || arg != ("" + arg.toInt()) || arg.toInt() < 0 || arg.toInt() > ANON_MAX) {
            client.printMessage("Callvote anon expects 0 (off), 1 (anonymous), 2 (revealed on death) or 3 (revealed at round end)\n");
            return false;
        }
        if (arg.toInt() == this.mode()) {
            client.printMessage("Anon is already " + this.mode() + " (" + this.modeText(this.mode()) + ")\n");
            return false;
        }
        return true;
    }

    void passed(const String &in arg) {
        int value = arg.toInt();
        if (value < 0 || value > ANON_MAX) {
            value = 0;
        }
        g_jca_anon.set(value);
        this.think(); // names change before the message is drawn
        if (value > 0) {
            G_PrintMsg(null, "Anon mode " + S_COLOR_YELLOW + value + S_COLOR_WHITE + ": " + this.modeText(value)
                + ". Turn it off with " + S_COLOR_YELLOW + "callvote anon 0\n");
        } else {
            G_PrintMsg(null, "Anon mode off: names are shown again\n");
        }
    }

    // the configstring the engine would write (G_UpdatePlayerInfoString), or the anonymous version
    String playerInfo(Client@ client, bool anonymous) {
        String model = client.getUserInfoKey("model");
        if (model.empty() || model.locate("/", 0) < model.len() || model.locate("\\", 0) < model.len()
                || model.locate("..", 0) < model.len()) {
            model = "bigvic"; // DEFAULT_PLAYERMODEL
        }
        int m = G_ModelIndex("$models/players/" + model);

        if (anonymous) {
            return "\\name\\" + ANON_INFO_NAME + "\\hand\\" + client.hand + "\\m\\" + m;
        }
        String steamId = client.getUserInfoKey("steam_id");
        if (steamId.empty()) {
            steamId = "0";
        }
        String info = "\\name\\" + client.name + "\\steam_id\\" + steamId + "\\hand\\" + client.hand;
        String colour = client.getUserInfoKey("color");
        if (!colour.empty()) {
            info += "\\color\\" + colour;
        }
        return info + "\\m\\" + m;
    }

    void write(Client@ client) {
        if (@client == null || client.state() < CS_CONNECTED || client.name.empty()) {
            return;
        }
        G_ConfigString(CS_PLAYERINFOS + client.playerNum, this.playerInfo(client, this.hides(client)));
    }

    // every frame
    void think() {
        int m = this.mode();
        if (m == 0 && this.lastMode == 0) {
            return;
        }
        if (m != this.lastMode) {
            this.clearReveals();
        }
        this.lastMode = m;
        for (int i = 0; i < maxClients; i++) {
            this.write(@G_GetClient(i)); // with anon off this writes the real names back, once
        }
    }

    void clearReveals() {
        for (uint i = 0; i < this.revealed.length(); i++) {
            this.revealed[i] = false;
        }
        this.revealAll = false;
    }

    // the countdown of a new round: everyone is anonymous again
    void roundCountdown() {
        this.clearReveals();
    }

    // from the "kill" score event during ROUND
    void playerKilled(Entity@ target) {
        if (this.mode() != 2 || @target == null || @target.client == null) {
            return;
        }
        int n = target.playerNum;
        if (n >= 0 && uint(n) < this.revealed.length()) {
            this.revealed[n] = true;
            this.write(target.client);
        }
    }

    // ROUNDFINISHED, before the survivor and MVP messages
    void roundFinished() {
        if (this.mode() != 3) {
            return;
        }
        this.revealAll = true;
        this.think();
    }

    // Called from the "disconnect" score event (the leaving client still counts as connected).
    void clientLeft(Client@ leaving) {
        if (@leaving != null && leaving.playerNum >= 0 && uint(leaving.playerNum) < this.revealed.length()) {
            this.revealed[leaving.playerNum] = false;
        }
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
        g_jca_anon.set(0);
        G_Print("Server empty: anon disabled\n");
    }

    // our replacement for the engine's players/spectators commands, which print names and Steam IDs
    void cmdPlayers(Client@ caller, bool onlySpecs, const String &in cmd) {
        String msg = "num name            op steamid      \n--- --------------- -- -------------\n";
        int count = 0;
        for (int i = 0; i < maxClients; i++) {
            Client@ client = @G_GetClient(i);
            if (@client == null || client.state() < CS_SPAWNED) {
                continue;
            }
            if (onlySpecs && client.team != TEAM_SPECTATOR) {
                continue;
            }
            bool hidden = this.hides(client);
            String num = "" + i;
            while (num.len() < 3) {
                num = " " + num;
            }
            String name = hidden ? ANON_NAME : client.name.removeColorTokens();
            while (name.len() < 16) {
                name += " ";
            }
            String steamId = hidden ? "" : client.getUserInfoKey("steam_id");
            msg += num + " " + name + S_COLOR_WHITE + (client.isOperator ? "op" : "no") + " " + steamId + "\n";
            count++;
            if (msg.len() > 900) {
                caller.printMessage(msg);
                msg = "";
            }
        }
        msg += "--- --------------- -- -------------\n" + count + " " + cmd + "\n";
        caller.printMessage(msg);
    }
}

AnonMode anon;

// The name to show players in our own messages
String displayName(Client@ client) {
    if (@client == null) {
        return "";
    }
    return anon.hides(client) ? ANON_NAME : client.name;
}
