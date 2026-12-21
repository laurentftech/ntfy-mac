#!/bin/bash
# Prints line coverage of Sources/ as a Markdown table, from the JSON that
# `swift test --enable-code-coverage` writes. Exits 1 if total coverage is
# below the optional minimum percentage.
#
# Usage: scripts/coverage-report.sh [minimum-percent]
#   make coverage            # local run
#   COVERAGE_MIN=40 make coverage
set -euo pipefail

MINIMUM="${1:-0}"
CODECOV_JSON="$(swift test --show-codecov-path)"

if [ ! -f "$CODECOV_JSON" ]; then
    echo "No coverage data at $CODECOV_JSON: run 'swift test --enable-code-coverage' first" >&2
    exit 2
fi

jq -r --arg root "$PWD/" --argjson min "$MINIMUM" '
  [ .data[0].files[]
    | select(.filename | contains("/Sources/"))
    | select(.filename | contains("/.build/") | not)
    | { file: (.filename | ltrimstr($root)),
        covered: .summary.lines.covered,
        count: .summary.lines.count } ] as $files
  | ($files | map(.covered) | add) as $covered
  | ($files | map(.count) | add) as $count
  | (if $count > 0 then $covered * 100 / $count else 0 end) as $total
  | def pct: (. * 10 | round) / 10 | tostring + "%";
    "### Code coverage: \($total | pct) (\($covered)/\($count) lines)",
    (if $min > 0 then "Minimum: \($min)%" else empty end),
    "",
    "| File | Coverage | Lines |",
    "|------|---------:|------:|",
    ( $files
      | sort_by(if .count > 0 then .covered / .count else 1 end)
      | .[]
      | "| `\(.file)` | \((if .count > 0 then .covered * 100 / .count else 100 end) | pct) | \(.covered)/\(.count) |" ),
    "",
    (if $total < $min then "**Coverage \($total | pct) is below the minimum of \($min)%**" else empty end)
' "$CODECOV_JSON"

TOTAL_OK=$(jq --arg root "$PWD/" --argjson min "$MINIMUM" '
  [ .data[0].files[]
    | select(.filename | contains("/Sources/"))
    | select(.filename | contains("/.build/") | not)
    | .summary.lines ] as $l
  | (($l | map(.covered) | add) * 100 / ($l | map(.count) | add)) >= $min
' "$CODECOV_JSON")

[ "$TOTAL_OK" = "true" ]
