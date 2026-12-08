#!/usr/bin/env bash
# Deploy the JCA gametype from a git commit to the live server.
#
#   scripts/deploy.sh [--dry-run] [--force] [<commit>]
#
# Deploys <commit> (default HEAD) using its committed files, not the working
# tree, so what goes live is always something git can give back. Rolling back
# is just deploying an older commit: scripts/deploy.sh <previous-commit>.
#
# The `deployed` git tag marks what's live, and every deploy is appended to
# ~/warfork/jca-deploys.log. Before copying, the live files are compared with
# the `deployed` tag: if they differ (someone edited the server copy directly)
# it stops, so nothing untracked is lost. --force skips that check.
#
# It does NOT restart the server. The server recompiles the gametype on every
# map load, so the deploy takes effect at the next map change and the current
# game carries on undisturbed.
#
# Then the same files go to every other JCA game node in ~/jca-data/nodes.json
# (scripts/nodes.sh; JCA_NO_NODES=1 skips them). A node that can't be reached is
# reported and skipped; deploying the same commit again catches it up.
#
# The commit's agent (agent/jca-agent.mjs and its unit) goes to this box and every
# node too, through agent/install.sh on each: it's replaced and restarted only where
# it changed (that never touches the game). --dry-run says where it would change.
# scripts/check-nodes.sh shows whether every server runs the same things.
#
# Paks in assets/ (e.g. the flag images) are copied into the server's basewf
# directory too. They're never removed from there, even when rolling back to a
# commit without them. The server only notices a pak it hasn't seen before after
# `maplist rebuild` over rcon (or a restart); the script says when that's needed.

set -euo pipefail

DEST="${JCA_DEPLOY_DEST:-$HOME/warfork/server/basewf/progs/gametypes}"
ASSET_DEST="${JCA_ASSET_DEST:-$HOME/warfork/server/basewf}"
LOG="${JCA_DEPLOY_LOG:-$HOME/warfork/jca-deploys.log}"
TAG=deployed
PATHS=(gametypes/jca gametypes/jca.gt gametypes/jca.gtd)

dry_run=0
force=0
rev=HEAD
for arg in "$@"; do
    case "$arg" in
        --dry-run) dry_run=1 ;;
        --force) force=1 ;;
        -h|--help) sed -n '2,32p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -*) echo "unknown option: $arg" >&2; exit 2 ;;
        *) rev="$arg" ;;
    esac
done

cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
# shellcheck source=nodes.sh
. scripts/nodes.sh
commit=$(git rev-parse --verify "$rev^{commit}")
short=$(git rev-parse --short "$commit")

if [ "$rev" = HEAD ] && [ -n "$(git status --porcelain -- "${PATHS[@]}")" ]; then
    echo "warning: uncommitted changes in gametypes/ are NOT deployed (only commit $short is):" >&2
    git status --short -- "${PATHS[@]}" >&2
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# extract a commit's gametype files (and assets/, if it has any) into a directory
extract() {
    local paths=("${PATHS[@]}")
    if [ -n "$(git ls-tree --name-only "$1" -- assets)" ]; then paths+=(assets); fi
    if [ -n "$(git ls-tree --name-only "$1" -- agent/install.sh)" ]; then paths+=(agent/install.sh agent/jca-agent.mjs agent/jca-agent.service); fi
    mkdir -p "$2"
    git archive "$1" "${paths[@]}" | tar -x -C "$2"
}

