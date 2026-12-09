// JazHUD: Jazcash's client HUD (source in hud/jazhud/, built by scripts/build-jazhud-pak.sh into
// assets/jca_jazhud_v<N>.pk3). It's the default HUD with the health shown as four 75HP segments (one per EB
// shot), coloured by shots left. Players turn it on themselves with `cg_clientHUD jazhud`, plus `cg_specHUD jazhud`
// for spectating (a warmup tip says so); the server can't change a client's HUD.
//
// precache() puts the pak on the pure list, so every player downloads it on joining, the same way as the
// flags pak (flags.as). The HUD knows it's on JCA through JAZHUD_FLAG_CS (main.as, set every frame in
// GT_ThinkRules); anywhere else it draws the stock health/armour.
const String JAZHUD_PROBE = "huds/jca_jazhud_v1.txt";

class JazHud {
    // call from GT_InitGametype: G_PureFile only works while the map is loading
    void precache() {
        if (G_FileExists(JAZHUD_PROBE)) {
            G_PureFile(JAZHUD_PROBE);
        }
    }
}

JazHud jazHud;
