#!/bin/bash
# SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
# SPDX-License-Identifier: MIT
#
# Fails if a tracked Swift file or shell script lacks the SPDX copyright and license lines.
set -euo pipefail
cd "$(dirname "$0")/.."

status=0
while IFS= read -r file; do
    for tag in SPDX-FileCopyrightText SPDX-License-Identifier; do
        if ! head -5 "$file" | grep -q "$tag"; then
            echo "$file: no $tag line" >&2
            status=1
        fi
    done
done < <(git ls-files --cached --others --exclude-standard '*.swift' '*.sh')
exit $status
