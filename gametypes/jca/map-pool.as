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

void syncMapPool() {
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
