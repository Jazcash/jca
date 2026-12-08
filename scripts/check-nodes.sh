#!/bin/bash
# Checks that every JCA game server runs the same things: this box (the hub) against every node in
# ~/jca-data/nodes.json, and this box's gametype and agent against the `deployed` tag. Read-only, safe any time.
#
#   scripts/check-nodes.sh [--full]
#
# Compares, per server: the deployed gametype files, map/JCA paks (by size; --full compares their sha1, reading
# ~1.3GB on each box at low priority), map titles (maps/*.txt), the config files and systemd units the jca repo's
# server/ deploys (as of the `deployed-config` tag; each box's own server-secrets.cfg is never compared), the agent
# and its unit, the engine (wf_server binary, Steam's paks, commit.txt), and whether warfork and jca-agent are running.
# Home dirs, unit users and the agent's node binary differ per box by design and are normalised away.
#
# Exit 0 when everything matches, 1 when something differs or isn't running, 2 when a node couldn't be reached.
# How to fix what it finds: gametype/agent/JCA paks -> scripts/deploy.sh, configs/systemd/maps/*.txt ->
# scripts/deploy-config.sh, map paks -> scripts/sync-node-maps.sh, engine -> a restart of the older one (steamcmd
# updates at start; only when it's empty), anything else -> docs/server.md "Multiple servers and the agent".
set -euo pipefail

full=()
case "${1:-}" in
    --full) full=(--full) ;;
    -h|--help) sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    "") ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
esac

cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
# shellcheck source=nodes.sh
. scripts/nodes.sh

# the files server/ deploys, as of the last config deploy
configs=()
units=()
if git rev-parse -q --verify refs/tags/deployed-config >/dev/null; then
    while read -r f; do
        case "$f" in
            *.example) ;;
            server/home/basewf/maps/*.txt) ;; # compared as maptitles (every maps/*.txt)
            server/install/*) configs+=("warfork/server/${f#server/install/}") ;;
            server/home/*) configs+=(".local/share/warfork-2.1/${f#server/home/}") ;;
            server/systemd/*) units+=("${f#server/systemd/}") ;;
        esac
    done < <(git ls-tree -r --name-only refs/tags/deployed-config -- server)
fi
args=("${full[@]+"${full[@]}"}" "${configs[@]+"${configs[@]}"}" -- "${units[@]+"${units[@]}"}")

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/m"

# what the `deployed` tag says the gametype and agent should be (compared with this box only)
if git rev-parse -q --verify refs/tags/deployed >/dev/null; then
    mkdir "$tmp/tag"
    git archive refs/tags/deployed gametypes/jca gametypes/jca.gt gametypes/jca.gtd | tar -x -C "$tmp/tag"
    (cd "$tmp/tag/gametypes" && find . -path './jca*' -type f | sort | while read -r f; do
        printf 'gametype\t%s\t%s\n' "${f#./}" "$(sha1sum "$f" | cut -c1-12)"; done) > "$tmp/m/deployed tag"
    if git cat-file -e refs/tags/deployed:agent/jca-agent.mjs 2>/dev/null; then
        printf 'agent\tjca-agent.mjs\t%s\n' "$(git show refs/tags/deployed:agent/jca-agent.mjs | sha1sum | cut -c1-12)" >> "$tmp/m/deployed tag"
    fi
fi

echo "Reading this box..." >&2
bash scripts/node-manifest.sh "${args[@]}" > "$tmp/m/here"
unreachable=0
while read -r id target <&3; do
    echo "Reading $id ($target)..." >&2
    if ! "${JCA_SSH[@]}" "$target" "bash -s -- $(printf '%q ' "${args[@]}")" < scripts/node-manifest.sh > "$tmp/m/$id"; then
        echo "$id ($target): couldn't be reached" >&2
        rm -f "$tmp/m/$id"
        unreachable=1
    fi
done 3< <(jca_nodes)

rc=0
python3 - "$tmp/m" <<'EOF' || rc=$?
import os, sys
d = sys.argv[1]
def load(name):
    m = {}
    for line in open(os.path.join(d, name)):
        cat, item, value = line.rstrip("\n").split("\t")
        m.setdefault(cat, {})[item] = value
    return m
here = load("here")
others = sorted(f for f in os.listdir(d) if f not in ("here", "deployed tag"))
order = ["gametype", "paks", "maptitles", "configs", "systemd", "agent", "engine", "running"]
bad = False

def compare(name, other, cats, partial=False):
    global bad
    print(f"\n== {name} vs this box")
    for cat in cats:
        a, b = here.get(cat, {}), other.get(cat, {})
        keys = sorted(set(b) if partial else set(a) | set(b))
        diffs = []
        for k in keys:
            if k not in a: diffs.append(f"only on {name}: {k}")
            elif k not in b: diffs.append(f"missing on {name}: {k}")
            elif a[k] != b[k]: diffs.append(f"differs: {k} (here {a[k]}, {name} {b[k]})")
        if diffs:
            bad = True
            print(f"  {cat}: {len(diffs)} difference(s)")
            for line in diffs[:15]: print("    " + line)
            if len(diffs) > 15: print(f"    ... and {len(diffs) - 15} more")
        else:
            print(f"  {cat}: same ({len(keys)})")

if os.path.exists(os.path.join(d, "deployed tag")):
    compare("deployed tag", load("deployed tag"), ["gametype", "agent"], partial=True)
for n in others:
    compare(n, load(n), order)

print("\n== running")
for name, m in [("this box", here)] + [(n, load(n)) for n in others]:
    stopped = [k for k, v in m.get("running", {}).items() if v != "active"]
    if stopped: bad = True
    print(f"  {name}: " + ("all running" if not stopped else "NOT running: " + ", ".join(f"{k} ({m['running'][k]})" for k in stopped)))
sys.exit(1 if bad else 0)
EOF

if [ $unreachable = 1 ]; then exit 2; fi
if [ $rc = 0 ]; then echo; echo "All servers match."; fi
exit $rc
