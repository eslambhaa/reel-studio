#!/bin/sh
# Fails if tracked files hold credentials or the owner's personal endpoints.
set -eu
cd "${1:-$(dirname "$0")/..}"
pattern='EAA[A-Za-z0-9]{40,}|IGAA[A-Za-z0-9]{40,}|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|AIza[A-Za-z0-9_-]{35}|sk-[A-Za-z0-9_-]{30,}|-----BEGIN [A-Z ]*PRIVATE KEY-----|files\.eslambahaa\.com|[a-z0-9-]+\.eslam-[a-z0-9]+\.workers\.dev'
status=0
hits=$(git grep -lIE -e "$pattern" -- . ':!scripts/check-private-data.sh') || status=$?
[ "$status" -le 1 ] || { echo "check failed to run"; exit 2; }
if [ -n "$hits" ]; then echo "Private data found in:"; echo "$hits"; exit 1; fi
echo "No private data found"