# succeeds if a directory holding gametypes/{jca,jca.gt,jca.gtd} and assets/*.pk3 matches the live copy
matches_live() {
    local base="$1/gametypes" rc=0 pak
    diff -r "$base/jca" "$DEST/jca" || rc=1
    diff "$base/jca.gt" "$DEST/jca.gt" || rc=1
    diff "$base/jca.gtd" "$DEST/jca.gtd" || rc=1
    for pak in "$1"/assets/*.pk3; do
        [ -e "$pak" ] || continue
        cmp -s "$pak" "$ASSET_DEST/$(basename "$pak")" || { echo "pak differs or is missing: $(basename "$pak")"; rc=1; }
    done
    return $rc
}

if [ $force -eq 0 ]; then
    if ! git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
        echo "error: no '$TAG' tag, so the live copy can't be checked. Use --force for the first deploy." >&2
        exit 1
    fi
    extract "refs/tags/$TAG" "$tmp/live"
    if ! matches_live "$tmp/live" >"$tmp/live.diff" 2>&1; then
        echo "error: the live copy in $DEST differs from the '$TAG' tag ($(git rev-parse --short "refs/tags/$TAG")):" >&2
        cat "$tmp/live.diff" >&2
        echo "Commit those changes (or decide to drop them), then rerun with --force." >&2
        exit 1
    fi
fi

extract "$commit" "$tmp/new"

if matches_live "$tmp/new" >/dev/null 2>&1; then
    echo "Live copy already matches $short, nothing to copy."
else
    echo "Changes going live ($short):"
    new="$tmp/new/gametypes"
    { diff -rq "$new/jca" "$DEST/jca"; diff -q "$new/jca.gt" "$DEST/jca.gt"; diff -q "$new/jca.gtd" "$DEST/jca.gtd"; } 2>&1 \
        | sed -E "s|^Files $new/([^ ]+) and .*|  changed  \\1|; s|^Only in $new/?([^:]*): (.*)|  added    \\1/\\2|; s|^Only in $DEST/?([^:]*): (.*)|  removed  \\1/\\2|" || true
    for pak in "$tmp/new"/assets/*.pk3; do
        [ -e "$pak" ] || continue
        if [ ! -e "$ASSET_DEST/$(basename "$pak")" ]; then echo "  added    $(basename "$pak") (in $ASSET_DEST)"
        elif ! cmp -s "$pak" "$ASSET_DEST/$(basename "$pak")"; then echo "  changed  $(basename "$pak") (in $ASSET_DEST)"; fi
    done
fi

# the agent: agent/install.sh from the commit, on this box (deploy_agent_here) or on a node over SSH (deploy_agent_on)
agent_flag=()
[ $dry_run -eq 1 ] && agent_flag=(--dry-run)
deploy_agent_here() {
    if [ ! -f "$tmp/new/agent/install.sh" ]; then echo "  (no agent/install.sh in $short: agent not deployed)"; return 0; fi
    bash "$tmp/new/agent/install.sh" "${agent_flag[@]+"${agent_flag[@]}"}" "$tmp/new/agent" | sed 's/^/  here: /'
    return "${PIPESTATUS[0]}"
}
deploy_agent_on() { # <id> <target>
    [ -f "$tmp/new/agent/install.sh" ] || return 0
    # copied even on a dry run: ~/jca-agent/incoming is only a staging folder, install.sh compares it with what's live
    "${JCA_RSYNC[@]}" -a --delete --rsync-path="mkdir -p jca-agent/incoming && rsync" \
            "$tmp/new/agent/install.sh" "$tmp/new/agent/jca-agent.mjs" "$tmp/new/agent/jca-agent.service" "$2:jca-agent/incoming/" \
        || return 1
    "${JCA_SSH[@]}" "$2" "bash jca-agent/incoming/install.sh ${agent_flag[*]-} jca-agent/incoming" </dev/null | sed "s/^/  node $1: /"
    return "${PIPESTATUS[0]}"
}

# the same files to every other game node (same paths, relative to its user's home)
deploy_nodes() {
    local id target failed=()
    local n=(-n) rel_dest="${DEST#"$HOME"/}" rel_assets="${ASSET_DEST#"$HOME"/}"
    [ $dry_run -eq 1 ] || n=()
    while read -r id target <&3; do
        if "${JCA_RSYNC[@]}" -a --delete "${n[@]}" "$tmp/new/gametypes/jca/" "$target:$rel_dest/jca/" \
            && "${JCA_RSYNC[@]}" -a "${n[@]}" "$tmp/new/gametypes/jca.gt" "$tmp/new/gametypes/jca.gtd" "$target:$rel_dest/" \
            && { [ -z "$(ls "$tmp/new"/assets/*.pk3 2>/dev/null)" ] || "${JCA_RSYNC[@]}" -a --checksum "${n[@]}" "$tmp/new"/assets/*.pk3 "$target:$rel_assets/"; }; then
            echo "  node $id ($target): ${n:+would be }deployed"
        else
            echo "  node $id ($target): FAILED (deploy the same commit again to catch it up)" >&2
            failed+=("$id")
            continue
        fi
        if ! deploy_agent_on "$id" "$target"; then
            echo "  node $id ($target): agent FAILED (deploy the same commit again to catch it up)" >&2
            failed+=("$id")
        fi
    done 3< <(jca_nodes)
    [ ${#failed[@]} -eq 0 ]
}

if [ $dry_run -eq 1 ]; then
    deploy_agent_here || true
    deploy_nodes || true
    echo "(dry run: nothing copied, tag not moved)"
    exit 0
fi

rsync -a --delete "$tmp/new/gametypes/jca/" "$DEST/jca/"
cp "$tmp/new/gametypes/jca.gt" "$tmp/new/gametypes/jca.gtd" "$DEST/"
new_paks=()
for pak in "$tmp/new"/assets/*.pk3; do
    [ -e "$pak" ] || continue
    name=$(basename "$pak")
    if cmp -s "$pak" "$ASSET_DEST/$name"; then continue; fi
    [ -e "$ASSET_DEST/$name" ] || new_paks+=("$name")
    cp "$pak" "$ASSET_DEST/$name.tmp" && mv "$ASSET_DEST/$name.tmp" "$ASSET_DEST/$name"
done
matches_live "$tmp/new" >/dev/null

git tag -f "$TAG" "$commit" >/dev/null
echo "$(date '+%Y-%m-%d %H:%M:%S') $short $(git log -1 --format=%s "$commit")" >>"$LOG"
nodes_ok=1
deploy_agent_here || nodes_ok=0
deploy_nodes || nodes_ok=0
echo "Deployed $short. It takes effect at the next map change (no restart needed)."
[ $nodes_ok = 1 ] || echo "WARNING: some servers didn't get all of it (above): deploy $short again once they're reachable." >&2
if [ ${#new_paks[@]} -gt 0 ]; then
    echo "New pak(s) ${new_paks[*]}: they load at the next restart (or 'maplist rebuild' over rcon, which once hung the live server with new paks on disk: see docs/server.md#maps)."
fi
