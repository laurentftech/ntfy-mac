#!/bin/bash
# SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
# SPDX-License-Identifier: MIT
#
# Fails if a commit of <head> that isn't in <base> has no Signed-off-by trailer.
# Merge commits are exempt.
#
#   scripts/check-dco.sh <base> <head>
set -euo pipefail

BASE="${1:?Usage: check-dco.sh <base> <head>}"
HEAD="${2:?Usage: check-dco.sh <base> <head>}"

commits="$(git rev-list --no-merges "$BASE..$HEAD")"
status=0
for commit in $commits; do
    if ! git log -1 --format='%(trailers:key=Signed-off-by,valueonly)' "$commit" | grep -qE '.+ <[^<>@ ]+@[^<>@ ]+>'; then
        echo "Not signed off: $(git log -1 --format='%h %s' "$commit")" >&2
        status=1
    fi
done
if [ "$status" -ne 0 ]; then
    echo "Sign off with: git rebase --signoff $BASE" >&2
fi
exit "$status"
