// Keeps the engine's callvote map pool (g_map_pool) equal to the rotation (g_maplist), so the
// server config only needs one list. g_map_pool is what `callvote map` (with
// g_enforce_map_pool 1) and `servermaplist` use; the engine has no way to make one cvar follow
// another from a .cfg, so the script copies it. Checked every frame so an rcon change to
// g_maplist applies at once.

Cvar mapPoolRotation("g_maplist", "", CVAR_ARCHIVE);
Cvar mapPoolPool("g_map_pool", "", CVAR_ARCHIVE);

void syncMapPool() {
    if (mapPoolRotation.string.len() == 0) {
        return; // never empty the pool: with an empty pool, any installed map is votable
    }
    if (mapPoolPool.string != mapPoolRotation.string) {
        mapPoolPool.set(mapPoolRotation.string);
    }
}
