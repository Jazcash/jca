# Sourced by the deploy scripts: the other JCA game nodes this box (the hub) deploys to.
#
# ~/jca-data/nodes.json (not in git; jazcash-server scripts/setup-game-node.sh adds each node it sets up):
#   [{ "id": "nbg", "ssh": "jaz@62.83.178.14" }]
# The hub's own game server isn't in it: the scripts deploy here first, then to each of these over SSH (BatchMode,
# the hub's key). Paths on a node are the same as here, relative to its user's home (users differ per box).
# JCA_NODES_JSON overrides the file; JCA_NO_NODES=1 deploys here only.

JCA_NODES_JSON="${JCA_NODES_JSON:-$HOME/jca-data/nodes.json}"

# prints "<id> <user@host>" per node
jca_nodes() {
    [ "${JCA_NO_NODES:-0}" = 1 ] && return 0
    [ -f "$JCA_NODES_JSON" ] || return 0
    python3 - "$JCA_NODES_JSON" <<'EOF'
import json, re, sys
for n in json.load(open(sys.argv[1])):
    if re.fullmatch(r"[a-z][a-z0-9]{0,15}", str(n.get("id", ""))) and re.fullmatch(r"[\w.-]+@[\w.:-]+", str(n.get("ssh", ""))):
        print(n["id"], n["ssh"])
    else:
        print(f"nodes.json: skipping {n!r}", file=sys.stderr)
EOF
}

JCA_SSH=(ssh -o BatchMode=yes -o ConnectTimeout=10)
JCA_RSYNC=(rsync -e "ssh -o BatchMode=yes -o ConnectTimeout=10")
