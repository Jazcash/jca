// Server title: keeps sv_hostname (the name in the server browser) at g_jca_hostname, with
// " - Vamp" on the end while vamp is on. Checked every frame so it follows a passed vamp vote
// or the empty-server reset straight away; the cvar is only written when the title changes.
//
// The engine reads sv_hostname fresh for every server-browser query (Warfork getinfo and the
// Steam A2S reply), so browsers see the new name on their next refresh. The in-game scoreboard
// header is CS_HOSTNAME, which the engine copies from sv_hostname only at map load and which
// scripts can't write (G_ConfigString write-protects it), so that catches up on the next map.
//
// g_jca_hostname is the base name; change it over rcon or in server.cfg instead of sv_hostname,
// which this overwrites.

Cvar g_jca_hostname = Cvar("g_jca_hostname", "JCA London", 0);
Cvar serverTitleHostname("sv_hostname", "", 0);

class ServerTitle {
    String baseName() {
        return g_jca_hostname.string;
    }

    String current() {
        String title = this.baseName();
        if (vamp.enabled()) {
            title += " - Vamp";
        }
        if (anon.enabled()) {
            title += " - Anon";
        }
        return title;
    }

    void think() {
        if (this.baseName().len() == 0) {
            return; // leave sv_hostname alone rather than blank it
        }
        String title = this.current();
        if (serverTitleHostname.string != title) {
            serverTitleHostname.set(title);
        }
    }
}

ServerTitle serverTitle;
