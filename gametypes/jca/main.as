uint caTimelimit1v1;

Cvar g_ca_timelimit1v1 = Cvar("g_ca_timelimit1v1", "60", 0);

Cvar g_noclass_inventory = Cvar( "g_noclass_inventory", "gb mg rg gl rl pg lg eb cells shells grens rockets plasma lasers bolts bullets", 0 );
Cvar g_class_strong_ammo = Cvar( "g_class_strong_ammo", "1 75 20 20 40 125 180 15", 0 ); // GB MG RG GL RL PG LG EB

const int CA_ROUNDSTATE_NONE = 0;
const int CA_ROUNDSTATE_PREROUND = 1;
const int CA_ROUNDSTATE_ROUND = 2;
const int CA_ROUNDSTATE_ROUNDFINISHED = 3;
const int CA_ROUNDSTATE_POSTROUND = 4;

// Telefrags call G_Damage with 100000; count them as a full-health kill in our stats.
const float TELEFRAG_RAW_DAMAGE = 100000.0f;
const float TELEFRAG_STAT_DAMAGE = 300.0f;

const float SPAWN_HEALTH = 300.0f; // no armor, just health. Stock CA's 100hp + 150ra is worth 250 (each armor point
                                    // stops one damage: ARMOR_PROTECTION = ARMOR_DEGRADATION = 0.66), so this is ~20% tankier, on purpose

// HUD flag for JazHUD (Jazcash's client HUD, huds/jazhud.hud): every client's STAT_MESSAGE_OTHER is set to this
// configstring index every frame (GT_ThinkRules), and JazHUD draws its 300HP health bar only when
// %MESSAGE_OTHER is exactly this number (CS_GENERAL is 3744 in the live engine, so 3751), else the stock one.
// HUD scripts have no gametype variable, so this is how the HUD knows it's on JCA. Stock HUDs draw
// MESSAGE_OTHER as the text of that configstring (drawStatString), so it must stay EMPTY: never write it.
const int JAZHUD_FLAG_CS = CS_GENERAL + 7; // +0/+1 alive counts, +2..+5 the map vote, +6 replay marks

cCARound caRound;