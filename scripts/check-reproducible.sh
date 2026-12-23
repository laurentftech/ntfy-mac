#!/bin/bash
# SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
# SPDX-License-Identifier: MIT
#
# Builds the release archive twice from scratch and fails if the two differ.
#
#   scripts/check-reproducible.sh
#
# Both builds use the same path, as the binary records it. To reproduce a published
# archive, the path, macOS and Xcode must also be those of the release workflow.
set -euo pipefail
cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(git log -1 --format=%ct)}"
export SOURCE_DATE_EPOCH

mkdir "$WORK/src"
git ls-files -z --cached --others --exclude-standard | xargs -0 tar -cf - | tar -xf - -C "$WORK/src"

for run in 1 2; do
    (cd "$WORK/src" && UNIVERSAL=1 WITHOUT_SOUNDS=1 ./build-app.sh > "$WORK/build-$run.log" 2>&1) || {
        tail -30 "$WORK/build-$run.log" >&2
        exit 1
    }
    scripts/package-release.sh "$WORK/src/.build/release/ntfy-macos.app" "$WORK/$run.tar.gz"
    mv "$WORK/src/.build" "$WORK/build-$run"
    shasum -a 256 "$WORK/$run.tar.gz"
done

if cmp -s "$WORK/1.tar.gz" "$WORK/2.tar.gz"; then
    echo "Reproducible: both archives are identical"
else
    echo "Not reproducible: the archives differ" >&2
    exit 1
fi
