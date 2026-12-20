// Country flags next to player names on the scoreboard.
//
// The game can't look up a country itself, so jazcash.com does it (server/utils/jca/countries.ts there).
// It uses the country on the player's Steam profile, or a GeoIP lookup of their IP when the profile has
// none, and rewrites FLAGS_FILE whenever it learns something new. That's a few seconds after a new
// player joins: the site picks up the join line from the stats event log. Lines are
// "<steam_id> <cc>", where cc is a lowercase ISO 3166-1 alpha-2 code.
//
// The images are gfx/flags/<cc>.png in assets/jca_flags_v3.pk3 (scripts/build-flags.sh). precache()
// puts that pak on the pure list at map load with G_PureFile, the way a map's own pak gets there, so
// clients download it on connect. The pak's name deliberately has no "pure" suffix: that would make it
// pure for as long as the file exists, and only a server restart would take it off the list again.
// Like this, deploying without the pak (or without precache()) and changing map is enough.
// The scoreboard's %p column takes an image index, and 0 draws nothing.
// Images are only registered for countries someone on the server is from, because the image precache
// (MAX_IMAGES 256) is shared with everything else the game shows.

const String FLAGS_FILE = "stats/jca-countries.txt";
const uint FLAGS_POLL_MS = 5000;

// a file only in the current pak. v3 (2026-12-10) moved the flag up its square so it fits the live
// client's fixed 32px rows at 1440p (build-flags.cjs). Until a restart loads v3, the server only has
// v2, and v2 has no probe file, so precache() falls back to pure-listing it through one of its flags.
const String FLAGS_PROBE = "gfx/flags/jca_flags_v3.txt";
const String FLAGS_PROBE_OLD = "gfx/flags/gb.png";

class CountryFlags {
    uint lastPoll = 0;
    String lastContent = "";
    Dictionary countries; // steam_id -> cc
    Dictionary images;    // cc -> image index

    // call from GT_InitGametype: G_PureFile only works while the map is loading
    void precache() {
        if (G_FileExists(FLAGS_PROBE)) {
            G_PureFile(FLAGS_PROBE);
        } else if (G_FileExists(FLAGS_PROBE_OLD)) {
            G_PureFile(FLAGS_PROBE_OLD);
        }
    }

    void think() {
        if (this.lastPoll != 0 && realTime - this.lastPoll < FLAGS_POLL_MS) {
            return;
        }
        this.lastPoll = realTime == 0 ? 1 : realTime;

        if (!G_FileExists(FLAGS_FILE)) {
            return;
        }
        String content = G_LoadFile(FLAGS_FILE);
        if (content == this.lastContent) {
            return;
        }
        this.lastContent = content;

        this.countries.deleteAll();
        array<String@>@ lines = StringUtils::Split(content, "\n");
        for (uint i = 0; i < lines.length(); i++) {
            String line = lines[i].trim();
            uint sp = line.locate(" ", 0);
            if (sp == 0 || sp >= line.length()) {
                continue;
            }
            String cc = line.substr(sp + 1).trim().tolower();
            if (cc.length() != 2) {
                continue;
            }
            this.countries.set(line.substr(0, sp), cc);
        }
    }

    // the image index of the client's flag for the scoreboard, or 0 if their country isn't known
    int flagValue(Client@ client) {
        if (@client == null || client.isBot()) {
            return 0;
        }
        String steamId = client.getUserInfoKey("steam_id");
        if (steamId.empty()) {
            return 0;
        }
        String cc;
        if (!this.countries.get(steamId, cc)) {
            return 0;
        }
        int64 index;
        if (!this.images.get(cc, index)) {
            // a code with no image (or the pak missing) would draw the engine's placeholder texture
            index = G_FileExists("gfx/flags/" + cc + ".png") ? G_ImageIndex("gfx/flags/" + cc) : 0;
            this.images.set(cc, index);
        }
        return int(index);
    }
}

CountryFlags countryFlags;
