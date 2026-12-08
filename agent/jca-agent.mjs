#!/usr/bin/env node
// jca-agent: links one JCA game server to jazcash.com (the hub), wherever each of them runs.
//
// Runs next to the game server (systemd: jca-agent.service, agent/jca-agent.service in this repo) and moves files
// between the game's write dir and the hub's agent API (/api/jca/agent/*, server/utils/jca/agent.ts in
// ~/jazcash.com, README "Multiple servers" there):
//   up, every 2s:   new complete lines of stats/jca-events.jsonl and wfconsole.log (appended at the hub, by offset:
//                   the hub only takes bytes that start where its copy ends, so nothing is sent twice or skipped),
//                   stats/jca-live.json and stats/jca-maps.json when they change;
//   down, every 5s: the files the site writes for the game (ratings/jca-hub.txt, stats/jca-countries.txt,
//                   jca-announce.txt, jca-rotation.txt, jca-tips.txt, jca-maptitles.txt), written atomically;
//   up, every 60s:  finished demos (demos/server/*.wfdz22 not changed for 30s) the hub doesn't have yet.
// The game never waits on any of this. If the hub is down, the game's files keep growing and the agent catches up
// when it's back.
//
// Settings (environment, usually from /etc/jca-agent.env):
//   JCA_HUB        https://jazcash.com
//   JCA_TOKEN      this server's token (its sha256 is the server's tokenSha256 in the hub's ~/jca-data/servers.json)
//   JCA_WRITE_DIR  the game's write dir, default ~/.local/share/warfork-2.1/basewf
//   JCA_AGENT_STATE where it keeps its own state, default ~/.local/state/jca-agent.json
//   JCA_START_OFFSETS  "events=<bytes>,console=<bytes>": only for the first run when the hub already has a copy of
//                  this server's logs (London's move onto its agent): where the local files line up with the hub's.
//
// A log that is replaced (wfconsole.log if someone deletes it: a new inode) carries on at the hub after what's
// already there: the agent keeps a `base` per log (hub size = base + local offset) in its state file. Nothing is ever
// sent twice: if the hub has more than the local file, the agent only sends what the file gets next.
// Node 20+, no dependencies.

import { createHash } from "node:crypto";
import { createReadStream, existsSync, mkdirSync, readdirSync, readFileSync, renameSync, statSync, writeFileSync } from "node:fs";
import { open } from "node:fs/promises";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { Readable } from "node:stream";

const HUB = (process.env.JCA_HUB || "https://jazcash.com").replace(/\/$/, "");
const TOKEN = process.env.JCA_TOKEN || "";
const WRITE_DIR = process.env.JCA_WRITE_DIR || join(homedir(), ".local/share/warfork-2.1/basewf");
const STATE_PATH = process.env.JCA_AGENT_STATE || join(homedir(), ".local/state/jca-agent.json");

