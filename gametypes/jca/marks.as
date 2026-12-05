// Replay marks: the `mark` client command (players and spectators) marks the current moment of the game's
// replay, and jazcash.com/jca/watch/<game> draws every mark on the replay's trackbar.
//
// The mark goes into the demo itself: the server records every game (engine g_autorecord, from the end of
// warmup to POSTMATCH) and every configstring change is in the recording at the frame it happened, so the
// site reads exact replay times out of the demo it already parses (server/utils/jca/demos.ts there), with
// no clock matching between the stats log and the demo. MARK_CS holds "<seq> <playerNum>"; seq goes up on
// every mark so two marks by the same player are two changes. Only one mark is written per frame (the engine
// sends a configstring once per frame at most, so a second write in the same frame would hide the first);
// the rest wait in `pending`. The site ignores the value in the demo's header (the configstring left over from
// an earlier match on the same map) and takes the marker's name and team from the demo at that moment, so anon
// mode hides them there too.
const int MARK_CS = CS_GENERAL + 6; // +0/+1 alive counts, +2..+5 the map vote
const uint MARK_COOLDOWN_MS = 3000;

class ReplayMarks {
    uint seq = 0;
    array<int> pending;
    array<uint> lastMark(maxClients);

    void cmdMark(Client@ client) {
        uint state = match.getState();
        if (state != MATCH_STATE_COUNTDOWN && state != MATCH_STATE_PLAYTIME) {
            client.printMessage(S_COLOR_YELLOW + "Marks only work during a game: the replay starts recording when warmup ends.\n");
            return;
        }
        int n = client.playerNum;
        if (lastMark[n] != 0 && levelTime < lastMark[n] + MARK_COOLDOWN_MS) {
            client.printMessage(S_COLOR_YELLOW + "You marked the replay a moment ago, wait a few seconds.\n");
            return;
        }
        lastMark[n] = levelTime;
        pending.insertLast(n);
        client.printMessage(S_COLOR_GREEN + "Marked this moment in the replay " + S_COLOR_WHITE + "(jazcash.com/jca/games)\n");
    }

    void think() {
        if (pending.length() == 0) {
            return;
        }
        seq++;
        G_ConfigString(MARK_CS, seq + " " + pending[0]);
        pending.removeAt(0);
    }
}

ReplayMarks replayMarks;
