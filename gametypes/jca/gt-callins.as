bool GT_Command(Client@ client, const String& cmdString, const String& argsString, int argc) {
    if (cmdString == "gametype") {
        String response = "";
        Cvar fs_game("fs_game", "", 0);
        String manifest = gametype.manifest;

        response += "\n";
        response += "Gametype " + gametype.name + " : " + gametype.title + "\n";
        response += "----------------\n";
        response += "Version: " + gametype.version + "\n";
        response += "Author: " + gametype.author + "\n";
        response += "Mod: " + fs_game.string + (!manifest.empty() ? " (manifest: " + manifest + ")" : "") + "\n";
        response += "----------------\n";

        G_PrintMsg(client.getEnt(), response);
        return true;
    } else if (cmdString == "cvarinfo") {
        clientSettings.response(client, argsString);
        GENERIC_CheatVarResponse(client, cmdString, argsString, argc);
        return true;
    } else if (cmdString.tolower() == "join" || cmdString.tolower() == "enterqueue") {
        teamManager.cmdJoin(client, argsString);
        return true;
    } else if (cmdString.tolower() == "leavequeue") {
        teamManager.leaveQueue(client, true);
        return true;
    } else if (cmdString == "callvotevalidate") {
        if (argsString.getToken(0) == "vamp") {
            return vamp.validate(client, argsString.getToken(1));
        }
        if (argsString.getToken(0) == "dynamic_ammo") {
            return dynamicAmmo.validate(client, argsString.getToken(1));
        }
        if (argsString.getToken(0) == "anon") {
            return anon.validate(client, argsString.getToken(1));
        }
        if (argsString.getToken(0) == "map") {
            return mapVote.validateCallvote(client, argsString.getToken(1));
        }
        client.printMessage("Unknown callvote " + argsString.getToken(0) + "\n");
        return false;
    } else if (cmdString == "callvotepassed") {
        if (argsString.getToken(0) == "vamp") {
            vamp.passed(argsString.getToken(1));
        } else if (argsString.getToken(0) == "dynamic_ammo") {
            dynamicAmmo.passed(argsString.getToken(1));
        } else if (argsString.getToken(0) == "anon") {
            anon.passed(argsString.getToken(1));
        } else if (argsString.getToken(0) == "map") {
            mapVote.callvotePassed(argsString.getToken(1));
        }
        return true;
    } else if (cmdString == "mapvote") {
        mapVote.cmdVote(client, argsString.getToken(0));
        return true;
    } else if (cmdString == "players" || cmdString == "spectators") {
        anon.cmdPlayers(client, cmdString == "spectators", cmdString);
        return true;
    } else if (cmdString == "mark") {
        replayMarks.cmdMark(client, argsString);
        return true;
    } else if (cmdString == "fish") {
        G_PrintMsg(client.getEnt(), client.getUserInfoKey("steam_id") + "\n");
        return true;
    }

    return false;
}

// When this function is called the weights of items have been reset to their default values,
// this means, the weights *are set*, and what this function does is scaling them depending
// on the current bot status.
// Player, and non-item entities don't have any weight set. So they will be ignored by the bot
// unless a weight is assigned here.
bool GT_UpdateBotStatus(Entity@ ent) {
    Entity@ goal;
    Bot@ bot;

    @bot = @ent.client.getBot();
    if (@bot == null) {
        return false;
    }

    float offensiveStatus = GENERIC_OffensiveStatus(ent);

    // loop all the goal entities
    for (int i = AI::GetNextGoal(AI::GetRootGoal()); i != AI::GetRootGoal(); i = AI::GetNextGoal(i)) {
        @goal = @AI::GetGoalEntity(i);

        // by now, always full-ignore not solid entities
        if (goal.solid == SOLID_NOT) {
            bot.setGoalWeight(i, 0);
            continue;
        }

        if (@goal.client != null) {
            bot.setGoalWeight(i, GENERIC_PlayerWeight(ent, goal) * 2.5 * offensiveStatus);
            continue;
        }

        // ignore it
        bot.setGoalWeight(i, 0);
    }

    return true; // handled by the script
}