const LOGS = { events: "stats/jca-events.jsonl", console: "wfconsole.log" };
const REPLACED = { live: "stats/jca-live.json", maps: "stats/jca-maps.json" };
const DOWN_FILES = [
    "ratings/jca-hub.txt",
    "stats/jca-countries.txt",
    "stats/jca-announce.txt",
    "stats/jca-rotation.txt",
    "stats/jca-tips.txt",
    "stats/jca-maptitles.txt",
];
const DEMOS_DIR = "demos/server";
const DEMO_NAME = /^[\w.#+-]+\.wfdz\d+$/;
const DEMOS_KEPT = 200; // the hub keeps this many per server, so never send one older than all of those
const CHUNK = 1024 * 1024;
const UP_MS = 2000;
const DOWN_MS = 5000;
const DEMOS_MS = 60_000;
const DEMO_SETTLE_MS = 30_000;
const TIMEOUT_MS = 20_000;
const DEMO_TIMEOUT_MS = 120_000;

if (!/^\S{16,}$/.test(TOKEN)) {
    console.error("jca-agent: JCA_TOKEN isn't set (see /etc/jca-agent.env)");
    process.exit(2);
}

// ---- state ----------------------------------------------------------------------------------------------

function loadState() {
    try {
        return JSON.parse(readFileSync(STATE_PATH, "utf8"));
    } catch {
        return {};
    }
}

const state = loadState(); // { logs: { events: { base, ino }, console: { base, ino } } }
state.logs ??= {};

function saveState() {
    mkdirSync(dirname(STATE_PATH), { recursive: true });
    writeFileSync(`${STATE_PATH}.tmp`, JSON.stringify(state));
    renameSync(`${STATE_PATH}.tmp`, STATE_PATH);
}

// ---- hub requests ---------------------------------------------------------------------------------------

class HubError extends Error {
    constructor(status, body) {
        super(`hub answered ${status}: ${String(body).slice(0, 200)}`);
        this.status = status;
        this.body = body;
    }
}

async function hub(method, path, { body, json, length, timeout = TIMEOUT_MS, ok409 = false } = {}) {
    const headers = { authorization: `Bearer ${TOKEN}` };
    if (length !== undefined) headers["content-length"] = String(length);
    if (json !== undefined) {
        headers["content-type"] = "application/json";
        body = JSON.stringify(json);
    } else if (body !== undefined) {
        headers["content-type"] = "application/octet-stream";
    }
    const res = await fetch(`${HUB}/api/jca/agent/${path}`, {
        method,
        headers,
        body,
        duplex: body instanceof ReadableStream ? "half" : undefined, // a streamed demo
        signal: AbortSignal.timeout(timeout),
    });
    const text = await res.text();
    if (res.ok || (ok409 && res.status === 409)) return { status: res.status, data: text ? JSON.parse(text) : null };
    throw new HubError(res.status, text);
}

// One line per kind of failure a minute, so a long hub outage doesn't fill the journal.
const lastComplaint = new Map();
function complain(kind, err) {
    const now = Date.now();
    if (now - (lastComplaint.get(kind) ?? 0) < 60_000) return;
    lastComplaint.set(kind, now);
    console.error(`jca-agent: ${kind}: ${err?.message ?? err}`);
}

// ---- up: the two logs -----------------------------------------------------------------------------------

let hubSizes = null; // { events, console }: where the hub's copies end

function startOffsets() {
    const out = {};
    for (const part of (process.env.JCA_START_OFFSETS || "").split(",")) {
        const [k, v] = part.split("=");
        if (k in LOGS && /^\d+$/.test(v ?? "")) out[k] = Number(v);
    }
    return out;
}

/** Where in the local file the hub's copy ends, after working out the base for a new or replaced file. */
function localOffset(name, stat) {
    const hubSize = hubSizes[name];
    let log = state.logs[name];
    if (!log) {
        // first run: the hub's copy is this file from the start, unless told where they line up
        const start = startOffsets()[name];
        log = state.logs[name] = { base: start === undefined ? 0 : hubSize - start, ino: stat.ino };
        saveState();
    }
    let offset = hubSize - log.base;
    if (log.ino !== stat.ino || offset < 0) {
        // a new file (wfconsole.log deleted and started again), or the hub's copy lost data: all of it goes after the hub's
        console.log(`jca-agent: ${LOGS[name]} is a new file; sending it from its start, after the hub's ${hubSize} bytes`);
        log.base = hubSize;
        log.ino = stat.ino;
        saveState();
        offset = 0;
    } else if (offset > stat.size) {
        // the hub has more than this file holds: never resend what may already be there (that would duplicate events),
        // carry on with whatever this file gets next
        console.error(`jca-agent: the hub has ${offset - stat.size} bytes more of ${LOGS[name]} than this file; carrying on from its end`);
        log.base = hubSize - stat.size;
        saveState();
        offset = stat.size;
    }
    return offset;
}

async function sendLog(name) {
    const file = join(WRITE_DIR, LOGS[name]);
    for (;;) {
        let stat;
        try {
            stat = statSync(file);
        } catch {
            return; // nothing logged yet
        }
        const offset = localOffset(name, stat);
        if (offset >= stat.size) return;

        const fh = await open(file, "r");
        let chunk;
        try {
            const buf = Buffer.alloc(Math.min(CHUNK, stat.size - offset));
            const { bytesRead } = await fh.read(buf, 0, buf.length, offset);
            chunk = buf.subarray(0, bytesRead);
        } finally {
            await fh.close();
        }
        const end = chunk.lastIndexOf(0x0a);
        if (end === -1) {
            if (chunk.length === CHUNK) throw new Error(`${LOGS[name]} has a line over ${CHUNK} bytes at ${offset}`);
            return; // only part of a line so far
        }
        chunk = chunk.subarray(0, end + 1);

        const hubSize = hubSizes[name];
        const { status, data } = await hub("POST", `append?file=${name}&offset=${hubSize}`, { body: chunk, ok409: true });
        hubSizes[name] = data.size;
        // a 409 (an earlier send got there but its answer didn't): localOffset works out where that leaves us
        if (status === 409) console.log(`jca-agent: the hub has ${data.size} bytes of ${LOGS[name]}, not ${hubSize}; carrying on from there`);
    }
}

// ---- up: live.json and maps.json ------------------------------------------------------------------------

const sentMtime = {};

async function sendReplaced(name) {
    const file = join(WRITE_DIR, REPLACED[name]);
    let stat;
    try {
        stat = statSync(file);
    } catch {
        return;
    }
    if (sentMtime[name] === stat.mtimeMs) return;
    const content = readFileSync(file);
    await hub("PUT", `file?name=${name}`, { body: content });
    sentMtime[name] = stat.mtimeMs;
}

async function upLoop() {
    try {
        if (!hubSizes) hubSizes = (await hub("GET", "state")).data;
        await sendLog("events");
        await sendLog("console");
        await sendReplaced("live");
        await sendReplaced("maps");
    } catch (err) {
        hubSizes = null; // ask again next time
        complain("sending to the hub failed", err);
    }
    setTimeout(upLoop, UP_MS);
}

// ---- down: the files the site writes for the game -------------------------------------------------------

const etag = (buf) => createHash("sha1").update(buf).digest("hex");
const have = {};
for (const rel of DOWN_FILES) {
    try {
        have[rel] = etag(readFileSync(join(WRITE_DIR, rel)));
    } catch {
        // not there yet
    }
}

async function downLoop() {
    try {
        const { data } = await hub("POST", "sync", { json: { have } });
        for (const [rel, f] of Object.entries(data.files ?? {})) {
            if (!DOWN_FILES.includes(rel)) continue;
            const file = join(WRITE_DIR, rel);
            mkdirSync(dirname(file), { recursive: true });
            writeFileSync(`${file}.tmp`, f.content);
            renameSync(`${file}.tmp`, file); // the game never sees a half-written file
            have[rel] = f.etag;
        }
    } catch (err) {
        complain("fetching from the hub failed", err);
    }
    setTimeout(downLoop, DOWN_MS);
}

// ---- up: demos ------------------------------------------------------------------------------------------

async function demosLoop() {
    try {
        const dir = join(WRITE_DIR, DEMOS_DIR);
        if (existsSync(dir)) {
            const hubDemos = (await hub("GET", "demos")).data.demos ?? [];
            const there = new Set(hubDemos.map((d) => `${d.name} ${d.size}`));
            const oldestKept = hubDemos.length >= DEMOS_KEPT ? hubDemos.map((d) => d.name).sort()[0] : "";
            const now = Date.now();
            const todo = readdirSync(dir)
                .filter((name) => DEMO_NAME.test(name) && name > oldestKept)
                .map((name) => ({ name, stat: statSync(join(dir, name)) }))
                .filter(({ name, stat }) => now - stat.mtimeMs > DEMO_SETTLE_MS && !there.has(`${name} ${stat.size}`))
                .sort((a, b) => (a.name < b.name ? -1 : 1));
            for (const { name, stat } of todo) {
                // streamed, so a big demo doesn't count against the agent's memory cap
                const body = Readable.toWeb(createReadStream(join(dir, name), { start: 0, end: stat.size - 1 }));
                await hub("PUT", `demo?name=${encodeURIComponent(name)}`, { body, length: stat.size, timeout: DEMO_TIMEOUT_MS });
                console.log(`jca-agent: sent demo ${name} (${stat.size} bytes)`);
            }
        }
    } catch (err) {
        complain("sending demos failed", err);
    }
    setTimeout(demosLoop, DEMOS_MS);
}

console.log(`jca-agent: ${WRITE_DIR} <-> ${HUB}`);
upLoop();
downLoop();
setTimeout(demosLoop, 10_000);
