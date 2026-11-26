// Builds assets/jca_flags_v2.pk3: one square PNG per country at gfx/flags/<cc>.png.
//
//   scripts/build-flags.sh
//
// The scoreboard's %p column draws icons as a square the height of a text line, so each 4:3 flag
// sits in a square with a transparent bar above it, otherwise it would be squashed. The icon is drawn
// at the top of a row that is 1.25 lines tall, so putting the flag in the bottom 3/4 of the square
// lines its centre up with the name text.
// Flags come from the flag-icons npm package (MIT, https://github.com/lipis/flag-icons).
// The gametype puts the pak on the pure list at map load (flags.as precache), so clients download it.
// If the flags change, bump the version in the name (and PAK_NAME in build-flags.sh) so clients don't keep a
// stale copy.

const fs = require("fs");
const path = require("path");
const sharp = require("sharp");

const SIZE = 64;
const FLAG_H = 48; // 4:3
const [, , flagDir, outDir] = process.argv;

(async () => {
    const files = fs.readdirSync(flagDir).filter((f) => /^[a-z]{2}\.svg$/.test(f));
    fs.mkdirSync(path.join(outDir, "gfx/flags"), { recursive: true });
    for (const f of files) {
        const flag = await sharp(path.join(flagDir, f), { density: 300 })
            .resize(SIZE, FLAG_H, { fit: "fill" })
            .png()
            .toBuffer();
        await sharp(flag)
            .extend({ top: SIZE - FLAG_H, bottom: 0, left: 0, right: 0, background: { r: 0, g: 0, b: 0, alpha: 0 } })
            .png({ compressionLevel: 9 })
            .toFile(path.join(outDir, "gfx/flags", f.replace(".svg", ".png")));
    }
    console.log(`${files.length} flags`);
})();