// Warning: client can be null
void GT_ScoreEvent(Client@ client, const String& score_event, const String& args) {
    G_Print((@client != null ? client.name : "(world)") + ", " + score_event + ", " + args + "\n");

    if (match.getState() == MATCH_STATE_PLAYTIME && @client != null) {
        client.stats.setScore(statsCarry.damageGiven(client));
    }

    if (score_event == "userinfochanged") {
        handicapBlock.userinfoChanged(client);
    }

    if (score_event == "dmg") {
        // args: target entity, damage, attacker entity
        if (caRound.state == CA_ROUNDSTATE_ROUND) {
            float damage = args.getToken(1).toFloat();
            // Telefrags deal 100000 damage (the event has no means of death, but
            // crushers and trigger_hurt never have a client attacker). Count them
            // as a full 300 HP kill so they don't wreck damage given/taken stats.
            if (@client != null && damage >= TELEFRAG_RAW_DAMAGE) {
                damage = TELEFRAG_STAT_DAMAGE;
            }
            if (@client != null) {
                assists.damaged(G_GetEntity(args.getToken(0).toInt()), client.getEnt());
                mvp.damaged(G_GetEntity(args.getToken(0).toInt()), client.getEnt(), damage);
                vamp.damaged(G_GetEntity(args.getToken(0).toInt()), client.getEnt(), damage);
            }
            statsLog.damaged(G_GetEntity(args.getToken(0).toInt()), client, damage);
        }
    } else if (score_event == "kill") {
        Entity@ attacker = null;

        if (@client != null) {
            @attacker = @client.getEnt();
        }

        // args: target, inflictor, attacker entities, means of death
        int arg1 = args.getToken(0).toInt();
        int arg2 = args.getToken(1).toInt();

        if (caRound.state == CA_ROUNDSTATE_ROUND) {
            assists.killed(G_GetEntity(arg1), attacker);
            statsLog.killed(G_GetEntity(arg1), attacker, args.getToken(3).toInt());
            statsLog.clutchCheck(G_GetEntity(arg1));
            anon.playerKilled(G_GetEntity(arg1));
        }

        // target, attacker, inflictor
        caRound.playerKilled(G_GetEntity(arg1), attacker, G_GetEntity(arg2));
        telefragRevive.playerKilled(G_GetEntity(arg1), args.getToken(3).toInt());
    } else if (score_event == "award") {
        // args: the award message
        if (caRound.state == CA_ROUNDSTATE_ROUND) {
            statsLog.awarded(client, args);
        }
    } else if (score_event == "enterGame") {
        cameraDirector.enteredGame(client);
        showWelcome(client);
        statsLog.playerJoined(client);
        clientSettings.start(client);
    } else if (score_event == "connect" || score_event == "disconnect") {
        if (score_event == "disconnect") {
            statsLog.playerLeft(client); // before assists.reset, it reads their assists
            statsLog.playerDisconnected(client);
            clientSettings.reset(client);
        }
        if (@client != null) {
            teamManager.clientChanged(client);
            assists.reset(client.playerNum);
            mvp.reset(client.playerNum);
            statsCarry.reset(client); // the slot may be reused by someone else
            spectatorVoteFilter.reset(client);
            if (score_event == "disconnect") {
                if (isHouseBot(client)) {
                    teamManager.houseBotLeft();
                }
                vamp.clientLeft(client);
                anon.clientLeft(client);
                dynamicAmmo.clientLeft(client);
            }
        }
    } else if (score_event == "rebalance" || score_event == "shuffle") {
        // The engine has wiped everyone's stats; statsCarry keeps kills, deaths and damage.
        // Assist/MVP totals are kept, only this (cancelled) round's data is dropped,
        // so nobody gets an MVP for it.
        assists.newRound();
        mvp.newRound();
        // the engine has already rebalanced by score; redo it by rating instead
        if (score_event == "rebalance" && @client == null) {
            ratings.balanceTeams();
        }

		// end round when in match
        if ((@client == null) && (match.getState() == MATCH_STATE_PLAYTIME)) {
            ratings.roundCancelled(); // teams changed mid-round, the result means nothing
            statsLog.roundCancelled();
            caRound.newRoundState(CA_ROUNDSTATE_ROUNDFINISHED);
        }	
    }
}

