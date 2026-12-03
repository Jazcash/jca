// Keeps the engine's callvote map pool (g_map_pool) equal to the rotation (g_maplist), so the
// server config only needs one list. g_map_pool is what `callvote map` and `servermaplist` use
// when g_enforce_map_pool is 1 (it's 0 since 2026-11-28: any installed map is votable); the engine has no way to make one cvar follow
// another from a .cfg, so the script copies it. Checked every frame so an rcon change to
// g_maplist applies at once.
//
// It also writes MAP_LIST_FILE for jazcash.com/jca/maps (server/utils/jca/maps.ts there): every map the
// server has (the engine's map list) and the rotation, rewritten at map load and whenever g_maplist
// changes. The script API only gives map names, not titles, so the site reads those from the paks.

Cvar mapPoolRotation("g_maplist", "", CVAR_ARCHIVE);
Cvar mapPoolPool("g_map_pool", "", CVAR_ARCHIVE);

// The rotation set on jazcash.com/jca/admin/maps (server/utils/jca/rotation.ts there): one map name per
// line. When the file exists it wins over server.cfg's g_maplist: it's applied at every map load (the
// script restarts, so ROTATION_SEEN resets) and within ROTATION_POLL_MS of the site changing it. An
// rcon change to g_maplist therefore only lasts until the next map load while the file exists.
// Names the server doesn't have are dropped, and a file with fewer than ROTATION_MIN_MAPS installed
// maps is ignored, so a broken file can't empty the rotation.
const String ROTATION_FILE = "stats/jca-rotation.txt";
const uint ROTATION_POLL_MS = 5000;
const uint ROTATION_MIN_MAPS = 3; // the map vote needs 2 maps besides the current one
uint rotationLastPoll = 0;
String rotationSeen = "\n"; // the file content last looked at

void applyRotationFile() {
    if (rotationLastPoll != 0 && realTime - rotationLastPoll < ROTATION_POLL_MS) {
        return;
    }
    rotationLastPoll = realTime == 0 ? 1 : realTime;
    if (!G_FileExists(ROTATION_FILE)) {
        return;
    }
    String content = G_LoadFile(ROTATION_FILE);
    if (content == rotationSeen) {
        return;
    }
    rotationSeen = content;

    Dictionary installed; // lowercased name -> the engine's spelling
    for (int i = 0; ; i++) {
        const String@ name = ML_GetMapByNum(i);
        if (@name == null || name.empty()) {
            break;
        }
        installed.set(name.tolower(), name);
    }

    Dictionary added;
    String list = "";
    uint count = 0;
    array<String@>@ lines = StringUtils::Split(content, "\n");
    for (uint i = 0; i < lines.length(); i++) {
        String key = lines[i].trim().tolower();
        String name;
        if (key.empty() || added.exists(key) || !installed.get(key, name)) {
            continue;
        }
        added.set(key, 1);
        list += (list.empty() ? "" : " ") + name;
        count++;
    }
    if (count < ROTATION_MIN_MAPS) {
        G_Print("JCA: " + ROTATION_FILE + " has only " + count + " installed maps, ignored\n");
        return;
    }
    if (list != mapPoolRotation.string) {
        G_Print("JCA: rotation set from " + ROTATION_FILE + " (" + count + " maps)\n");
        mapPoolRotation.set(list);
    }
}

void syncMapPool() {
    applyRotationFile();
    if (mapPoolRotation.string.len() == 0) {
        return; // never empty the pool: with an empty pool, any installed map is votable
    }
    if (mapPoolPool.string != mapPoolRotation.string) {
        mapPoolPool.set(mapPoolRotation.string);
    }
    if (mapListWritten != mapPoolRotation.string) {
        mapListWritten = mapPoolRotation.string;
        writeMapList();
    }
}

const String MAP_LIST_FILE = "stats/jca-maps.json";
String mapListWritten = "\n"; // never a real g_maplist, so the first syncMapPool writes the file

void writeMapList() {
    String all = "";
    for (int i = 0; ; i++) {
        const String@ name = ML_GetMapByNum(i);
        if (@name == null || name.empty()) {
            break;
        }
        all += (all.empty() ? "" : ",") + jsonString(name);
    }
    String rotation = "";
    array<String@>@ maps = StringUtils::Split(mapPoolRotation.string, " ");
    for (uint i = 0; i < maps.length(); i++) {
        String m = maps[i].trim();
        if (!m.empty()) {
            rotation += (rotation.empty() ? "" : ",") + jsonString(m);
        }
    }
    G_WriteFile(MAP_LIST_FILE, "{\"maps\":[" + all + "],\"rotation\":[" + rotation + "]}\n");
}
