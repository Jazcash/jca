// No map sounds (Jazcash, 2026-12-01): strip every sound the map itself adds, server-side,
// so the map paks stay untouched and nobody has to re-download anything.
//
// Map sounds are all entities spawned by the server from the BSP's entity lump; clients never
// read it. Called from GT_SpawnGametype, which the engine runs right after G_SpawnEntities, both
// at map load and after G_ResetLevel, so it re-applies whenever the map's entities respawn.
//
//   - target_speaker (ambient loops, global speakers, triggered one-shots): freed, so nothing can
//     loop or trigger them. Any trigger targeting one just finds nothing.
//   - any other entity with a looping sound at spawn (func_rotating's move hum is set at spawn by
//     G_CallUse): sound cleared. Doors/plats/buttons only set a sound while moving, so they're 0
//     here and keep their gameplay sounds, as do jumppads, items and weapons.
//
// NOT covered: worldspawn "music". SP_worldspawn puts it in CS_AUDIOTRACK, and G_ConfigString
// refuses every index <= CS_POWERUPEFFECTS (asFunc_ConfigString in g_ascript.cpp prints
// "ConfigString 7 is write protected"), so a script can't clear it. The files it names are only in
// quake3.pk3 (music/sonic*.wav, music/fla22k_*.wav), so only players who have that pak hear it.
//
// A func_rotating toggled by a trigger gets its hum back when used (rotating_use resets it).

void JCA_RemoveMapSounds() {
    array<Entity @> @speakers = G_FindByClassname("target_speaker");
    for (uint i = 0; i < speakers.length(); i++)
        speakers[i].freeEntity();

    for (int i = maxClients + 1; i < numEntities; i++) {
        Entity @e = @G_GetEntity(i);
        if (@e == null || !e.inuse)
            continue;
        e.sound = 0;
    }
}