// a player is being respawned. This can happen from several ways, as dying, changing team,
// being moved to ghost state, be placed in respawn queue, being spawned from spawn queue, etc
void GT_PlayerRespawn(Entity@ ent, int old_team, int new_team) {
    if (old_team != new_team) {
        // totals carry over (see stats-carry.as), but this round's links don't
        assists.clearRound(ent.playerNum);
        mvp.clearRound(ent.playerNum);
    }

    if (old_team == TEAM_SPECTATOR && new_team != old_team && @ent.client != null) {
        spectatorVoteFilter.restore(ent.client); // before the engine can see them as idle
        teamManager.resetNewcomer(ent.client);
    }

    pingLimit.playerRespawned(ent, old_team, new_team);
    handicapBlock.playerRespawned(ent);
    spawnGhosting.playerRespawned(ent);

    if (ent.isGhosting()) {
        ent.svflags &= ~SVF_FORCETEAM;
        return;
    }

    if (gametype.isInstagib) {
        ent.client.inventoryGiveItem(WEAP_INSTAGUN);
        ent.client.inventorySetCount(AMMO_INSTAS, 1);
        ent.client.inventorySetCount(AMMO_WEAK_INSTAS, 1);
    } else {
    	// give the weapons and ammo as defined in cvars
        String token, weakammotoken, ammotoken;
        String itemList = g_noclass_inventory.string;
        String ammoCounts = g_class_strong_ammo.string;

        ent.client.inventoryClear();

        for (int i = 0;; i++) {
            token = itemList.getToken(i);
            if (token.len() == 0) {
                break; // done
            }

            Item@ item = @G_GetItemByName(token);
            if (@item == null) {
                continue;
            }

            ent.client.inventoryGiveItem(item.tag);

            // if it's ammo, set the ammo count as defined in the cvar
            if ((item.type & IT_AMMO) != 0) {
                token = ammoCounts.getToken(item.tag - AMMO_GUNBLADE);

                int dynamicCount = dynamicAmmo.ammoFor(ent, item.tag); // -1 unless dynamic_ammo is on
                if (dynamicCount >= 0) {
                    ent.client.inventorySetCount(item.tag, dynamicCount);
                } else if (token.len() > 0) {
                    ent.client.inventorySetCount(item.tag, token.toInt());
                }
            }
        }

        ent.health = SPAWN_HEALTH;

        // select rocket launcher
        ent.client.selectWeapon(WEAP_ROCKETLAUNCHER);
    }

    // auto-select best weapon in the inventory
    if (ent.client.pendingWeapon == WEAP_NONE) {
        ent.client.selectWeapon(-1);
    }

    ent.svflags |= SVF_FORCETEAM;

    // add a teleportation effect
    ent.respawnEffect();
}

// Thinking function. Called each frame
void GT_ThinkRules() {
    if (match.scoreLimitHit() || match.timeLimitHit() || match.suddenDeathFinished()) {
        match.launchState(match.getState() + 1);
    }

    GENERIC_Think();

    statsCarry.syncAll(); // must run before anything can wipe this frame's stats

    pingLimit.think();
    handicapBlock.think();
    spawnGhosting.think();
    telefragRevive.think();
    teamManager.think();
    spectatorVoteFilter.think(); // after teamManager, which may move spectators onto a team
    syncMapPool();
    vamp.think();
    anon.think();
    serverTitle.think();
    cameraDirector.think(); // before liveScoreboard, which reports who the camera follows
    liveScoreboard.think(); // after everything that can move players this frame
    hofAnnouncer.think();
    countryFlags.think();
    mapVote.think();
    clientSettings.think();
    warmupTips.think();
    emptyMapReset.think();
    replayMarks.think();
    consoleSay.think();

    // print count of players alive and show class icon in the HUD

    Team@ team;
    int[] alive(GS_MAX_TEAMS);

    alive[TEAM_SPECTATOR] = 0;
    alive[TEAM_PLAYERS] = 0;
    alive[TEAM_ALPHA] = 0;
    alive[TEAM_BETA] = 0;

    for (int t = TEAM_ALPHA; t < GS_MAX_TEAMS; t++) {
        @team = @G_GetTeam(t);
        for (int i = 0; @team.ent(i) != null; i++) {
            if (!team.ent(i).isGhosting()) {
                alive[t]++;
            }
        }
    }

    G_ConfigString(CS_GENERAL, "" + alive[TEAM_ALPHA]);
    G_ConfigString(CS_GENERAL + 1, "" + alive[TEAM_BETA]);

    for (
        int i = 0; i < maxClients; i++) {
        Client@ client = @G_GetClient(i);

        if (match.getState() >= MATCH_STATE_POSTMATCH || match.getState() < MATCH_STATE_PLAYTIME) {
            client.setHUDStat(STAT_MESSAGE_ALPHA, 0);
            client.setHUDStat(STAT_MESSAGE_BETA, 0);
            client.setHUDStat(STAT_IMAGE_BETA, 0);
        } else {
            client.setHUDStat(STAT_MESSAGE_ALPHA, CS_GENERAL);
            client.setHUDStat(STAT_MESSAGE_BETA, CS_GENERAL + 1);
        }

        if (client.getEnt().isGhosting()
            || match.getState() >= MATCH_STATE_POSTMATCH) {
            client.setHUDStat(STAT_IMAGE_BETA, 0);
        }

        // tells JazHUD it's on JCA (see JAZHUD_FLAG_CS); every frame, so respawns and team changes can't lose it
        client.setHUDStat(STAT_MESSAGE_OTHER, JAZHUD_FLAG_CS);
    }

    if (match.getState() >= MATCH_STATE_POSTMATCH)
        return;

    caRound.think();
}

