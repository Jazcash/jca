#!/bin/bash
# End-to-end test of jca-agent.mjs against mockhub.mjs (a stand-in for the site's agent API). Linux (inodes matter):
#   bash agent/test/run.sh "$PWD/agent/jca-agent.mjs"   (~50s, writes agent/test/work/, exit 0 = all passed)
set -u
AGENT="$1"
T=$(cd "$(dirname "$0")" && pwd)/work
rm -rf "$T"; mkdir -p "$T/game/stats" "$T/game/demos/server" "$T/hub/ratings"
PORT=47811
node "$(dirname "$0")/mockhub.mjs" "$T" $PORT & HUBPID=$!
export JCA_HUB=http://127.0.0.1:$PORT JCA_TOKEN=testtoken-0123456789abcdef JCA_WRITE_DIR="$T/game" JCA_AGENT_STATE="$T/state.json"
start_agent() { node "$AGENT" >>"$T/agent.log" 2>&1 & AGENTPID=$!; }
fail=0
check() { if [ "$1" = "$2" ]; then echo "ok   $3"; else echo "FAIL $3 ($1 vs $2)"; fail=1; fi; }
sum() { [ -f "$1" ] && md5sum < "$1" | cut -c1-32 || echo none; }

for i in $(seq 1 50); do echo "{\"type\":\"round\",\"n\":$i}" >> "$T/game/stats/jca-events.jsonl"; done
printf 'partial line no newline' > "$T/game/wfconsole.log"
echo '{"live":1}' > "$T/game/stats/jca-live.json"
echo "1 2 3" > "$T/hub/ratings/jca-hub.txt"
head -c 300000 /dev/urandom > "$T/game/demos/server/2026-12-08_10-00_jca_wfca1_auto1.wfdz22"
touch -d '2 minutes ago' "$T/game/demos/server/2026-12-08_10-00_jca_wfca1_auto1.wfdz22"
sleep 0.5; start_agent; sleep 13

check "$(sum "$T/hub/stats/jca-events.jsonl")" "$(sum "$T/game/stats/jca-events.jsonl")" "events copied"
check "$(cat "$T/hub/wfconsole.log" 2>/dev/null | wc -c)" 0 "partial console line held back"
check "$(sum "$T/hub/stats/jca-live.json")" "$(sum "$T/game/stats/jca-live.json")" "live.json sent"
check "$(sum "$T/game/ratings/jca-hub.txt")" "$(sum "$T/hub/ratings/jca-hub.txt")" "hub ratings pulled"
check "$(sum "$T/hub/demos/server/2026-12-08_10-00_jca_wfca1_auto1.wfdz22")" "$(sum "$T/game/demos/server/2026-12-08_10-00_jca_wfca1_auto1.wfdz22")" "demo streamed"

# finish the console line; restart the agent mid-stream
echo ' now done' >> "$T/game/wfconsole.log"
kill $AGENTPID; for i in $(seq 51 80); do echo "{\"n\":$i}" >> "$T/game/stats/jca-events.jsonl"; done
start_agent; sleep 4
check "$(sum "$T/hub/stats/jca-events.jsonl")" "$(sum "$T/game/stats/jca-events.jsonl")" "events after agent restart"
check "$(sum "$T/hub/wfconsole.log")" "$(sum "$T/game/wfconsole.log")" "console line completed"

# lost response: the hub already has the agent's next line (it got the POST, the answer never came back)
kill $AGENTPID; echo '{"n":81}' >> "$T/game/stats/jca-events.jsonl"; echo '{"n":81}' >> "$T/hub/stats/jca-events.jsonl"
start_agent; sleep 3; echo '{"n":82}' >> "$T/game/stats/jca-events.jsonl"; sleep 3
check "$(sum "$T/hub/stats/jca-events.jsonl")" "$(sum "$T/game/stats/jca-events.jsonl")" "in step after a lost response"
check "$(grep -c '"n":5}' "$T/hub/stats/jca-events.jsonl")" 1 "nothing resent"
# hub ahead of the file by more than it could have sent: never resend, carry on from the file's end
kill $AGENTPID; echo '{"n":"elsewhere-1"}' >> "$T/hub/stats/jca-events.jsonl"; echo '{"n":"elsewhere-2"}' >> "$T/hub/stats/jca-events.jsonl"
echo '{"n":83}' >> "$T/game/stats/jca-events.jsonl"; start_agent; sleep 3; echo '{"n":84}' >> "$T/game/stats/jca-events.jsonl"; sleep 3
check "$(tail -n1 "$T/hub/stats/jca-events.jsonl")" '{"n":84}' "carries on after the hub got ahead"
check "$(grep -c '"n":5}' "$T/hub/stats/jca-events.jsonl")" 1 "still nothing resent"

# console log replaced (deleted and recreated): new file appended after the hub's copy
mv "$T/game/wfconsole.log" "$T/game/wfconsole.old"; echo 'fresh log' > "$T/game/wfconsole.log"; sleep 4
check "$(tail -n1 "$T/hub/wfconsole.log")" 'fresh log' "replaced log appended"
check "$(head -c 23 "$T/hub/wfconsole.log")" 'partial line no newline' "old console kept"

# hub announce changes reach the game
echo "7 1 765 gold" > "$T/hub/stats/jca-announce.txt"; sleep 7
check "$(cat "$T/game/stats/jca-announce.txt" 2>/dev/null)" "7 1 765 gold" "announce pulled"

# hub down: agent keeps going, catches up
kill $HUBPID; wait $HUBPID 2>/dev/null
for i in $(seq 85 90); do echo "{\"n\":$i}" >> "$T/game/stats/jca-events.jsonl"; done
sleep 4; node "$(dirname "$0")/mockhub.mjs" "$T" $PORT & HUBPID=$!; sleep 5
check "$(tail -n1 "$T/hub/stats/jca-events.jsonl")" '{"n":90}' "caught up after hub outage"
check "$(grep -c '"n":8[5-9]' "$T/hub/stats/jca-events.jsonl")" 5 "no duplicates after outage"

kill $AGENTPID $HUBPID 2>/dev/null
echo "--- agent log"; cat "$T/agent.log"
exit $fail
