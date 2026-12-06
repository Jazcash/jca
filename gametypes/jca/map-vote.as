// End-of-game map vote. When a game finishes (POSTMATCH), three random maps from g_maplist (never
// the current one) are offered to everyone on the server. The most votes wins, a tie goes to a
// random one of the tied maps, and no votes at all to a random one of the three.
//
// The menu is our own UI page, ui/porkui/jca_mapvote_v<N>.rml (source ui/jca_mapvote.rml), opened
// with the "meop" game command (cgame CG_SC_MenuOpen -> menu_open). It's the three maps with their
// levelshots and live vote bars on a plain panel, without the stock menu's box. Clicking one sends
// "mapvote <n>", which reaches GT_Command; `mapvote` alone reopens the page. The pictures are plain
// <img src="/gfx/jca_levelshots/<map>.jpg"> (the stock <levelshot> element never loads anything in the
// current client, see ui/jca_mapvote.rml, and LEVELSHOTS_DIR for why not levelshots/), and showMenu
// tells the page which maps have one (pictureCode); a map with only its own levelshot gets
// <img src="/levelshots/<map>.jpg">, the rest the game's "unknown map" picture. Our pictures are in
// assets/jca_levelshots_v<N>.pk3 (scripts/build-levelshots-pak.sh, ~6MB), on the pure list. The page is assets/jca_mapvote_v<N>.pk3
// (scripts/build-mapvote-pak.sh, a few KB). Both are put on the pure list at map load like the flags pak
// (flags.as has the rules: no "pure" in the name, a new version whenever the contents change, since a
// client with an older copy under the same name fails the pure check; clients also cache pages by
// name, so MAPVOTE_PAGE must change with it).
// If the page ever misbehaves, `g_jca_mapvote_page 0` (rcon, live) falls back to the stock custom
// menu ("mecu", cgame CG_SC_MenuCustom -> ui/porkui/custom.rml) with plain stacked map names.
//
// The script can't set the engine's next map (level.forcemap), so when the vote closes it runs
// "gamemap <winner>" itself, the same command the engine's G_ExitLevel uses. Until then
// GT_MatchStateFinished holds POSTMATCH (holding()).
//
// Which match ends get a vote: every POSTMATCH except a passed `callvote map` (forcing). The engine runs
// its own callvotes and never tells the gametype which one passed; map, nextmap and restart all just end
// the match (G_EndMatch). So `callvote map` is taken over here (G_RegisterCallvote in GT_InitGametype
// replaces the engine's: validateCallvote/callvotePassed, which load the map the same way as a won vote),
// `callvote restart` is turned off (g_disable_vote_restart 1 in server.cfg, Jazcash 2026-12-04), and any
// other end of a match is a game reaching its limit or a passed `callvote nextmap`, which both get the
// vote (nextmap went straight to the next map in g_maplist before 2026-12-04). Also an opcall restart,
// rcon `match restart`/`match advance` and the engine's "Not enough players left" abort: use rcon `map`
// to change map without a vote. g_maplist is left alone, so map-pool.as is unaffected. With nobody human
// on the server, or fewer than 2 other maps, there is no vote and the engine's own rotation
// (g_maprotation) picks the next map as before.
//
// Titles: the page shows each map's friendly name (the "Name" column on jazcash.com/jca/maps) under its
// file name. The script API has no map titles (ML_GetMapByNum's wrapper drops them, and most are in the
// .bsp's worldspawn, which G_LoadFile can't read), so jazcash.com writes MAPVOTE_TITLES_FILE
// ("<map> <title>" per line, server/utils/jca/maps.ts writeMapTitles there) and show() looks the three
// up in it, putting them in MAPVOTE_TITLE_CS + 0..2 for the page. A map without one shows its name only.

Cvar g_jca_mapvote("g_jca_mapvote", "1", 0);               // 0 turns the vote off
Cvar g_jca_mapvote_time("g_jca_mapvote_time", "15", 0);    // seconds the vote stays open
Cvar g_jca_mapvote_delay("g_jca_mapvote_delay", "5", 0);   // seconds of final scoreboard before the vote page
Cvar g_jca_mapvote_page("g_jca_mapvote_page", "1", 0); // 0 uses the stock menu with plain names

