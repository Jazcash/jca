class cCARound {
    int state;
    int numRounds;
    uint roundStateStartTime;
    uint roundStateEndTime;
    int countDown;
    Entity@ alphaSpawn;
    Entity@ betaSpawn;
    uint minuteLeft;
    int timelimit;
    int alpha_oneVS;
    int beta_oneVS;
    bool reached1v1; // both teams were down to one alive player at some point this round

    cCARound() {
        this.state = CA_ROUNDSTATE_NONE;
        this.numRounds = 0;
        this.roundStateStartTime = 0;
        this.countDown = 0;
        this.minuteLeft = 0;
        this.timelimit = 0;
        @this.alphaSpawn = null;
        @this.betaSpawn = null;
        this.alpha_oneVS = 0;
        this.beta_oneVS = 0;
        this.reached1v1 = false;
    }

    ~cCARound() { }

    void setupSpawnPoints() {
        String className("info_player_deathmatch");
        Entity@ spot1;
        Entity@ spot2;
        Entity@ spawn;
        float dist, bestDistance;

        // pick a random spawn first
        @spot1 = @GENERIC_SelectBestRandomSpawnPoint(null, className);

        // pick the furthest spawn second
        array<Entity@>@ spawns = G_FindByClassname(className);
        @spawn = null;
        bestDistance = 0;
        @spot2 = null;
		
        for (uint i = 0; i < spawns.size(); i++) {
            @spawn = spawns[i];
            dist = spot1.origin.distance(spawn.origin);
            if (dist > bestDistance || @spot2 == null) {
                bestDistance = dist;
                @spot2 = @spawn;
            }
        }

        if (random() > 0.5f) {
            @this.alphaSpawn = @spot1;
            @this.betaSpawn = @spot2;
        } else {
            @this.alphaSpawn = @spot2;
            @this.betaSpawn = @spot1;
        }
    }

    void newGame() {
        // always start a game with balanced teams (before the stats are cleared below,
        // since moving players wipes their stats anyway)
        if (g_jca_autobalance.integer > 0) {
            ratings.balanceTeams(true, "New game. ");
        }

        gametype.readyAnnouncementEnabled = false;
        gametype.scoreAnnouncementEnabled = true;
        gametype.countdownEnabled = false;

        // set spawnsystem type to not respawn the players when they die
        for (int team = TEAM_PLAYERS; team < GS_MAX_TEAMS; team++) {
            gametype.setTeamSpawnsystem(team, SPAWNSYSTEM_HOLD, 0, 0, true);
        }

        // clear scores

        Entity@ ent;
        Team@ team;
        int i;

        for (i = TEAM_PLAYERS; i < GS_MAX_TEAMS; i++) {
            @team = @G_GetTeam(i);
            team.stats.clear();

            // respawn all clients inside the playing teams
            for (int j = 0; @team.ent(j) != null; j++) {
                @ent = @team.ent(j);
                ent.client.stats.clear(); // clear player scores & stats
            }
        }

        assists.resetAll();
        mvp.resetAll();
        statsCarry.resetAll(); // after the stats.clear() above, or it would look like a wipe
        statsLog.matchStarted();

        this.numRounds = 0;
        this.newRound();
        
        this.alpha_oneVS = 0;
        this.beta_oneVS = 0;
    }

    void endGame() {
        statsLog.matchEnded(match.getState() == MATCH_STATE_POSTMATCH);
        this.newRoundState(CA_ROUNDSTATE_NONE);

        GENERIC_SetUpEndMatch();
    }

    void newRound() {
        G_RemoveDeadBodies();
        G_RemoveAllProjectiles();

        this.newRoundState(CA_ROUNDSTATE_PREROUND);
        this.numRounds++;
    }

    void newRoundState(int newState) {
        if (newState > CA_ROUNDSTATE_POSTROUND) {
            this.newRound();
            return;
        }

        this.state = newState;
        this.roundStateStartTime = levelTime;

        switch(this.state) {
        case CA_ROUNDSTATE_NONE:
            this.roundStateEndTime = 0;
            this.countDown = 0;
            this.timelimit = 0;
            this.minuteLeft = 0;
            break;

        case CA_ROUNDSTATE_PREROUND: {
            this.roundStateEndTime = levelTime + 7000;
            this.countDown = 5;
            this.timelimit = 0;
            this.minuteLeft = 0;

            // respawn everyone and disable shooting
            gametype.shootingDisabled = true;

            telefragRevive.reset();
            afkCheck.roundCountdown(); // before the respawns: activity from here on counts
            this.setupSpawnPoints();
	
            this.alpha_oneVS = 0;
            this.beta_oneVS = 0;
            this.reached1v1 = false;

            ratings.roundCancelled();
            statsLog.roundCancelled();
            assists.newRound();
            mvp.newRound();

            anon.roundCountdown();
            teamManager.evenTeams(); // before the respawn below
            ratings.roundCountdown(); // may rebalance, so also before the respawn

            Entity@ ent;
            Team@ team;

            for (int i = TEAM_PLAYERS; i < GS_MAX_TEAMS; i++) {
                @team = @G_GetTeam(i);

                // respawn all clients inside the playing teams
                for (int j = 0; @team.ent(j) != null; j++) {
                    @ent = @team.ent(j);
                    ent.client.respawn(false);
                }
            }
        }
        break;

        case CA_ROUNDSTATE_ROUND: {
            gametype.shootingDisabled = false;
            afkCheck.roundStarted(); // before anything reads the teams, ratings above all
            this.countDown = 0;
            this.roundStateEndTime = 0;
            int soundIndex = G_SoundIndex("sounds/announcer/countdown/fight0" + (1 + (rand() & 1)));
            G_AnnouncerSound(null, soundIndex, GS_MAX_TEAMS, false, null);
            G_CenterPrintMsg(null, 'Fight!');
            spawnGhosting.roundStarted();

            ratings.roundStarted();
            ratings.announceWinChance(); // teams are final now (moves were printed at the countdown)
            teamManager.roundStarted();
            statsLog.roundStarted();
            vamp.roundStarted();
            dynamicAmmo.roundStarted(); // teams may have changed during the countdown
        }
        break;

        case CA_ROUNDSTATE_ROUNDFINISHED:
            gametype.shootingDisabled = true;
            this.roundStateEndTime = levelTime + 1500;
            this.countDown = 0;
            this.timelimit = 0;
            this.minuteLeft = 0;
            anon.roundFinished(); // mode 3 reveals names before the survivor/MVP messages
            this.announce1v1Survivor();
            break;

        case CA_ROUNDSTATE_POSTROUND: {
            this.roundStateEndTime = levelTime + 3000;

            // add score to round-winning team
            Entity@ ent;
            Entity@ lastManStanding = null;
            Team@ team;
            int count_alpha, count_beta;
            int count_alpha_total, count_beta_total;

            count_alpha = count_alpha_total = 0;
            @team = @G_GetTeam(TEAM_ALPHA);
            for (int j = 0; @team.ent(j) != null; j++) {
                @ent = @team.ent(j);
                if (!ent.isGhosting()) {
                    count_alpha++;
                    @lastManStanding = @ent;
                    // ch : add round
                    if (@ent.client != null) {
                        ent.client.stats.addRound();
                    }
                }
                count_alpha_total++;
            }

            count_beta = count_beta_total = 0;
            @team = @G_GetTeam(TEAM_BETA);
            for (int j = 0; @team.ent(j) != null; j++) {
                @ent = @team.ent(j);
                if (!ent.isGhosting()) {
                    count_beta++;
                    @lastManStanding = @ent;
                    // ch : add round
                    if (@ent.client != null) {
                        ent.client.stats.addRound();
                    }
                }
                count_beta_total++;
            }

            int soundIndex;

            int roundWinner = -1;
            if (count_alpha > count_beta) {
                roundWinner = TEAM_ALPHA;
            } else if (count_beta > count_alpha) {
                roundWinner = TEAM_BETA;
            }
            ratings.roundFinished(roundWinner);
            statsLog.roundFinished(roundWinner);
            mvp.roundFinished();

            if (count_alpha > count_beta) {
                G_GetTeam(TEAM_ALPHA).stats.addScore(1);

                soundIndex = G_SoundIndex("sounds/announcer/ctf/score_team0" + (1 + (rand() & 1)));
                G_AnnouncerSound(null, soundIndex, TEAM_ALPHA, false, null);
                soundIndex = G_SoundIndex("sounds/announcer/ctf/score_enemy0" + (1 + (rand() & 1)));
                G_AnnouncerSound(null, soundIndex, TEAM_BETA, false, null);

                if (!gametype.isInstagib && count_alpha == 1) {
                    if (count_beta_total > 1) {
                        lastManStanding.client.addAward(S_COLOR_GREEN + "Last Player Standing!");
                        if (alpha_oneVS > ONEVS_AWARD_COUNT) {
                            lastManStanding.client.addAward("Last Man Standing");
                        }
                    }
                }
            } else if (count_beta > count_alpha) {
                G_GetTeam(TEAM_BETA).stats.addScore(1);

                soundIndex = G_SoundIndex("sounds/announcer/ctf/score_team0" + (1 + (rand() & 1)));
                G_AnnouncerSound(null, soundIndex, TEAM_BETA, false, null);
                soundIndex = G_SoundIndex("sounds/announcer/ctf/score_enemy0" + (1 + (rand() & 1)));
                G_AnnouncerSound(null, soundIndex, TEAM_ALPHA, false, null);

                if (!gametype.isInstagib && count_beta == 1) {
                    if (count_alpha_total > 1) {
                        lastManStanding.client.addAward(S_COLOR_GREEN + "Last Player Standing!");
                        if (beta_oneVS > ONEVS_AWARD_COUNT) {
                            lastManStanding.client.addAward("Last Man Standing");
                        }
                    }
                }
            } else { // draw round
                G_CenterPrintMsg(null, "Draw Round!");
            }
        }
        break;

        default:
            break;
        }
    }

    void think() {
        if (this.state == CA_ROUNDSTATE_NONE) {
            return;
        }
		
        if (match.getState() != MATCH_STATE_PLAYTIME) {
            this.endGame();
            return;
        }

        if (this.roundStateEndTime != 0) {
            if (this.roundStateEndTime < levelTime) {
                this.newRoundState(this.state + 1);
                return;
            }

            if (this.countDown > 0) {
                // we can't use the authomatic countdown announces because their are based on the
                // matchstate timelimit, and prerounds don't use it. So, fire the announces "by hand".
                int remainingSeconds = int((this.roundStateEndTime - levelTime) * 0.001f) + 1;
                if (remainingSeconds < 0) {
                    remainingSeconds = 0;
                }

                if (remainingSeconds < this.countDown) {
                    this.countDown = remainingSeconds;

                    if (this.countDown == 4) {
                        int soundIndex = G_SoundIndex("sounds/announcer/countdown/ready0" + (1 + (rand() & 1)));
                        G_AnnouncerSound(null, soundIndex, GS_MAX_TEAMS, false, null);
                    } else if (this.countDown <= 3) {
                        int soundIndex = G_SoundIndex("sounds/announcer/countdown/" + this.countDown + "_0" + (1 + (rand() & 1)));
                        G_AnnouncerSound(null, soundIndex, GS_MAX_TEAMS, false, null);

                    }
                    G_CenterPrintMsg(null, String(this.countDown));
                }
            }
        }

        // if one of the teams has no player alive move from CA_ROUNDSTATE_ROUND
        if (this.state == CA_ROUNDSTATE_ROUND) {
            statsLog.clutchCheck(null);

			// 1 minute left if 1v1
            if (this.minuteLeft > 0) {
                uint left = this.minuteLeft - levelTime;

                if (caTimelimit1v1 != 0 && (caTimelimit1v1 * 1000) == left) {
                    if (caTimelimit1v1 < 60) {
                        G_CenterPrintMsg(null, caTimelimit1v1 + " seconds left. Hurry up!");
                    } else {
                        uint minutes;					
                        uint seconds = caTimelimit1v1 % 60;
						
                        if (seconds == 0) {
                            minutes = caTimelimit1v1 / 60;
                            if (minutes == 1) {
                                G_CenterPrintMsg(null, minutes + " minute left. Hurry up!");
                            } else {
                                G_CenterPrintMsg(null, minutes + " minutes left. Hurry up!");							
                            }
                        } else {
                            minutes = (caTimelimit1v1 - seconds) / 60;
                            G_CenterPrintMsg(null, minutes + " minutes and " + seconds + " seconds left. Hurry up!");
                        }
                    }
                }
				
                int remainingSeconds = int(left * 0.001f) + 1;
                if (remainingSeconds < 0) {
                    remainingSeconds = 0;
                }
				
                this.timelimit = remainingSeconds;
                match.setClockOverride(minuteLeft - levelTime);
				
                if (levelTime > this.minuteLeft) {
                    G_CenterPrintMsg(null, S_COLOR_RED + 'Timelimit hit!');
                    this.newRoundState(this.state + 1);
                }
            }
		
			// if one of the teams has no player alive move from CA_ROUNDSTATE_ROUND
            Entity@ ent;
            Team@ team;
            int count;

            if (!this.reached1v1 && this.aliveCount(TEAM_ALPHA) == 1 && this.aliveCount(TEAM_BETA) == 1) {
                this.reached1v1 = true;
            }

            for (int i = TEAM_ALPHA; i < GS_MAX_TEAMS; i++) {
                @team = @G_GetTeam(i);
                count = 0;

                for (int j = 0; @team.ent(j) != null; j++) {
                    @ent = @team.ent(j);
                    if (!ent.isGhosting()) {
                        count++;
                    }
                }

                if (count == 0) {
                    this.newRoundState(this.state + 1);
                    break; // no need to continue
                }
            }
        }
    }

    int aliveCount(int teamNum) {
        Team@ team = @G_GetTeam(teamNum);
        int count = 0;
        for (int j = 0; @team.ent(j) != null; j++) {
            if (!team.ent(j).isGhosting()) {
                count++;
            }
        }
        return count;
    }

    // A round that came down to a 1v1 and has just been won: tell everyone how much
    // health the winner had left, e.g. "Bob survived with 70HP" (number coloured by health).
    void announce1v1Survivor() {
        if (!this.reached1v1) {
            return;
        }

        Entity@ survivor = null;
        int alive = 0;
        for (int i = TEAM_ALPHA; i < GS_MAX_TEAMS; i++) {
            Team@ team = @G_GetTeam(i);
            for (int j = 0; @team.ent(j) != null; j++) {
                Entity@ ent = @team.ent(j);
                if (!ent.isGhosting()) {
                    alive++;
                    @survivor = @ent;
                }
            }
        }

        // nobody left (both died) or both still up (1v1 time limit): no winner to report
        if (alive != 1 || @survivor.client == null) {
            return;
        }

        // round up like the HUD does, so a survivor on 0.5 health shows 1, not 0
        int hp = int(survivor.health);
        if (survivor.health > hp) {
            hp++;
        }
        if (hp < 1) {
            hp = 1;
        }

        String colour;
        if (hp <= 75) {
            colour = S_COLOR_RED;
        } else if (hp <= 150) {
            colour = S_COLOR_ORANGE;
        } else if (hp <= 225) {
            colour = S_COLOR_YELLOW;
        } else {
            colour = S_COLOR_GREEN; // also above 300 (vamp)
        }

        G_PrintMsg(null, displayName(survivor.client) + S_COLOR_WHITE + " survived with " + colour + hp + S_COLOR_WHITE + "HP\n");
    }

    void playerKilled(Entity@ target, Entity@ attacker, Entity@ inflictor) {
        Entity@ ent;
        Team@ team;

        if (this.state != CA_ROUNDSTATE_ROUND) {
            return;
        }

        if (@target != null && @target.client != null && @attacker != null && @attacker.client != null) {
            G_PrintMsg(target, "You were fragged by " + displayName(attacker.client) + "\n");

            // if the attacker is the only remaining player on the team, report number of remaining enemies

            int attackerCount = 0, targetCount = 0;

            // count attacker teammates
            @team = @G_GetTeam(attacker.team);
            for (int j = 0; @team.ent(j) != null; j++) {
                @ent = @team.ent(j);
                if (!ent.isGhosting()) {
                    attackerCount++;
                }
            }

            // count target teammates
            @team = @G_GetTeam(target.team);
            for (int j = 0; @team.ent(j) != null; j++) {
                @ent = @team.ent(j);
                if (!ent.isGhosting() && @ent != @target) {
                    targetCount++;
                }
            }

            if (attackerCount == 1 && targetCount == 1) {
                G_PrintMsg(null, "1v1! Good luck!\n");
                attacker.client.addAward("1v1! Good luck!");

                // find the alive player in target team again (doh)
                @team = @G_GetTeam(target.team);
                for (int j = 0; @team.ent(j) != null; j++) {
                    @ent = @team.ent(j);
                    if (ent.isGhosting() || @ent == @target) {
                        continue;
                    }

                    ent.client.addAward(S_COLOR_ORANGE + "1v1! Good luck!");
                    break;
                }
				
                this.minuteLeft = levelTime + (caTimelimit1v1 * 1000);
            } else if (attackerCount == 1 && targetCount > 1) {
                attacker.client.addAward("1v" + targetCount + "! You're on your own!");

                // console print for the team
                @team = @G_GetTeam(attacker.team);
                for (int j = 0; @team.ent(j) != null; j++) {
                    G_PrintMsg(team.ent(j), "1v" + targetCount + "! " + displayName(attacker.client) + " is on its own!\n");
                }
                
                // ch : update last man standing count
                if (attacker.team == TEAM_ALPHA && targetCount > alpha_oneVS) {
                    alpha_oneVS = targetCount; 
                } else if (attacker.team == TEAM_BETA && targetCount > beta_oneVS) {
                    beta_oneVS = targetCount;
                }
            } else if (attackerCount > 1 && targetCount == 1) {
                Entity@ survivor;

                // find the alive player in target team again (doh)
                @team = @G_GetTeam(target.team);
                for (int j = 0; @team.ent(j) != null; j++) {
                    @ent = @team.ent(j);
                    if (ent.isGhosting() || @ent == @target) {
                        continue;
                    }

                    ent.client.addAward("1v" + attackerCount + "! You're on your own!");
                    @survivor = @ent;
                    break;
                }

                // console print for the team
                for (int j = 0; @team.ent(j) != null; j++) {
                    @ent = @team.ent(j);
                    G_PrintMsg(ent, "1v" + attackerCount + "! " + displayName(survivor.client) + " is on its own!\n");
                }
                
                // ch : update last man standing count
                if (target.team == TEAM_ALPHA && attackerCount > alpha_oneVS) {
                    alpha_oneVS = attackerCount; 
                } else if (target.team == TEAM_BETA && attackerCount > beta_oneVS) {
                    beta_oneVS = attackerCount;
                }
            }
            
            // check for generic awards for the frag
            if (attacker.team != target.team) {
                award_playerKilled(@target, @attacker, @inflictor);
            }
        }
        
        // ch : add a round for victim
        if (@target != null && @target.client != null) {
            target.client.stats.addRound();
        }
    }
};
