// Warmup tips: one tip per game, printed to chat during warmup about TIP_BEFORE_START_MS
// before the game starts (g_warmup_timelimit is 1 minute, so about halfway through).
// Tips go in order and loop; the next index is kept in the plain cvar g_jca_tip so map
// loads (which reload the script) carry on where the last game left off.
//
// The tips are set by admins on jazcash.com/jca/admin/tips (server/utils/jca/tips.ts there), which
// writes TIPS_FILE, one tip per line. It's read each time a tip is shown, so edits apply from the next
// game. While it doesn't exist or has no tips, the built-in TIPS below are used (the site also shows
// these as the starting list until the first save, by reading this file).
//
// Text is cyan; anything in {braces} (links, commands) is yellow. Never use a double
// quote: the engine strips them from printed messages.

const uint TIP_BEFORE_START_MS = 30000;
const String TIP_COLOR = S_COLOR_CYAN;
const String TIP_HIGHLIGHT = S_COLOR_YELLOW;
const String TIPS_FILE = "stats/jca-tips.txt";

const array<String> TIPS = {
    "Visit {jazcash.com/jca/about} to learn more about JCA and how skill ratings are calculated",
    "The current map pool is only temporary. Unpopular maps will be removed from the rotation over time",
    "Lag can sometimes be caused by bad routing to the server. Try a VPN",
    "Consider donating at {jazcash.com/jca/donate}. Donations only go towards server hosting and setting up servers in new regions",
    "Leave JCA questions and feedback in the JCA thread on the official Warfork Discord",
    "Only rounds with 2 or more players on each team are rated, to stop rating manipulation",
    "Hall of Fame awards are only given in rated rounds",
    "Leaving a round after Fight! will still be rated as if you played the round",
    "Anonymous mode can be enabled with {callvote anon 2}",
    "Visit {jazcash.com/jca/changes} to read about the latest JCA changes",
    "Vampiric mode can be enabled with {callvote vamp 30} (30% lifesteal). Vamp rounds aren't rated",
    "Teams are autobalanced sparingly, to keep teams together where possible. This is still experimental and may change",
    "Skill ratings use OpenSkill. Read more at {jazcash.com/jca/about#ratings}",
    "Got an idea for a new Hall of Fame award? Leave it on the Warfork Discord",
    "Scoreboard flags use the country on your Steam profile, or your IP's country if your profile doesn't set one",
    "Your rating only goes up by winning rounds. Kills and damage don't count",
    "You can now watch replays directly in your browser at {jazcash.com/jca/games}",
    "{callvote anon 1} hides player names. Pass {2} to reveal names on death, or {3} to reveal names at round end"
};

Cvar g_jca_tip = Cvar("g_jca_tip", "0", 0);

class WarmupTips {
    bool shown = false;     // this game's tip is out
    uint warmupStart = 0;   // levelTime the warmup clock last (re)started

    // Called every frame from GT_ThinkRules.
    void think() {
        int state = match.getState();
        if (state == MATCH_STATE_PLAYTIME) {
            this.shown = false; // next game gets a new tip
            return;
        }
        if (state != MATCH_STATE_WARMUP || this.shown) {
            return;
        }
        // The engine restarts the warmup clock every frame while a team is empty (g_frame.cpp),
        // so do the same. match.startTime() is in server time, not levelTime, so it can't be used.
        if (match.isWaiting() || this.warmupStart == 0) {
            this.warmupStart = levelTime;
            return;
        }
        uint duration = match.duration();
        if (duration == 0) {
            return; // no warmup time limit: the game starts when everyone is ready
        }
        uint showAt = duration > TIP_BEFORE_START_MS ? duration - TIP_BEFORE_START_MS : 0;
        if (levelTime - this.warmupStart >= showAt) {
            this.show();
        }
    }

    // Called when the countdown starts, so a warmup cut short by everyone readying up still gets its tip.
    void countdownStarted() {
        if (!this.shown) {
            this.show();
        }
    }

    void show() {
        this.shown = true;
        if (!this.anyHumans()) {
            return; // don't use up tips on an empty server
        }

        array<String> tips = this.load();
        uint count = tips.length();
        if (count == 0) {
            return;
        }
        int index = g_jca_tip.integer;
        if (index < 0 || uint(index) >= count) {
            index = 0;
        }
        g_jca_tip.set((index + 1) % count);

        G_PrintMsg(null, this.format(tips[index]) + "\n");
    }

    // The admins' tips from TIPS_FILE, else the built-in ones.
    array<String> load() {
        array<String> tips;
        if (G_FileExists(TIPS_FILE)) {
            array<String@>@ lines = StringUtils::Split(G_LoadFile(TIPS_FILE), "\n");
            for (uint i = 0; i < lines.length(); i++) {
                String tip = lines[i].trim().replace("\"", "");
                if (!tip.empty()) {
                    tips.insertLast(tip);
                }
            }
        }
        if (tips.length() == 0) {
            tips = TIPS;
        }
        return tips;
    }

    String format(const String &in tip) {
        String result = TIP_COLOR;
        for (uint i = 0; i < tip.len(); i++) {
            String c = tip.substr(i, 1);
            if (c == "{") {
                result += TIP_HIGHLIGHT;
            } else if (c == "}") {
                result += TIP_COLOR;
            } else {
                result += c;
            }
        }
        return result;
    }

    bool anyHumans() {
        for (int i = 0; i < maxClients; i++) {
            Client@ client = @G_GetClient(i);
            if (@client != null && client.state() >= CS_SPAWNED && !client.isBot() && !cameraDirector.isBroadcaster(client)) {
                return true;
            }
        }
        return false;
    }
}

WarmupTips warmupTips;
