// Hall of Fame medal announcements from jazcash.com.
//
// The site works out the Hall of Fame (jazcash.com/jca/hall-of-fame) from the stats event log. After it
// ingests a round, any player who reached a better place in an award than ever before gets a line in
// ANNOUNCE_FILE (server/utils/jca/award-announce.ts there), which this prints to everyone's chat. That's a
// second or two after the round ends: the site polls the event log every 2s, and this polls the file every
// ANNOUNCE_POLL_MS.
//
// File lines, oldest first: "<seq> <unix seconds> [<steam_id>] <message with ^colour codes>". seq only goes up.
// The site only knows names without colour codes, so when the line has the player's steam_id and they're
// connected, the first appearance of their plain name in the message is swapped for their in-game name,
// colours included (coloredName). Lines without a steam_id (written before 2026-12-01) print as they are.
// The last printed seq is kept in the plain cvar g_jca_hof_seq, so a map change doesn't print lines
// twice; after a server restart it's back to 0, so lines older than ANNOUNCE_MAX_AGE_S are skipped.

const String ANNOUNCE_FILE = "stats/jca-announce.txt";
const uint ANNOUNCE_POLL_MS = 1000;
const int ANNOUNCE_MAX_AGE_S = 60;

Cvar g_jca_hof_seq("g_jca_hof_seq", "0", 0);

class HallOfFameAnnouncer {
    uint lastPoll = 0;

    void think() {
        if (this.lastPoll != 0 && realTime - this.lastPoll < ANNOUNCE_POLL_MS) {
            return;
        }
        this.lastPoll = realTime == 0 ? 1 : realTime;

        if (anon.enabled()) {
            return; // the lines name players; they wait (and expire after ANNOUNCE_MAX_AGE_S) until anon is off
        }

        if (!G_FileExists(ANNOUNCE_FILE)) {
            return;
        }

        String content = G_LoadFile(ANNOUNCE_FILE);
        array<String@>@ lines = StringUtils::Split(content, "\n");
        int lastSeq = g_jca_hof_seq.integer;
        int now = int(localTime);

        for (uint i = 0; i < lines.length(); i++) {
            String line = lines[i].trim();
            uint a = line.locate(" ", 0);
            if (a == 0 || a >= line.length()) {
                continue;
            }
            uint b = line.locate(" ", 1); // the second space (locate skips that many matches, not characters)
            if (b >= line.length()) {
                continue;
            }

            int seq = line.substr(0, a).toInt();
            int t = line.substr(a + 1, b - a - 1).toInt();
            if (seq <= lastSeq) {
                continue;
            }
            lastSeq = seq;
            if (now - t > ANNOUNCE_MAX_AGE_S) {
                continue;
            }
            String msg = line.substr(b + 1);
            uint c = msg.locate(" ", 0);
            if (c < msg.length() && c >= 15 && msg.substr(0, c).isNumeric()) {
                msg = this.coloredName(msg.substr(0, c), msg.substr(c + 1));
            }
            G_PrintMsg(null, msg + "\n");
        }

        if (lastSeq != g_jca_hof_seq.integer) {
            g_jca_hof_seq.set(lastSeq);
        }
    }

    // msg with the first appearance of steamId's plain name replaced by their coloured in-game name; msg as it
    // is when they aren't connected or the name isn't in it (renamed since the round).
    String coloredName(const String &in steamId, const String &in msg) {
        for (int i = 0; i < maxClients; i++) {
            Client@ client = G_GetClient(i);
            if (@client == null || client.state() < CS_SPAWNED || client.getUserInfoKey("steam_id") != steamId) {
                continue;
            }
            String plain = client.name.removeColorTokens();
            uint at = msg.locate(plain, 0);
            if (plain.empty() || at >= msg.length()) {
                return msg;
            }
            return msg.substr(0, at) + client.name + "^7" + msg.substr(at + plain.length());
        }
        return msg;
    }
}

HallOfFameAnnouncer hofAnnouncer;
