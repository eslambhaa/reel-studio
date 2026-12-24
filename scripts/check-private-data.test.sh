#!/bin/sh
# Proves the check passes on clean files and catches a planted fake token.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
git -C "$tmp" init -q
echo "clean" > "$tmp/a.txt"; git -C "$tmp" add .
"$here/check-private-data.sh" "$tmp" > /dev/null
printf 'EAA%s\n' "$(printf 'x%.0s' $(seq 1 50))" > "$tmp/b.txt"; git -C "$tmp" add .
if "$here/check-private-data.sh" "$tmp" > /dev/null; then echo "FAIL: missed a token"; exit 1; fi
echo "ok"
