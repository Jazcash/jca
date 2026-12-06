// Console chat over rcon (2026-12-06): `set g_jca_say "<message>"` prints <message> to everyone's
// chat as "console: <message>", the same as the engine's `say` from the server's own terminal.
//
// Why not just rcon `say`: the engine's rcon handler (sv_oob.c) rebuilds the command with every word
// in its own quotes ("say" "hi" "all"), the server's `say` (Cmd_ConsoleSay_f) prints the raw rest of
// the line, and G_ChatMsg turns the quotes into apostrophes, so players saw 'hi' 'all'. `set` reads
// its arguments one by one, so the quoting doesn't hurt it. jazcash.com's admin console and
// scripts/rcon.py rewrite `say <message>` into this. The script can't take over the engine's `say`
// (G_RegisterCommand is for client commands only).
//
// Sent the way G_ChatMsg does it (`ch 0 "<msg>"`, entity 0 = console), with double quotes turned
// into apostrophes as it does, and mirrored to the server log as "^2console: <msg>".

Cvar g_jca_say = Cvar("g_jca_say", "", 0);

class ConsoleSay {
    bool started = false;

    // Called every frame from GT_ThinkRules.
    void think() {
        String msg = g_jca_say.string;
        if (msg.len() == 0) {
            this.started = true;
            return;
        }
        g_jca_say.set("");
        // a value left from before this map load (or set while the gametype didn't run it) is stale
        if (!this.started) {
            this.started = true;
            return;
        }
        msg = msg.replace("\"", "'").replace("\n", " ").replace("\r", " ");

        String cmd = "ch 0 \"" + msg + "\"";
        for (int i = 0; i < maxClients; i++) {
            Client@ client = @G_GetClient(i);
            if (@client == null || client.state() < CS_SPAWNED) {
                continue;
            }
            client.execGameCommand(cmd);
        }
        G_Print(S_COLOR_GREEN + "console: " + msg + "\n");
    }
}

ConsoleSay consoleSay;
