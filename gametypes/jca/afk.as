// AFK check at "Fight!" (Jazcash, 2026-12-15): anyone on a team who hasn't touched their
// controls since the round's countdown began is moved to spectator just before the round
// starts, before RatingSystem.roundStarted reads the teams. An AFK player would otherwise
// count towards their team's rating total and drag their teammates' win chance and rating
// changes down without playing.
//
// "Activity" is the engine's client.lastActivity (level.time of the last movement key, any
// button, a mouse-look change or any client command other than the automatic cvarinfo reply;
// G_Client_UpdateActivity in p_client.cpp / g_cmds.cpp). The countdown starts with everyone's
// respawn (cCARound PREROUND, ~7s), so that's the window.
//
// This replaces the engine's mid-round removal (gametype.removeInactivePlayers, g_inactivity_maxtime
// 30s), which is now always off. g_inactivity_maxtime stays set: callvotes use it to ignore idle
// voters (vote-filter.as).
//
// g_jca_afk_check 0 (rcon) turns it off.

Cvar g_jca_afk_check = Cvar("g_jca_afk_check", "1", 0);

class AfkCheck {
    uint countdownStart = 0;

    // called when the countdown starts, before the respawns
    void roundCountdown() {
        this.countdownStart = levelTime;
    }

    // called on the switch to ROUND, before anything reads the teams
    void roundStarted() {
        if (g_jca_afk_check.integer == 0 || this.countdownStart == 0) {
            return;
        }

        // collect first: moving a player changes the team lists
        array<Client@> idle;
        for (int t = TEAM_ALPHA; t <= TEAM_BETA; t++) {
            Team@ team = @G_GetTeam(t);
            for (int j = 0; @team.ent(j) != null; j++) {
                Client@ client = @team.ent(j).client;
                if (@client == null || client.isBot() || client.state() < CS_SPAWNED) {
                    continue;
                }
                // 0 means unknown, which the engine never treats as idle either
                uint last = client.lastActivity;
                if (last != 0 && last < this.countdownStart) {
                    idle.insertLast(@client);
                }
            }
        }

        for (uint i = 0; i < idle.length(); i++) {
            Client@ client = @idle[i];
            client.team = TEAM_SPECTATOR;
            client.respawn(true);
            client.printMessage(S_COLOR_YELLOW + "You were moved to spectator for not moving during the countdown. Type "
                + S_COLOR_WHITE + "join" + S_COLOR_YELLOW + " to play again.\n");
            G_PrintMsg(null, displayName(client) + S_COLOR_YELLOW + " was moved to spectator for being AFK\n");
        }

        this.countdownStart = 0;
    }
}

AfkCheck afkCheck;
