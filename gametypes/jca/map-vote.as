// End-of-game map vote. When a game finishes (POSTMATCH), three random maps from g_maplist (never
// the current one) are offered to everyone on the server. The most votes wins, a tie goes to a
// random one of the tied maps, and no votes at all to a random one of the three.
//
// The menu is the stock in-game "custom" menu that the client opens on the "mecu" game command
// (cgame CG_SC_MenuCustom -> ui/porkui/custom.rml, also used by stock bomb/ctftactics). Clicking a
// button sends "mapvote <n>", which reaches GT_Command. custom.rml writes the button labels into
// the page as raw RML, so a label can hold any markup: that is how the maps are shown side by side
// with pictures (pictureRow). The label is double-quoted on the way through, so the markup must
// only use single quotes. If the pictures ever break a client's menu, `g_jca_mapvote_images 0`
// (rcon, live) sends plain stacked names.
//
// The pictures are gfx/jca/maps/<map>.jpg in assets/jca_mapshots_v2.pk3 (scripts/build-mapshots.sh),
// put on the pure list at map load like the flags pak (flags.as has the rules: no "pure" in the
// name, bump the version when the contents change). A client only has a map's own levelshot if it
// has downloaded that map, which is why we ship our own copies.
//
// The script can't set the engine's next map (level.forcemap), so when the vote closes it runs
// "gamemap <winner>" itself, the same command the engine's G_ExitLevel uses. Until then
// GT_MatchStateFinished holds POSTMATCH (holding()). Only a game that reaches its score/time limit
// gets a vote (gameFinished): callvote map, nextmap and restart also pass through POSTMATCH (the
// engine's G_EndMatch) with their own next map already decided. g_maplist is left alone, so map-pool.as and
// `callvote map` are unaffected. With nobody human on the server, or fewer than 2 other maps, there
// is no vote and the engine's own rotation (g_maprotation) picks the next map as before.

Cvar g_jca_mapvote("g_jca_mapvote", "1", 0);               // 0 turns the vote off
Cvar g_jca_mapvote_time("g_jca_mapvote_time", "15", 0);    // seconds the vote stays open
Cvar g_jca_mapvote_images("g_jca_mapvote_images", "1", 0); // 0 sends names without pictures

const uint MAPVOTE_CHOICES = 3;
const uint MAPVOTE_RESULT_MS = 2000; // the result is shown this long before the map loads
const String MAPVOTE_TITLE = "Vote for the next map";
// longest picture-row label (pictureRow): 1024 minus the rest of the client's menu_open line, with margin
const uint MAPVOTE_MAX_LABEL = 920;
const uint MAPVOTE_ROW_W = 840; // dp: three buttons of 256 + 2*4 padding + 2*4 margin = 816, plus slack
// (the stock button style's 8dp padding made 264dp-wide ones wrap the third map onto a second line)

class MapVote {
    array<String> choices;
    array<int> votes(maxClients); // per client: choice index, or -1
    bool open = false;
    bool done = false; // result announced, waiting to load
    bool gameFinished = false; // set by GT_ThinkRules only around the launchState that ends a game
    uint openedAt = 0;
    uint doneAt = 0;
    String winner;

    // call from GT_InitGametype: G_PureFile only works while the map is loading
    void precache() {
        String probe = "gfx/jca/maps/wfca1.jpg"; // any file in the pak
        if (G_FileExists(probe)) {
            G_PureFile(probe);
        }
    }

    // GT_MatchStateFinished returns false while this is true, so POSTMATCH doesn't end
    bool holding() {
        return this.open || this.done;
    }

    bool isVoter(Client@ client) {
        return @client != null && !client.isBot() && client.state() >= CS_SPAWNED;
    }

    int humans() {
        int n = 0;
        for (int i = 0; i < maxClients; i++) {
            if (this.isVoter(G_GetClient(i))) {
                n++;
            }
        }
        return n;
    }

    // call when POSTMATCH starts
    void start() {
        this.open = false;
        this.done = false;
        if (!this.gameFinished || g_jca_mapvote.integer == 0 || this.humans() == 0) {
            return;
        }

        String current = Cvar("mapname", "", 0).string.tolower();
        array<String> pool;
        array<String@>@ maps = StringUtils::Split(Cvar("g_maplist", "", 0).string, " ");
        for (uint i = 0; i < maps.length(); i++) {
            String m = maps[i].trim();
            if (m.empty() || m.tolower() == current) {
                continue;
            }
            bool dup = false;
            for (uint j = 0; j < pool.length(); j++) {
                if (pool[j].tolower() == m.tolower()) {
                    dup = true;
                }
            }
            if (!dup) {
                pool.insertLast(m);
            }
        }
        if (pool.length() < 2) {
            return;
        }

        this.choices.resize(0);
        while (this.choices.length() < MAPVOTE_CHOICES && pool.length() > 0) {
            uint k = uint(rand()) % pool.length();
            this.choices.insertLast(pool[k]);
            pool.removeAt(k);
        }
        for (int i = 0; i < maxClients; i++) {
            this.votes[i] = -1;
        }
        this.open = true;
        this.openedAt = levelTime;

        String list = "";
        for (uint i = 0; i < this.choices.length(); i++) {
            list += (i > 0 ? "^7, " : "") + "^3" + (i + 1) + "^7 " + this.choices[i];
        }
        G_PrintMsg(null, "^7Vote for the next map: " + list
            + "^7. Click one, or type ^3mapvote <number>^7 in the console.\n");

        for (int i = 0; i < maxClients; i++) {
            Client@ client = G_GetClient(i);
            if (this.isVoter(client)) {
                this.showMenu(client);
            }
        }
    }

