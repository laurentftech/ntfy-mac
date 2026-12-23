#!/bin/bash
# SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
# SPDX-License-Identifier: MIT
#
# Writes a coverage badge as a self-contained SVG.
#
#   scripts/coverage-badge.sh <output.svg> <percent>
#
# Drawn here rather than fetched from a badge service: CI pushes the file to the
# gh-pages branch with the token GitHub already gives the workflow, so nothing
# outside this repository is involved. Same look as pi-outpost's badge.
set -euo pipefail
export LC_ALL=C  # decimal point, whatever the caller's locale

OUTPUT="${1:?usage: coverage-badge.sh <output.svg> <percent>}"
PERCENT="${2:?usage: coverage-badge.sh <output.svg> <percent>}"

VALUE="$(printf '%.1f%%' "$PERCENT")"
LABEL="coverage"

# Green when comfortable, amber when it needs attention, red when it does not hold
if awk -v p="$PERCENT" 'BEGIN { exit !(p >= 90) }'; then
    FILL="#3fb950"
elif awk -v p="$PERCENT" 'BEGIN { exit !(p >= 75) }'; then
    FILL="#d29922"
else
    FILL="#f85149"
fi

# Character widths approximated at 6.3px for 11px Verdana-like fonts
width() { awk -v n="${#1}" 'BEGIN { printf "%d", n * 6.3 + 0.5 + 10 }'; }
LABEL_WIDTH="$(width "$LABEL")"
VALUE_WIDTH="$(width "$VALUE")"
TOTAL=$((LABEL_WIDTH + VALUE_WIDTH))
LABEL_X="$(awk -v w="$LABEL_WIDTH" 'BEGIN { print w / 2 }')"
VALUE_X="$(awk -v l="$LABEL_WIDTH" -v w="$VALUE_WIDTH" 'BEGIN { print l + w / 2 }')"

mkdir -p "$(dirname "$OUTPUT")"
cat > "$OUTPUT" <<SVG
<svg xmlns="http://www.w3.org/2000/svg" width="$TOTAL" height="20" role="img" aria-label="$LABEL: $VALUE">
  <title>$LABEL: $VALUE</title>
  <linearGradient id="s" x2="0" y2="100%">
    <stop offset="0" stop-color="#bbb" stop-opacity=".1"/>
    <stop offset="1" stop-opacity=".1"/>
  </linearGradient>
  <clipPath id="r"><rect width="$TOTAL" height="20" rx="3" fill="#fff"/></clipPath>
  <g clip-path="url(#r)">
    <rect width="$LABEL_WIDTH" height="20" fill="#555"/>
    <rect x="$LABEL_WIDTH" width="$VALUE_WIDTH" height="20" fill="$FILL"/>
    <rect width="$TOTAL" height="20" fill="url(#s)"/>
  </g>
  <g fill="#fff" text-anchor="middle" font-family="Verdana,Geneva,DejaVu Sans,sans-serif" font-size="11">
    <text x="$LABEL_X" y="15" fill="#010101" fill-opacity=".3">$LABEL</text>
    <text x="$LABEL_X" y="14">$LABEL</text>
    <text x="$VALUE_X" y="15" fill="#010101" fill-opacity=".3">$VALUE</text>
    <text x="$VALUE_X" y="14">$VALUE</text>
  </g>
</svg>
SVG
echo "$OUTPUT: $VALUE line coverage"