const uint MAPVOTE_CHOICES = 3;
const uint MAPVOTE_RESULT_MS = 2000; // the result is shown this long before the map loads
const String MAPVOTE_PAGE = "jca_mapvote_v8"; // the page in the pak, VERSION in scripts/build-mapvote-pak.sh
// the previous page, used instead while the server hasn't loaded the new pak yet (paks load at a restart).
// It takes the old <pics> ("1"/"0", pictures at levelshots/<map>.jpg), see showMenu
const String MAPVOTE_PAGE_PREV = "jca_mapvote_v7";
// Our pictures live here since levelshots v3 and page v8, not in levelshots/: the stock <levelshot> element
// (callvote map menu, server browser) never loads a picture in the current client and caches the fallback
// (gfx/ui/unknownmap, the Warfork logo) as shader "levelshots/<map>", the same name <img src="/levelshots/<map>.jpg">
// asks for, so the vote showed the logo or nothing for maps the player had seen in those menus
const String LEVELSHOTS_DIR = "gfx/jca_levelshots/"; // DIR in scripts/build-levelshots-pak.sh, and the page
const String LEVELSHOTS_PROBE = LEVELSHOTS_DIR + "jca_levelshots_v3.txt"; // only in the levelshots pak, VERSION in scripts/build-levelshots-pak.sh
// the previous version (old layout, for MAPVOTE_PAGE_PREV), pure-listed instead while the server hasn't
// loaded the new pak yet, so a deploy before that restart doesn't leave the vote without pictures
const String LEVELSHOTS_PROBE_PREV = "levelshots/jca_levelshots_v1.txt";
// only in the levelshot shaders pak (ui/shaders/zz_jca_levelshots.shader: overrides map paks that define their
// own "levelshots/<map>" shader, which hides our picture, e.g. 50u1ca1), VERSION in scripts/build-levelshot-shaders-pak.sh
const String LEVELSHOT_SHADERS_PROBE = "levelshots/jca_lsshaders_v1.txt";

// Live tally for the page's vote bars: "<votes 1> <votes 2> <votes 3> <voters>", or "" when no vote
// is on. CS_GENERAL and +1 are the alive counts (GT_ThinkRules). The UI script has no name for
// CS_GENERAL, so showMenu passes the index to the page, which polls it (game.cs).
const int MAPVOTE_CS = CS_GENERAL + 2;
// each choice's title (MAPVOTE_TITLE_CS + i), "" when unknown; the page reads them from MAPVOTE_CS + 1
const int MAPVOTE_TITLE_CS = MAPVOTE_CS + 1;
const String MAPVOTE_TITLES_FILE = "stats/jca-maptitles.txt";
const uint MAPVOTE_TITLE_MAX = 100; // bytes; configstrings hold 127

class MapVote {
    array<String> choices;
    array<int> votes(maxClients); // per client: choice index, or -1
    bool open = false;
    bool done = false; // result announced, waiting to load
    bool forcing = false; // set by callvotePassed only around its own launchState(POSTMATCH): no vote for that one
    bool shown = false; // the page has been sent (open stays true from the end of the game)
    uint openedAt = 0;
    String published = ""; // last value set on MAPVOTE_CS
    uint doneAt = 0;
    String winner;

    // call from GT_InitGametype: G_PureFile only works while the map is loading
    void precache() {
        String probe = "ui/porkui/" + this.page() + ".rml"; // any file in the pak
        if (G_FileExists(probe)) {
            G_PureFile(probe);
        }
        if (G_FileExists(LEVELSHOTS_PROBE)) {
            G_PureFile(LEVELSHOTS_PROBE);
        } else if (G_FileExists(LEVELSHOTS_PROBE_PREV)) {
            G_PureFile(LEVELSHOTS_PROBE_PREV);
        }
        if (G_FileExists(LEVELSHOT_SHADERS_PROBE)) {
            G_PureFile(LEVELSHOT_SHADERS_PROBE);
        }
    }

