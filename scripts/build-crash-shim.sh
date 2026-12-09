#!/usr/bin/env bash
# Builds server/install/jca-crash/jca-crash.so from jca-crash.c (see the comment at its top). Commit both.
set -euo pipefail
cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)/server/install/jca-crash"
gcc -O2 -g -fPIC -shared -Wall -Wextra -o jca-crash.so jca-crash.c -ldl
echo "built $(pwd)/jca-crash.so"
