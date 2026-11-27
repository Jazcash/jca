#!/usr/bin/env bash
# Deploy the live server's config files from a git commit.
#
#   scripts/deploy-config.sh [--dry-run] [--force] [<commit>]
#
# Copies the commit's server/ folder (never the working tree, so commit first)
# to where the server reads it:
#   server/install/...  ->  ~/warfork/server/...               (server.cfg)
#   server/home/...     ->  ~/.local/share/warfork-2.1/...     (jca.cfg, map titles)
#   server/systemd/...  ->  /etc/systemd/system/...            (unit + drop-ins, via sudo)
# Files ending in .example are templates and aren't copied. A file removed
# from server/ since the last config deploy is removed from the server too.
#
# Secrets (rcon_password, password) are never in git: they're in
# ~/warfork/server/basewf/server-secrets.cfg, which server.cfg execs. This
# script refuses a commit whose server/ sets either, and refuses to deploy
# when the secrets file is missing on the server.
#
# The `deployed-config` git tag marks what's live, and every deploy is appended
# to ~/warfork/jca-deploys.log. Before copying, the live files are compared with
# the tag: if they differ (someone edited the server copy directly) it stops,
# so nothing untracked is lost. --force skips that check.
#
# It does NOT restart the server or change the map. It runs
# `systemctl daemon-reload` when a systemd file changed (that doesn't restart
# anything) and says what each change needs before it takes effect.

set -euo pipefail

INSTALL="${JCA_CFG_INSTALL:-$HOME/warfork/server}"
HOMEDIR="${JCA_CFG_HOME:-$HOME/.local/share/warfork-2.1}"
SYSTEMD="${JCA_CFG_SYSTEMD:-/etc/systemd/system}"
SUDO="${JCA_CFG_SUDO-sudo}"   # set JCA_CFG_SUDO= (empty) to test against a writable SYSTEMD dir
LOG="${JCA_DEPLOY_LOG:-$HOME/warfork/jca-deploys.log}"
SECRETS="$INSTALL/basewf/server-secrets.cfg"
TAG=deployed-config

dry_run=0
force=0
rev=HEAD
for arg in "$@"; do
    case "$arg" in
        --dry-run) dry_run=1 ;;
        --force) force=1 ;;
        -h|--help) sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -*) echo "unknown option: $arg" >&2; exit 2 ;;
        *) rev="$arg" ;;
    esac
done

cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
commit=$(git rev-parse --verify "$rev^{commit}")
short=$(git rev-parse --short "$commit")

if [ "$rev" = HEAD ] && [ -n "$(git status --porcelain -- server)" ]; then
    echo "warning: uncommitted changes in server/ are NOT deployed (only commit $short is):" >&2
    git status --short -- server >&2
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# repo path (server/...) -> live path
live_path() {
    case "$1" in
        server/install/*) echo "$INSTALL/${1#server/install/}" ;;
        server/home/*) echo "$HOMEDIR/${1#server/home/}" ;;
        server/systemd/*) echo "$SYSTEMD/${1#server/systemd/}" ;;
        *) echo "error: don't know where $1 goes" >&2; return 1 ;;
    esac
}

# list a commit's deployable files under server/
files_of() {
    git ls-tree -r --name-only "$1" -- server | grep -v '\.example$' || true
}

# extract a commit's server/ into a directory
extract() {
    mkdir -p "$2"
    if [ -n "$(files_of "$1")" ]; then git archive "$1" server | tar -x -C "$2"; fi
}

if [ -z "$(files_of "$commit")" ]; then
    echo "error: commit $short has no server/ files" >&2
    exit 1
fi

extract "$commit" "$tmp/new"

# never deploy (or encourage committing) secrets
if files_of "$commit" | (cd "$tmp/new" && xargs grep -lnEi '^[[:space:]]*(set[a-z]*[[:space:]]+)?(rcon_password|password)[[:space:]]' 2>/dev/null); then
    echo "error: the file(s) above set rcon_password/password in git. Secrets belong in $SECRETS only." >&2
    exit 1
fi
if grep -q 'exec server-secrets' "$tmp/new/server/install/basewf/server.cfg" 2>/dev/null && [ ! -s "$SECRETS" ]; then
    echo "error: server.cfg execs server-secrets.cfg but $SECRETS is missing or empty." >&2
    echo "Create it from server/install/basewf/server-secrets.cfg.example (mode 600) first." >&2
    exit 1
fi

# diff two files with any secret values blanked, so they never reach the terminal
safe_diff() {
    diff "$1" "$2" | sed -E 's/((rcon_password|password|steamauth|token|secret|key)[[:space:]]+).*/\1<redacted>/I; s/^/      /' || true
}

