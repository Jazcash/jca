// Welcome message shown to each player when they enter the game (the "enterGame" score
// event, after the client has loaded in). Called from GT_ScoreEvent. The script reloads on
// every map change, so players see it again on each new map.

void showWelcome(Client@ client) {
    if (@client == null || client.isBot()) {
        return;
    }

    String msg = "See " + S_COLOR_CYAN + "jazcash.com/jca" + S_COLOR_WHITE + " for leaderboards and player info";

    G_PrintMsg(client.getEnt(), msg + "\n"); // chat area (and console)
    G_CenterPrintMsg(client.getEnt(), msg);
}
