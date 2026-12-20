// Builds assets/jca_flags_v3.pk3: one square PNG per country at gfx/flags/<cc>.png, plus the probe
// gfx/flags/jca_flags_v3.txt that flags.as pure-lists.
//
//   scripts/build-flags.sh
//
// The scoreboard's %p column draws icons as a square one text line high (the font height, which grows
// with the screen: about 26px at 1080p, 34px at 1440p, cg_scoreboardFontSize 12 Droid Sans), drawn
// from the top of the row. In the live client (2.15, engine 82128e31) the row itself is a fixed 32px
// whatever the resolution (newer engine source makes it 1.25 lines). So no single placement is centred
// everywhere: the flag (4:3, 56x42 of the 64x64 square) sits at rows 13-55, centred at 0.53 of the
// square, which puts it about 2px above the row's centre at 1080p and 2px below at 1440p, inside the
// row at both. v2 used the bottom 3/4 (rows 16-64): centred at 1080p but 2px past the row at 1440p.
// Flags come from the flag-icons npm package (MIT, https://github.com/lipis/flag-icons).
// The gametype puts the pak on the pure list at map load (flags.as precache), so clients download it.
// If the flags change, bump the version in the name (and PAK_NAME in build-flags.sh, FLAGS_PROBE in
// flags.as) so clients don't keep a stale copy.

const fs = require("fs");
const path = require("path");
const sharp = require("sharp");

const SIZE = 64;
const FLAG_W = 56;
const FLAG_H = 42; // 4:3
const TOP = 13;
const LEFT = (SIZE - FLAG_W) / 2;
const [, , flagDir, outDir] = process.argv;

(async () => {
    const files = fs.readdirSync(flagDir).filter((f) => /^[a-z]{2}\.svg$/.test(f));
    fs.mkdirSync(path.join(outDir, "gfx/flags"), { recursive: true });
    for (const f of files) {
        const flag = await sharp(path.join(flagDir, f), { density: 300 })
            .resize(FLAG_W, FLAG_H, { fit: "fill" })
            .png()
            .toBuffer();
        await sharp(flag)
            .extend({ top: TOP, bottom: SIZE - FLAG_H - TOP, left: LEFT, right: SIZE - FLAG_W - LEFT, background: { r: 0, g: 0, b: 0, alpha: 0 } })
            .png({ compressionLevel: 9 })
            .toFile(path.join(outDir, "gfx/flags", f.replace(".svg", ".png")));
    }
    console.log(`${files.length} flags`);
})();