# succeeds if the live copy of every file in a commit matches the extracted copy in a directory
matches_live() {
    local rc=0 f dst
    while IFS= read -r f; do
        dst=$(live_path "$f")
        if [ ! -e "$dst" ]; then echo "missing on server: $dst"; rc=1
        elif ! cmp -s "$2/$f" "$dst"; then echo "differs: $dst"; safe_diff "$2/$f" "$dst"; rc=1; fi
    done < <(files_of "$1")
    return $rc
}

old_files=""
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
    old_files=$(files_of "refs/tags/$TAG")
fi
if [ $force -eq 0 ]; then
    if [ -z "$old_files" ]; then
        echo "error: no '$TAG' tag, so the live copy can't be checked. Use --force for the first deploy." >&2
        exit 1
    fi
    extract "refs/tags/$TAG" "$tmp/live"
    if ! matches_live "refs/tags/$TAG" "$tmp/live" >"$tmp/live.diff" 2>&1; then
        echo "error: the live config differs from the '$TAG' tag ($(git rev-parse --short "refs/tags/$TAG")):" >&2
        cat "$tmp/live.diff" >&2
        echo "Commit those changes into server/ (or decide to drop them), then rerun with --force." >&2
        exit 1
    fi
fi

# work out what changes
changed=()   # repo paths to copy
removed=()   # repo paths whose live copy goes
while IFS= read -r f; do
    dst=$(live_path "$f")
    if [ ! -e "$dst" ]; then echo "  added    $dst"; changed+=("$f")
    elif ! cmp -s "$tmp/new/$f" "$dst"; then
        echo "  changed  $dst"; safe_diff "$dst" "$tmp/new/$f"
        changed+=("$f")
    fi
done < <(files_of "$commit")
new_files=$(files_of "$commit")
while IFS= read -r f; do
    [ -n "$f" ] || continue
    if ! grep -qxF "$f" <<<"$new_files" && [ -e "$(live_path "$f")" ]; then
        echo "  removed  $(live_path "$f")"; removed+=("$f")
    fi
done <<<"$old_files"

if [ ${#changed[@]} -eq 0 ] && [ ${#removed[@]} -eq 0 ]; then
    echo "Live config already matches $short, nothing to copy."
fi

if [ $dry_run -eq 1 ]; then
    echo "(dry run: nothing copied, tag not moved)"
    exit 0
fi

systemd_changed=0
needs=()
note() { local n; for n in "${needs[@]}"; do [ "$n" = "$1" ] && return; done; needs+=("$1"); }
for f in "${changed[@]}" "${removed[@]}"; do
    case "$f" in
        server/systemd/*) systemd_changed=1; note "systemd unit/drop-in: takes effect at the next restart (daemon-reload done)" ;;
        server/install/basewf/server.cfg) note "server.cfg: runs only at startup, so it takes effect at the next restart; most cvars can be set now with scripts/rcon.py <cvar> <value>" ;;
        */gametypes/*.cfg) note "gametype config: takes effect at the next map load" ;;
        */maps/*.txt) note "map titles: at the next restart, or 'scripts/rcon.py maplist rebuild' (it once hung the live server with new paks on disk, see docs/server.md#maps)" ;;
        *) note "$f: check when the server reads it" ;;
    esac
done

for f in "${changed[@]}"; do
    dst=$(live_path "$f")
    case "$f" in
        server/systemd/*)
            $SUDO install -D -m 644 "$tmp/new/$f" "$dst" ;;
        *)
            mode=644
            [ -e "$dst" ] && mode=$(stat -c %a "$dst")
            mkdir -p "$(dirname "$dst")"
            install -m "$mode" "$tmp/new/$f" "$dst.tmp" && mv "$dst.tmp" "$dst" ;;
    esac
done
for f in "${removed[@]}"; do
    case "$f" in
        server/systemd/*) $SUDO rm -f "$(live_path "$f")" ;;
        *) rm -f "$(live_path "$f")" ;;
    esac
done
matches_live "$commit" "$tmp/new" >/dev/null
if [ $systemd_changed -eq 1 ] && [ -n "$SUDO" ]; then $SUDO systemctl daemon-reload; fi

git tag -f "$TAG" "$commit" >/dev/null
echo "$(date '+%Y-%m-%d %H:%M:%S') config $short $(git log -1 --format=%s "$commit")" >>"$LOG"
echo "Deployed config $short."
for n in "${needs[@]}"; do echo "  $n"; done
if [ ${#needs[@]} -gt 0 ] && printf '%s\n' "${needs[@]}" | grep -q restart; then
    if scripts/rcon.py who >/dev/null 2>&1; then
        echo "The server is empty or only Jazcash is on: a restart (sudo systemctl restart warfork) is OK now. This script never restarts."
    else
        echo "Other people are on the server (scripts/rcon.py who): don't restart until it exits 0, or Jazcash says so."
    fi
fi
