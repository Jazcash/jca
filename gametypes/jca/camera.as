// Livestream camera: a real game client running headless on the server box (Xvfb + software GL,
// captured by ffmpeg; see .claude/docs/server.md "Livestream") joins as a spectator, and this file
// points its chasecam at the highest-rated player still alive.
//
// The camera is recognised by its address, not just its name: it connects over loopback, and the
// engine writes the real address into the "ip" userinfo key (SV_UserinfoChanged), so nobody else can
// pass as it. It has no Steam, and the live build (82128e31) only skips Steam auth for WarforkTV
// relays, so it connects flagged as one (camera/tvconnect.c); client.tv is true for it.
//
// Target choice: humans before bots, then highest rating mu (unrated players count as the baseline).
// Once following someone the camera stays on them while they're alive; when they die it keeps
// showing them for CAMERA_DEATH_HOLD_MS (the engine keeps a dead player as a valid chase target,
// G_Chase_IsValidTarget), then moves to the best player still alive. During the countdown it
// always picks the best player, since teams may have just changed.
//
// The target is chosen every frame, in warmup too, whether or not the camera is connected: live.json
// publishes it ("follow", and "cam" per player), and the browser viewer at jazcash.com/jca/live
// switches its first-person view to the same player.

const uint CAMERA_DEATH_HOLD_MS = 2000;

Cvar g_jca_camera("g_jca_camera", "1", 0);
Cvar g_jca_camera_name("g_jca_camera_name", "JCA TV", 0);

class CameraDirector {
    int target = -1;      // playerNum being followed, -1 for none
    uint diedAt = 0;      // levelTime the target died, 0 while they're alive
    String joinedAt = ""; // statsNow() when the camera last entered the game ("enterGame"), for live.json

    // The client opens its in-game menu by itself after every map load for spectators (cgame's
    // "bring up the game menu after reconnecting", cg_view.cpp), and nothing the server sends can close
    // it. live.json's cameraJoined changes on each entry, and the camera's wrapper script
    // (scripts/camera.sh) presses Escape once a few seconds later.
    void enteredGame(Client@ client) {
        if (this.isCamera(client)) {
            this.joinedAt = "" + statsNow();
        }
    }

    bool isCamera(Client@ client) {
        if (@client == null || client.isBot() || !g_jca_camera.boolean) {
            return false;
        }
        String ip = client.getUserInfoKey("ip");
        return client.tv && ip.substr(0, 4) == "127." && client.name.removeColorTokens() == g_jca_camera_name.string;
    }

    // The camera, or any WarforkTV relay (the one the browser viewer at jazcash.com/jca/live watches through,
    // ~/warfork-web): clients that only broadcast the game, left out of everything that counts humans. Any TV client,
    // wherever it connects from: since 2026-12 the relays run on the hub (jazcash.com's box) and watch every JCA
    // server, so a remote server's relay doesn't come from 127.x (it was relays from 127.x only until then). A TV
    // client is a spectator that can't move or vote, so a player who sets the TV bit themselves gains nothing.
    bool isBroadcaster(Client@ client) {
        if (@client == null || client.isBot()) {
            return false;
        }
        return this.isCamera(client) || client.tv;
    }

    // The camera's slot, or -1. Only one camera is expected; the first one wins.
    Client@ camera() {
        for (int i = 0; i < maxClients; i++) {
            Client@ client = @G_GetClient(i);
            if (@client != null && client.state() >= CS_SPAWNED && this.isCamera(client)) {
                return client;
            }
        }
        return null;
    }

    bool alive(Client@ client) {
        if (@client == null || client.state() < CS_SPAWNED) {
            return false;
        }
        if (client.team != TEAM_ALPHA && client.team != TEAM_BETA) {
            return false;
        }
        Entity@ ent = client.getEnt();
        return !ent.isGhosting() && ent.health > 0;
    }

    int best() {
        int bestNum = -1;
        double bestScore = 0;
        for (int i = 0; i < maxClients; i++) {
            Client@ client = @G_GetClient(i);
            if (!this.alive(client) || this.isCamera(client)) {
                continue;
            }
            double score = ratings.muOf(client) + (client.isBot() ? -1000.0 : 0.0);
            if (bestNum < 0 || score > bestScore) {
                bestNum = i;
                bestScore = score;
            }
        }
        return bestNum;
    }

    void think() {
        this.chooseTarget();

        Client@ cam = this.camera();
        if (@cam == null) {
            return;
        }

        // the camera never plays
        if (cam.team != TEAM_SPECTATOR) {
            teamManager.leaveQueue(cam, false);
            cam.team = TEAM_SPECTATOR;
            cam.respawn(true);
        }

        // Only point at a living target: while holding on a dead one the engine already shows them,
        // and if it has dropped them (a ghost isn't a valid chase target) asking again just prints
        // "Requested chasecam target is not available" to the camera every frame.
        if (this.alive(@G_GetClient(this.target >= 0 ? this.target : 0)) && this.target >= 0
            && (!cam.chaseActive || cam.chaseTarget != this.target + 1)) {
            cam.chaseCam("" + this.target, false);
        }
    }

    void chooseTarget() {
        Client@ current = (this.target >= 0) ? @G_GetClient(this.target) : null;
        bool keep = this.alive(current);
        if (keep) {
            this.diedAt = 0;
        } else if (@current != null && current.state() >= CS_SPAWNED
                   && (current.team == TEAM_ALPHA || current.team == TEAM_BETA)) {
            // just died: hold on them for a moment so the death is on screen
            if (this.diedAt == 0) {
                this.diedAt = levelTime;
            }
            keep = levelTime - this.diedAt < CAMERA_DEATH_HOLD_MS;
        }
        if (caRound.state == CA_ROUNDSTATE_PREROUND) {
            keep = false;
        }
        if (!keep) {
            int next = this.best();
            if (next != this.target) {
                this.diedAt = 0;
            }
            this.target = next;
        }
    }
}

CameraDirector cameraDirector;