// The game has detected the end of the match state, but it
// doesn't advance it before calling this function.
// This function must give permission to move into the next
// state by returning true.
bool GT_MatchStateFinished(int incomingMatchState) {
    // ** MISSING EXTEND PLAYTIME CHECK **

    if (match.getState() <= MATCH_STATE_WARMUP && incomingMatchState > MATCH_STATE_WARMUP
        && incomingMatchState < MATCH_STATE_POSTMATCH)
        match.startAutorecord();

    if (match.getState() == MATCH_STATE_POSTMATCH) {
        // a callvote nextmap (or opcall restart) passing after the match has ended re-launches POSTMATCH
        // (G_EndMatch): stay put, so endGame doesn't run twice and the vote (or the engine's exit) goes on
        if (incomingMatchState == MATCH_STATE_POSTMATCH)
            return false;
        if (mapVote.holding())
            return false; // map-vote.as loads the next map itself (a won vote, or a passed callvote map)
        match.stopAutorecord();
    }

    return true;
}

// the match state has just moved into a new state. Here is the
// place to set up the new state rules
void GT_MatchStateStarted() {
    switch(match.getState()) {
    case MATCH_STATE_WARMUP:
        CA_SetUpWarmup();
        break;

    case MATCH_STATE_COUNTDOWN:
        CA_SetUpCountdown();
        warmupTips.countdownStarted();
        break;

    case MATCH_STATE_PLAYTIME:
        caRound.newGame();
        break;

    case MATCH_STATE_POSTMATCH:
        caRound.endGame();
        mapVote.start();
        break;

    default:
        break;
    }
}

// the gametype is shutting down cause of a match restart or map change
void GT_Shutdown() {
    statsLog.matchEnded(false);
}

// The map entities have just been spawned. The level is initialized for
// playing, but nothing has yet started.
void GT_SpawnGametype() {
    JCA_RemoveMapSounds(); // map-sounds.as
}

// Important: This function is called before any entity is spawned, and
// spawning entities from it is forbidden. If you want to make any entity
// spawning at initialization do it in GT_SpawnGametype, which is called
// right after the map entities spawning.