    void showMenu(Client@ client) {
        String row = g_jca_mapvote_images.integer != 0 ? this.pictureRow() : "";
        if (!row.empty()) {
            client.execGameCommand("mecu \"" + MAPVOTE_TITLE + "\" \"" + row + "\" \"\"");
            return;
        }
        // plain names, one button each, stacked
        String cmd = "mecu \"" + MAPVOTE_TITLE + "\"";
        for (uint i = 0; i < this.choices.length(); i++) {
            cmd += " \"" + this.choices[i] + "\" \"mapvote " + (i + 1) + "\"";
        }
        client.execGameCommand(cmd);
    }

    // The maps side by side with their pictures, as the label of a single menu entry, or "" if it
    // won't fit. custom.rml makes every entry a full-width block button (60% of the 360dp menu, so
    // stacked), and we only control what goes inside it. So the label closes that button straight
    // away (leaving it as a "Click a map" line, whose empty command just closes the menu), adds a
    // row of our own buttons with the same command/onclick attributes custom.rml gives its own, and
    // opens a hidden button for custom.rml's closing </button>. A second close() from the click
    // bubbling to an outer element is harmless (it just hides the UI again).
    // The menu frame is a fixed 360dp wide (ingame.rcss #modal-frame) and #menu-ingame clips its
    // overflow, so the row is wider than the frame, centred with a negative margin, and escapes the
    // clipping with libRocket's `clip:none` (inherited, so it covers the buttons too). Its own dark
    // background keeps the names readable where it hangs over the game. The whole client-side
    // "menu_open custom title ... btn1 \"<label>\" cmd1 \"\"" line must fit MAX_STRING_CHARS (1024):
    // CG_SC_MenuCustom cuts it off silently, hence the terse markup and the length check.
    String pictureRow() {
        String row = "Click a map to vote</button><div style='text-align:center;clip:none;width:"
            + MAPVOTE_ROW_W + "dp;margin-left:-" + (MAPVOTE_ROW_W - 360) / 2 + "dp;background-color:#101018e0;padding:6dp 0;'>";
        for (uint i = 0; i < this.choices.length(); i++) {
            String m = this.choices[i];
            String pic = "gfx/jca/maps/" + m + ".jpg";
            row += "<button command='cmd mapvote " + (i + 1) + "' onclick='$onCustomClick'"
                + " style='display:inline-block;width:256dp;padding:4dp;margin:0 4dp;'>"
                + (G_FileExists(pic) ? "<img src='/" + pic + "' style='width:250dp;height:140dp;'/>"
                                     : "<div style='height:140dp;'></div>")
                + "<br/>" + m + "</button>";
        }
        row += "</div><button style='display:none;'>";
        if (row.length() > MAPVOTE_MAX_LABEL) {
            return "";
        }
        return row;
    }

    int count(int choice) {
        int n = 0;
        for (int i = 0; i < maxClients; i++) {
            if (this.votes[i] == choice && this.isVoter(G_GetClient(i))) {
                n++;
            }
        }
        return n;
    }

    String tally() {
        String s = "";
        for (uint i = 0; i < this.choices.length(); i++) {
            s += (i > 0 ? "   " : "") + "^7" + this.choices[i] + " ^3" + this.count(int(i));
        }
        return s;
    }

    // the "mapvote <n>" client command
    void cmdVote(Client@ client, const String& in arg) {
        if (!this.open) {
            client.printMessage("There's no map vote right now.\n");
            return;
        }
        if (arg.empty()) {
            this.showMenu(client); // reopen the menu
            return;
        }
        int n = arg.toInt();
        if (n < 1 || n > int(this.choices.length())) {
            client.printMessage("Usage: mapvote 1-" + this.choices.length() + "\n");
            return;
        }
        int prev = this.votes[client.playerNum];
        this.votes[client.playerNum] = n - 1;
        if (prev != n - 1) {
            G_PrintMsg(null, client.name + "^7 voted for ^3" + this.choices[n - 1] + "\n");
            G_CenterPrintMsg(null, this.tally());
        }
    }

    // call every frame
    void think() {
        if (this.done) {
            if (levelTime - this.doneAt >= MAPVOTE_RESULT_MS) {
                this.done = false;
                match.stopAutorecord(); // GT_MatchStateFinished skipped it while the vote held POSTMATCH
                G_CmdExecute("gamemap \"" + this.winner + "\"\n");
            }
            return;
        }
        if (!this.open) {
            return;
        }

        int voters = this.humans();
        int voted = 0;
        for (int i = 0; i < maxClients; i++) {
            if (this.votes[i] >= 0 && this.isVoter(G_GetClient(i))) {
                voted++;
            }
        }
        uint limit = uint(g_jca_mapvote_time.integer) * 1000;
        if (voters > 0 && voted < voters && levelTime - this.openedAt < limit) {
            return;
        }

        // close: most votes wins, ties (including all zero) go to a random one of the tied maps
        this.open = false;
        int best = -1;
        array<uint> tied;
        for (uint i = 0; i < this.choices.length(); i++) {
            int c = this.count(int(i));
            if (c > best) {
                best = c;
                tied.resize(0);
            }
            if (c == best) {
                tied.insertLast(i);
            }
        }
        this.winner = this.choices[tied[uint(rand()) % tied.length()]];
        String how = best == 0 ? " (no votes, picked at random)"
            : tied.length() > 1 ? " (tie, picked at random)" : "";
        G_PrintMsg(null, "^7Next map: ^3" + this.winner + "^7" + how + "\n");
        G_CenterPrintMsg(null, "Next map: ^3" + this.winner);
        this.done = true;
        this.doneAt = levelTime;
    }
}

MapVote mapVote;
