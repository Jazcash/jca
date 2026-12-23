#!/bin/sh
# Starts the game server for warfork.service: our build of it (wf_server.x86_64 next to this script), or the stock one if a
# Warfork update changed the stock one since ours was built.
#
# Ours is Warfork 2.15 (commit 82128e31) with one addition: the bot, which has no Steam account, may log in with a secret key from an allowed
# address (sv_botauth_key and sv_botauth_ips in server-secrets.cfg). Source, patch and build script: the warfork-bot repo on Jazcash's
# PC, server/jca/. On the stock server everything works except that the bot can't get in. To force stock: remove wf_server.x86_64 here.
STOCK_SHA=7a01256599027b56b710c8c486dedcf953be92ae65a3bd1fc9730d0422a06488
W="$HOME/warfork"; [ -n "$JCA_WARFORK" ] && W="$JCA_WARFORK"
OURS="$(dirname "$0")/wf_server.x86_64"; BIN="$W/server/wf_server.x86_64"
[ -f "$OURS" ] && [ ! -x "$OURS" ] && chmod +x "$OURS"      # deploy-config.sh installs new files without the x bit
if [ -x "$OURS" ] && [ "$(sha256sum < "$BIN" | cut -d' ' -f1)" = "$STOCK_SHA" ]; then BIN="$OURS"; echo "jca-server: our build"
else echo "jca-server: STOCK build (Warfork was updated, or ours is missing): the bot can't join"; fi
# jca-crash.so: backtrace + core on a crash (docs/server.md "Crash logging"); only for the game server itself
exec /usr/bin/env LD_PRELOAD="$W/server/jca-crash/jca-crash.so" JCA_CRASH_DIR="$W/crash" "$BIN" "$@"