void GT_InitGametype() {
    gametype.title = "Jaz's Clan Arena";
    gametype.version = "1.01";
    gametype.author = "Jazcash";

    // if the gametype doesn't have a config file, create it
    if (!G_FileExists("configs/server/gametypes/" + gametype.name + ".cfg")) {
        String config;

        // the config file doesn't exist or it's empty, create it
        config = "// '" + gametype.title + "' gametype configuration file\n"
            + "// This config will be executed each time the gametype is started\n"
            + "// map rotation (g_maplist, g_maprotation) is set in server.cfg, not here\n"
            + "\n// game settings\n"
            + "set g_scorelimit \"11\"\n"
            + "set g_timelimit \"0\"\n"
            + "set g_warmup_timelimit \"1\"\n"
            + "set g_match_extendedtime \"0\"\n"
            + "set g_allow_falldamage \"0\"\n"
            + "set g_allow_selfdamage \"0\"\n"
            + "set g_allow_teamdamage \"0\"\n"
            + "set g_allow_stun \"0\"\n"
            + "set g_teams_maxplayers \"8\" // 8v8, extra players queue as spectators\n"
            + "set g_teams_allow_uneven \"0\"\n"
            + "set g_countdown_time \"3\"\n"
            + "set g_maxtimeouts \"0\" // 0 = timeout command disabled (callvote timeout is off in server.cfg)\n"
            + "set g_inactivity_maxtime \"30\" // callvotes ignore non-voters idle this long (engine minimum 15); AFK players are removed at Fight! instead (afk.as)\n"
            + "set g_antilag_maxtimedelta \"250\" // max ms of lag compensation rewind (default 200)\n"
            + "\n// gametype settings\n"
            + "set g_jca_autoteam \"" + g_jca_autoteam.integer + "\" // 1 = teams picked by skill, no team choice\n"
            + "set g_jca_autobalance \"" + g_jca_autobalance.integer + "\" // at round start, move recent joiners if win chances are more than this many points apart; full balance at every new game (0 = off)\n"
            + "set g_jca_maxping \"" + g_jca_maxping.integer + "\" // players above this ping can only spectate (0 = off)\n"
            + "set g_ca_timelimit1v1 \""+g_ca_timelimit1v1.integer+"\"\n"
            + "\n// classes settings\n"
            + "set g_noclass_inventory \"" + g_noclass_inventory.string + "\"\n"
            + "set g_class_strong_ammo \"" + g_class_strong_ammo.string + "\" // GB MG RG GL RL PG LG EB\n"
            + "\necho \"" + gametype.name + ".cfg executed\"\n";

        G_WriteFile("configs/server/gametypes/" + gametype.name + ".cfg", config);
        G_Print("Created default config file for '" + gametype.name + "'\n");
        G_CmdExecute("exec configs/server/gametypes/" + gametype.name + ".cfg silent");
    }

    caTimelimit1v1 = g_ca_timelimit1v1.integer;

    syncMapPool();
    serverTitle.think();

    ratings.load();

    G_RegisterCallvote("anon", "<0-3>", "integer",
        "Hide names: 0 off, 1 names blank (Skill hidden), 2 revealed on death, 3 revealed at round end. Rounds are still rated");
    // replaces the engine's map callvote (it keeps the engine's map list for the callvote menu), so the
    // script knows a map vote from a nextmap one: see map-vote.as
    G_RegisterCallvote("dynamic_ammo", "<0-1>", "integer",
        "Ammo scales with the enemy team: per enemy, EB/RG/GL 5, RL 10, MG/PG 30, LG 50 (0 = off)");
    G_RegisterCallvote("map", "<name>", "option", "Changes map");
    G_RegisterCallvote("vamp", "<0-100>", "integer",
        "Lifesteal: heal this % of the damage you deal to enemies, up to 500 HP (0 = off). Rounds with vamp on aren't rated");

    gametype.spawnableItemsMask = 0;
    gametype.respawnableItemsMask = 0;
    gametype.dropableItemsMask = 0;
    gametype.pickableItemsMask = 0;

    gametype.isTeamBased = true;
    gametype.isRace = false;
    gametype.hasChallengersQueue = false;
    gametype.maxPlayersPerTeam = 0;

    gametype.readyAnnouncementEnabled = false;
    gametype.scoreAnnouncementEnabled = false;
    gametype.countdownEnabled = false;
    gametype.mathAbortDisabled = false;
    gametype.shootingDisabled = false;
    gametype.infiniteAmmo = false;
    gametype.canForceModels = true;
    gametype.canShowMinimap = false;
    gametype.teamOnlyMinimap = true;
    gametype.removeInactivePlayers = false; // the AFK check at Fight! replaces it (afk.as)

    gametype.mmCompatible = true;
	
    gametype.spawnpointRadius = 256;

    // set spawnsystem type to instant while players join
    for (int team = TEAM_PLAYERS; team < GS_MAX_TEAMS; team++) {
        gametype.setTeamSpawnsystem(team, SPAWNSYSTEM_INSTANT, 0, 0, false);
    }

    // define the scoreboard layout
    // the flag column (flags.as) has no heading: "^7" is just a colour code, so it draws nothing. Never put
    // quotes in a configstring: the server sends them quoted, and an extra quote breaks clients' parsing
    G_ConfigString(CS_SCB_PLAYERTAB_TITLES, "AVATAR ^7 Name Dmg K D A DG/DR MVP Skill Ping R");
    G_ConfigString(CS_SCB_PLAYERTAB_LAYOUT, "%a l1 %p l1.25 %n 128 %i 40 %i 20 %i 20 %i 20 %s 42 %i 32 %s 36 %l 38 %r l1");
    countryFlags.precache(); // makes clients download the flag images (flags.as)
    mapVote.precache(); // and the map vote pictures (map-vote.as)
    jazHud.precache(); // and JazHUD (jazhud.as)

    // add commands
    G_RegisterCommand("gametype");
    G_RegisterCommand("fish");
    G_RegisterCommand("mark");
    G_RegisterCommand("mapvote");
    // anon.as: these print names and Steam IDs
    G_RegisterCommand("players");
    G_RegisterCommand("spectators");
    // take over the engine's team joining (see teams.as)
    G_RegisterCommand("join");
    G_RegisterCommand("enterqueue");
    G_RegisterCommand("leavequeue");

    statsLog.mapName = Cvar("mapname", "", 0).string;

    G_Print("Gametype '" + gametype.title + "' initialized\n");
}

