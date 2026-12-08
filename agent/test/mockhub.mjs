// Minimal stand-in for jazcash.com's /api/jca/agent/* (same contract as server/utils/jca/agent.ts).
import { createHash } from "node:crypto";
import { appendFileSync, existsSync, mkdirSync, readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { dirname, join } from "node:path";

const ROOT = process.argv[2];
const TOKEN = "testtoken-0123456789abcdef";
const files = { events: "stats/jca-events.jsonl", console: "wfconsole.log" };
const size = (f) => (existsSync(f) ? statSync(f).size : 0);
const p = (rel) => join(ROOT, "hub", rel);

createServer(async (req, res) => {
    const url = new URL(req.url, "http://x");
    const chunks = [];
    for await (const c of req) chunks.push(c);
    const body = Buffer.concat(chunks);
    const send = (status, obj) => {
        res.writeHead(status, { "content-type": "application/json" });
        res.end(JSON.stringify(obj));
    };
    if (req.headers.authorization !== `Bearer ${TOKEN}`) return send(401, {});
    const route = url.pathname.replace("/api/jca/agent/", "");
    if (route === "state") return send(200, { events: size(p(files.events)), console: size(p(files.console)) });
    if (route === "append") {
        const f = p(files[url.searchParams.get("file")]);
        const off = Number(url.searchParams.get("offset"));
        if (off !== size(f)) return send(409, { size: size(f) });
        mkdirSync(dirname(f), { recursive: true });
        appendFileSync(f, body);
        return send(200, { size: size(f) });
    }
    if (route === "file") {
        const f = p(`stats/jca-${url.searchParams.get("name")}.json`);
        mkdirSync(dirname(f), { recursive: true });
        writeFileSync(f, body);
        return send(200, { ok: true });
    }
    const dd = p("demos/server");
    if (route === "demos") return send(200, { demos: existsSync(dd) ? readdirSync(dd).map((name) => ({ name, size: size(join(dd, name)) })) : [] });
    if (route === "demo") {
        if (Number(req.headers["content-length"]) !== body.length) return send(400, {});
        mkdirSync(dd, { recursive: true });
        writeFileSync(join(dd, url.searchParams.get("name")), body);
        return send(200, { ok: true });
    }
    if (route === "sync") {
        const have = JSON.parse(body.toString()).have ?? {};
        const out = {};
        for (const rel of ["ratings/jca-hub.txt", "stats/jca-announce.txt"]) {
            const f = p(rel);
            if (!existsSync(f)) continue;
            const c = readFileSync(f);
            const tag = createHash("sha1").update(c).digest("hex");
            if (have[rel] !== tag) out[rel] = { etag: tag, content: c.toString() };
        }
        return send(200, { files: out });
    }
    send(404, {});
}).listen(Number(process.argv[3]), "127.0.0.1");
