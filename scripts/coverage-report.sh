#!/bin/bash
# Prints line coverage of Sources/ as a Markdown table, from the JSON that
# `swift test --enable-code-coverage` writes. Exits 1 if total coverage is
# below the minimum, or if any file is below the per-file minimum.
#
# Left out of the report:
# - Sources/main.swift: the app's entry point (NSApplication.run), which can't run
#   inside the test process; everything it calls is in other files.
# - Sources/AppConstants.swift: constants read from the app bundle's Info.plist, with
#   no logic; its fallback branches depend on how the binary is packaged.
#
# Usage: scripts/coverage-report.sh [total-minimum-percent] [per-file-minimum-percent]
#   make coverage                              # local run
#   COVERAGE_MIN=85 FILE_COVERAGE_MIN=75 make coverage
#
# With COVERAGE_BADGE_SVG=<file>, also draws the total as a badge
# (scripts/coverage-badge.sh), which CI publishes for the README.
set -euo pipefail

MINIMUM="${1:-0}"
FILE_MINIMUM="${2:-0}"
CODECOV_JSON="$(swift test --show-codecov-path)"

if [ ! -f "$CODECOV_JSON" ]; then
    echo "No coverage data at $CODECOV_JSON: run 'swift test --enable-code-coverage' first" >&2
    exit 2
fi

# Prints the report, then a last line "PASS" or "FAIL" for the exit status
REPORT=$(jq -r --arg root "$PWD/" --argjson min "$MINIMUM" --argjson fileMin "$FILE_MINIMUM" '
  def percent: if .count > 0 then .covered * 100 / .count else 100 end;
  def pct: (. * 10 | round) / 10 | tostring + "%";
  [ .data[0].files[]
    | select(.filename | contains("/Sources/"))
    | select(.filename | contains("/.build/") | not)
    | select(.filename | (endswith("/Sources/main.swift") or endswith("/Sources/AppConstants.swift")) | not)
    | { file: (.filename | ltrimstr($root)),
        covered: .summary.lines.covered,
        count: .summary.lines.count } ] as $files
  | ($files | map(.covered) | add) as $covered
  | ($files | map(.count) | add) as $count
  | ({covered: $covered, count: $count} | percent) as $total
  | [ $files[] | select(percent < $fileMin) ] as $low
  | "### Code coverage: \($total | pct) (\($covered)/\($count) lines)",
    "_Not counted: Sources/main.swift (entry point), Sources/AppConstants.swift (bundle constants)._",
    (if $min > 0 or $fileMin > 0 then "Minimum: \($min)% in total, \($fileMin)% per file" else empty end),
    "",
    "| File | Coverage | Lines |",
    "|------|---------:|------:|",
    ( $files | sort_by(percent) | .[]
      | "| `\(.file)` | \(percent | pct) | \(.covered)/\(.count) |" ),
    "",
    (if $total < $min then "**Total coverage \($total | pct) is below the minimum of \($min)%**" else empty end),
    ( $low[] | "**`\(.file)` is at \(percent | pct), below the per-file minimum of \($fileMin)%**" ),
    (if $total >= $min and ($low | length) == 0 then "PASS" else "FAIL" end)
' "$CODECOV_JSON")

echo "$REPORT" | sed '$d'

if [ -n "${COVERAGE_BADGE_SVG:-}" ]; then
    TOTAL=$(echo "$REPORT" | sed -n 's/^### Code coverage: \([0-9.]*\)%.*/\1/p')
    "$(dirname "$0")/coverage-badge.sh" "$COVERAGE_BADGE_SVG" "$TOTAL" >&2
fi
[ "$(echo "$REPORT" | tail -n 1)" = "PASS" ]