// select a spawning point for a player
Entity@ GT_SelectSpawnPoint(Entity@ self) {
    if (caRound.state == CA_ROUNDSTATE_PREROUND) {
        if (self.team == TEAM_ALPHA){
            return @caRound.alphaSpawn;
        }

        if (self.team == TEAM_BETA) {
            return @caRound.betaSpawn;
        }
    }

    return GENERIC_SelectBestRandomSpawnPoint(self, "info_player_deathmatch");
}

String@ GT_ScoreboardMessage(uint maxlen) {
    String scoreboardMessage = "";
    String entry;
    Team@ team;
    Entity@ ent;
    int i, t;

    for (t = TEAM_ALPHA; t < GS_MAX_TEAMS; t++) {
        @team = @G_GetTeam(t);

        // &t = team tab, team tag, team score (doesn't apply), team ping (doesn't apply)
        entry = "&t " + t + " " + team.stats.score + " " + team.ping + " ";
        if (scoreboardMessage.len() + entry.len() < maxlen) {
            scoreboardMessage += entry;
        }

        for (i = 0; @team.ent(i) != null; i++) {
            @ent = @team.ent(i);

            int playerID = (ent.isGhosting() && (match.getState() == MATCH_STATE_PLAYTIME)) ? -(ent.playerNum + 1) : ent.playerNum;

            // include stats from before the engine's last wipe (team change, rebalance)
            int dmgGiven = statsCarry.damageGiven(ent.client);
            int dmgTaken = statsCarry.damageTaken(ent.client);
            float dmgRatio = (dmgTaken == 0) ? float(dmgGiven) : float(dmgGiven) / float(dmgTaken);
            String dmgRatioStr;
            if (dmgRatio < 1.0) {
                dmgRatioStr = "^1" + formatFloat(dmgRatio, 2); // Red for <1
            } else {
                dmgRatioStr = "^2" + formatFloat(dmgRatio, 2); // Green for >=1
            }

            // anon.as: the live client keeps a player's avatar when steam_id leaves their configstring, but
            // doesn't draw one for an out-of-range player number
            int avatarID = anon.hides(ent.client) ? maxClients : playerID;

            entry = 
                "&p " + avatarID + " " +         // avatar
                (anon.enabled() ? 0 : countryFlags.flagValue(ent.client)) + " " +
                playerID + " " +                 // name
                ent.client.stats.score + " " + 
                statsCarry.frags(ent.client) + " " +
                statsCarry.deaths(ent.client) + " " +
                assists.get(ent.playerNum) + " " +
                dmgRatioStr + " " + 
                mvp.get(ent.playerNum) + " " +
                (anon.enabled() ? "-" : ratings.scoreboardValue(ent.client)) + " " +
                ent.client.ping + " " + 
                (ent.client.isReady() ? "1" : "0") + " ";

            if (scoreboardMessage.len() + entry.len() < maxlen) {
                scoreboardMessage += entry;
            }
        }
    }

    return scoreboardMessage;
}
