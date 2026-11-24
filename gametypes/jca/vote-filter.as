// Spectators only count towards a callvote's required yes votes if they vote.
//
// The engine (G_CallVotes_CheckState) counts every connected human as a voter, except
// anyone whose lastActivity is older than g_inactivity_maxtime who hasn't voted. Any input
// or command refreshes lastActivity, so spectators who are half-watching (or idly moving
// the mouse) still raise the number of yes votes needed. The engine's "vote" command can't
// be blocked or replaced from script, but lastActivity is writable: every frame this makes
// each spectator look idle. The engine checks the vote at the start of a frame, so a
// spectator counts only if they voted (or, rarely, if their input reached the server in
// the one frame since the last write; the next check, a second later, fixes that).
//
// lastActivity is otherwise only used to move idle team players to spectator, which never
// applies to spectators, and the real value is restored as soon as they join a team.

Cvar g_inactivity_maxtime = Cvar("g_inactivity_maxtime", "", 0); // engine cvar, set in jca.cfg

class SpectatorVoteFilter {
    array<uint> written; // value we last wrote to each slot's lastActivity, 0 if none

    SpectatorVoteFilter() {
        this.written.resize(maxClients);
    }

    // called from GT_ThinkRules
    void think() {
        // the engine only ignores idle voters when g_inactivity_maxtime > 0, and the value
        // must be nonzero (0 means "never active" and is ignored) and old enough
        float maxtime = g_inactivity_maxtime.value;
        if (maxtime <= 0 || float(levelTime) <= maxtime * 1000.0f + 1000.0f) {
            return;
        }
        uint stale = 1;

        for (int i = 0; i < maxClients; i++) {
            Client@ client = @G_GetClient(i);
            if (@client == null || client.state() < CS_SPAWNED || client.isBot()) {
                continue;
            }

            if (client.team == TEAM_SPECTATOR) {
                client.lastActivity = stale;
                this.written[i] = stale;
            } else if (this.written[i] != 0) {
                this.restore(client);
            }
        }
    }

    // A spectator joined a team: give them a fresh lastActivity, or the engine would move
    // them straight back to spectator as idle. Also called from GT_PlayerRespawn, since
    // team moves can happen between frames (join command, callvote put, rebalance).
    void restore(Client@ client) {
        int i = client.playerNum;
        if (this.written[i] == 0) {
            return;
        }
        if (client.lastActivity == this.written[i]) {
            client.lastActivity = levelTime;
        }
        this.written[i] = 0;
    }

    // connect/disconnect: the slot may be reused by someone else
    void reset(Client@ client) {
        this.written[client.playerNum] = 0;
    }
}

SpectatorVoteFilter spectatorVoteFilter;
