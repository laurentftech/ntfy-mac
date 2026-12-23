#!/bin/bash
# SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
# SPDX-License-Identifier: MIT
#
# Packs the built app bundle into a tar.gz that depends only on the bundle's contents:
# sorted entries, fixed owner, permissions and times, no macOS metadata.
#
#   scripts/package-release.sh <app-bundle> <output.tar.gz>
#
# The archive must hold only the .app: Homebrew enters a single top-level directory
# by itself, and the formula relies on it. The license is inside the bundle.
set -euo pipefail

APP="${1:?Usage: package-release.sh <app-bundle> <output.tar.gz>}"
OUTPUT="${2:?Usage: package-release.sh <app-bundle> <output.tar.gz>}"
# Date of the commit, unless the caller sets another
EPOCH="${SOURCE_DATE_EPOCH:-$(git log -1 --format=%ct)}"

if [ -n "$(find "$APP" -name '*.aiff')" ]; then
    echo "The bundle contains macOS system sounds: build it with WITHOUT_SOUNDS=1" >&2
    exit 1
fi

STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
NAME="$(basename "$APP")"
cp -R "$APP" "$STAGING/$NAME"
chmod -R u=rwX,go=rX "$STAGING/$NAME"
TZ=UTC find "$STAGING/$NAME" -exec touch -h -t "$(date -u -r "$EPOCH" +%Y%m%d%H%M.%S)" {} +

(cd "$STAGING" && find "$NAME" | LC_ALL=C sort) > "$STAGING/files"
COPYFILE_DISABLE=1 tar -C "$STAGING" --format ustar --no-recursion --no-xattrs --no-mac-metadata \
    --uid 0 --gid 0 --uname root --gname wheel -cf - -T "$STAGING/files" | gzip -9n > "$OUTPUT"