    // GT_MatchStateFinished returns false while this is true, so POSTMATCH doesn't end
    bool holding() {
        return this.open || this.done;
    }

    bool isVoter(Client@ client) {
        return @client != null && !client.isBot() && client.state() >= CS_SPAWNED && !cameraDirector.isBroadcaster(client);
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
        if (this.forcing || g_jca_mapvote.integer == 0 || this.humans() == 0) {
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
        this.shown = false;
        this.openedAt = levelTime; // think() shows the page after g_jca_mapvote_delay
    }

    // the page and the chat line, once the final scoreboard has had its g_jca_mapvote_delay
    void show() {
        this.shown = true;
        this.openedAt = levelTime; // g_jca_mapvote_time counts from here
        this.publish(true); // before the page goes out, so its first poll has the tally
        this.publishTitles();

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

    // title of each choice into MAPVOTE_TITLE_CS + i, from jazcash.com's titles file
    void publishTitles() {
        Dictionary titles;
        if (G_FileExists(MAPVOTE_TITLES_FILE)) {
            array<String@>@ lines = StringUtils::Split(G_LoadFile(MAPVOTE_TITLES_FILE), "\n");
            for (uint i = 0; i < lines.length(); i++) {
                String line = lines[i].trim();
                uint sp = line.locate(" ", 0);
                if (sp == 0 || sp >= line.length()) {
                    continue;
                }
                titles.set(line.substr(0, sp).tolower(), line.substr(sp + 1).trim());
            }
        }
        for (uint i = 0; i < MAPVOTE_CHOICES; i++) {
            String title = "";
            if (i < this.choices.length()) {
                titles.get(this.choices[i].tolower(), title);
            }
            G_ConfigString(MAPVOTE_TITLE_CS + int(i), this.safeTitle(title));
        }
    }

    // fit for a configstring (never a quote, see CLAUDE.md) and for the page's RML
    String safeTitle(const String& in title) {
        String res = "";
        for (uint i = 0; i < title.length() && res.length() < MAPVOTE_TITLE_MAX; i++) {
            String c = title.substr(i, 1);
            if (c == "\"" || c == "<" || c == ">" || c == "&" || c == "\\" || c == "^" || c == "\r" || c == "\t") {
                continue;
            }
            res += c;
        }
        return res.trim();
    }

    // the page to open: the new one once its pak is loaded (needs a restart), else the previous one
    String page() {
        return G_FileExists("ui/porkui/" + MAPVOTE_PAGE + ".rml") ? MAPVOTE_PAGE : MAPVOTE_PAGE_PREV;
    }

    // a levelshot in any pak the server has (ours, or the map's own; the renderer tries tga/jpg/png)
    bool hasLevelshot(const String& in map) {
        String base = "levelshots/" + map;
        return G_FileExists(base + ".jpg") || G_FileExists(base + ".png") || G_FileExists(base + ".tga");
    }

    // the page's <pics> character for a map: "1" our picture (LEVELSHOTS_DIR), "2" only a levelshot (the
    // map pak's own, at levelshots/<map>; can still show the logo, see LEVELSHOTS_DIR), "0" none.
    // The previous page only knows "1" = levelshots/<map>
    String pictureCode(const String& in map, bool newPage) {
        if (!newPage) {
            return this.hasLevelshot(map) ? "1" : "0";
        }
        if (G_FileExists(LEVELSHOTS_DIR + map + ".jpg")) {
            return "1";
        }
        return this.hasLevelshot(map) ? "2" : "0";
    }

    void showMenu(Client@ client) {
        String cmd;
        if (g_jca_mapvote_page.integer != 0) {
            String page = this.page();
            cmd = "meop " + page;
            for (uint i = 0; i < this.choices.length(); i++) {
                cmd += " \"" + this.choices[i] + "\"";
            }
            cmd += " " + MAPVOTE_CS + " ";
            for (uint i = 0; i < this.choices.length(); i++) {
                cmd += this.pictureCode(this.choices[i], page == MAPVOTE_PAGE);
            }
        } else {
            cmd = "mecu \"Vote for the next map\"";
            for (uint i = 0; i < this.choices.length(); i++) {
                cmd += " \"" + this.choices[i] + "\" \"mapvote " + (i + 1) + "\"";
            }
        }
        client.execGameCommand(cmd);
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

    // keeps MAPVOTE_CS up to date; configstrings go to every client, so only set it on a change
    void publish(bool on) {
        String value = "";
        if (on) {
            for (uint i = 0; i < this.choices.length(); i++) {
                value += this.count(int(i)) + " ";
            }
            value += this.humans();
        }
        if (value != this.published) {
            this.published = value;
            G_ConfigString(MAPVOTE_CS, value);
        }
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
            if (this.shown) {
                this.showMenu(client); // reopen the menu
            }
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
            // votes are secret: nobody is told who voted for what, only the totals
            client.printMessage("You voted for ^3" + this.choices[n - 1] + "\n");
            if (g_jca_mapvote_page.integer == 0) {
                G_CenterPrintMsg(null, this.tally()); // the page shows bars instead
            }
        }
    }

    // the engine's spelling of an installed map, or "" if there's none by that name (any case)
    String findMap(const String& in name) {
        String want = name.tolower();
        for (int i = 0; ; i++) {
            const String@ map = ML_GetMapByNum(i);
            if (@map == null || map.empty()) {
                return "";
            }
            if (map.tolower() == want) {
                return map;
            }
        }
        return "";
    }

    // "callvotevalidate map <name>": the engine's checks (G_VoteMapValidate), minus the map pool (off here).
    // The engine also calls this every frame while the vote runs, so it prints only when the vote is invalid.
    bool validateCallvote(Client@ client, const String& in arg) {
        String name = arg.trim();
        if (name.empty()) {
            client.printMessage("Usage: callvote map <name>. The maps are listed on jazcash.com/jca/maps\n");
            return false;
        }
        if (name.tolower() == Cvar("mapname", "", 0).string.tolower()) {
            client.printMessage("^1You are already on that map\n");
            return false;
        }
        if (this.findMap(name).empty()) {
            client.printMessage("^1No such map available on this server\n");
            return false;
        }
        return true;
    }

    // "callvotepassed map <name>": ends the match if it's still on (no vote for that end), drops a map vote
    // that's running, and loads the map MAPVOTE_RESULT_MS later through think()
    void callvotePassed(const String& in arg) {
        String map = this.findMap(arg.trim());
        if (map.empty()) {
            return;
        }
        this.open = false;
        this.done = false;
        this.publish(false);
        if (match.getState() < MATCH_STATE_POSTMATCH) {
            this.forcing = true;
            match.launchState(MATCH_STATE_POSTMATCH);
            this.forcing = false;
        }
        this.winner = map;
        G_PrintMsg(null, "^7Next map: ^3" + map + "\n");
        G_CenterPrintMsg(null, "Next map: ^3" + map);
        this.done = true;
        this.doneAt = levelTime;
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
        if (!this.shown) {
            if (levelTime - this.openedAt >= uint(g_jca_mapvote_delay.integer) * 1000) {
                this.show();
            }
            return;
        }
        this.publish(true); // also once more after the last vote, so the bars show the final count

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
        array<int> counts;
        for (uint i = 0; i < this.choices.length(); i++) {
            int c = this.count(int(i));
            counts.insertLast(c);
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
        statsLog.mapVoted(this.choices, counts, voters, this.winner); // for jazcash.com/jca/maps popularity
        G_PrintMsg(null, "^7Next map: ^3" + this.winner + "^7" + how + "\n");
        G_CenterPrintMsg(null, "Next map: ^3" + this.winner);
        this.done = true;
        this.doneAt = levelTime;
    }
}

MapVote mapVote;
