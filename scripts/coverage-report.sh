#!/bin/bash
# SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
# SPDX-License-Identifier: MIT
#
# Prints coverage of Sources/ as Markdown tables, from the JSON that
# `swift test --enable-code-coverage` writes (llvm-cov export), for three measures:
# - lines;
# - branches: llvm-cov's regions. The Swift compiler emits no branch regions
#   (llvm-cov's own branch count is always 0 for Swift), but it gives each arm of
#   an if/else, guard, switch case, ternary, && and || a region of its own, so an
#   arm no test takes shows as an uncovered region;
# - functions, closures included.
# Exits 1 if a total is below its minimum, or if any file is below the per-file
# minimum for a measure it has something to count in.
#
# Left out of the report:
# - Sources/main.swift: the app's entry point (NSApplication.run), which can't run
#   inside the test process; everything it calls is in other files.
# - Sources/AppConstants.swift: constants read from the app bundle's Info.plist, with
#   no logic; its fallback branches depend on how the binary is packaged.
# - Sources/SystemNotificationCenter.swift: one-line forwards to UNUserNotificationCenter,
#   which only works inside an app bundle, so not in the test process; tests use a fake
#   NotificationCenterClient instead.
#
# Usage: scripts/coverage-report.sh [lines-min] [per-file-min] [branches-min] [functions-min]
#   (all percentages; per-file-min applies to every measure; unset means 0)
#   make coverage                              # local run
#   COVERAGE_MIN=90 FILE_COVERAGE_MIN=80 BRANCH_COVERAGE_MIN=85 FUNCTION_COVERAGE_MIN=85 make coverage
#
# CODECOV_JSON=<file> reads that export instead of asking SwiftPM where it is.
# With COVERAGE_BADGE_SVG=<file>, also draws total line coverage as a badge
# (scripts/coverage-badge.sh), which CI publishes for the README.
set -euo pipefail

LINES_MINIMUM="${1:-0}"
FILE_MINIMUM="${2:-0}"
BRANCHES_MINIMUM="${3:-0}"
FUNCTIONS_MINIMUM="${4:-0}"
CODECOV_JSON="${CODECOV_JSON:-$(swift test --show-codecov-path)}"

if [ ! -f "$CODECOV_JSON" ]; then
    echo "No coverage data at $CODECOV_JSON: run 'swift test --enable-code-coverage' first" >&2
    exit 2
fi

# Prints the report, then a "LINES <percent>" line for the badge and a last line
# "PASS" or "FAIL" for the exit status
REPORT=$(jq -r --arg root "$PWD/" \
    --argjson linesMin "$LINES_MINIMUM" --argjson branchesMin "$BRANCHES_MINIMUM" \
    --argjson functionsMin "$FUNCTIONS_MINIMUM" --argjson fileMin "$FILE_MINIMUM" '
  def measures: ["lines", "branches", "functions"];
  def percent: if .count > 0 then .covered * 100 / .count else 100 end;
  def pct: (. * 10 | round) / 10 | tostring + "%";
  def shown: if .count > 0 then "\(percent | pct) (\(.covered)/\(.count))" else "—" end;
  def m($s): {covered: $s.covered, count: $s.count};
  {lines: $linesMin, branches: $branchesMin, functions: $functionsMin} as $min
  | [ .data[0].files[]
    | select(.filename | contains("/Sources/"))
    | select(.filename | contains("/.build/") | not)
    | select(.filename | (endswith("/Sources/main.swift") or endswith("/Sources/AppConstants.swift") or endswith("/Sources/SystemNotificationCenter.swift")) | not)
    | { file: (.filename | ltrimstr($root)),
        lines: m(.summary.lines),
        branches: m(.summary.regions),
        functions: m(.summary.functions) } ] as $files
  | (reduce measures[] as $k ({};
      .[$k] = { covered: ($files | map(.[$k].covered) | add // 0),
                count: ($files | map(.[$k].count) | add // 0) })) as $totals
  | [ measures[] as $k | select(($totals[$k] | percent) < $min[$k])
      | "**Total \($k) coverage \($totals[$k] | percent | pct) is below the minimum of \($min[$k])%**" ] as $totalFailures
  | [ $files[] as $f | measures[] as $k
      | select($f[$k].count > 0 and ($f[$k] | percent) < $fileMin)
      | "**`\($f.file)` \($k) coverage is at \($f[$k] | percent | pct), below the per-file minimum of \($fileMin)%**" ] as $fileFailures
  | "### Code coverage",
    "",
    "| Measure | Coverage | Minimum |",
    "|---------|---------:|--------:|",
    ( measures[] as $k | "| \($k | ascii_upcase[0:1] + .[1:]) | \($totals[$k] | shown) | \($min[$k])% |" ),
    "",
    "_Branches are llvm-cov regions: Swift emits no branch regions, but each arm of an if, guard, switch case, ternary, && or || is a region. Every file must reach \($fileMin)% for each measure it has. Not counted: Sources/main.swift (entry point), Sources/AppConstants.swift (bundle constants), Sources/SystemNotificationCenter.swift (system notification center, app bundle only)._",
    "",
    "| File | Lines | Branches | Functions |",
    "|------|------:|---------:|----------:|",
    ( $files | sort_by([.lines, .branches, .functions] | map(percent) | min) | .[]
      | "| `\(.file)` | \(.lines | shown) | \(.branches | shown) | \(.functions | shown) |" ),
    "",
    $totalFailures[],
    $fileFailures[],
    "LINES \($totals.lines | percent)",
    (if ($totalFailures + $fileFailures | length) == 0 then "PASS" else "FAIL" end)
' "$CODECOV_JSON")

echo "$REPORT" | sed '$d' | sed '$d'

# For each file below the per-file minimum: the functions no test calls and the
# lines of the regions no test reaches (a function no test calls counts as one
# region here, not as each region inside it), to show what to test
DETAILS=$(jq -r --arg root "$PWD/" --argjson fileMin "$FILE_MINIMUM" '
  def percent: if .count > 0 then .covered * 100 / .count else 100 end;
  def below: (.lines | percent) < $fileMin or (.regions | percent) < $fileMin or (.functions | percent) < $fileMin;
  def span: if .[0] == .[2] then "\(.[0])" else "\(.[0])-\(.[2])" end;
  [ .data[0].files[]
    | select(.filename | contains("/Sources/"))
    | select(.filename | contains("/.build/") | not)
    | select(.filename | (endswith("/Sources/main.swift") or endswith("/Sources/AppConstants.swift") or endswith("/Sources/SystemNotificationCenter.swift")) | not)
    | select(.summary | below) | .filename ] as $low
  | .data[0].functions as $functions
  | $low[] as $file
  | [ $functions[] | select(.filenames[0] == $file) ] as $fns
  | ($file | ltrimstr($root)) as $name
  | "<details><summary><code>\($name)</code>: what no test reaches</summary>",
    "",
    ( [ $fns[] | select(.count == 0) ] | unique_by(.regions[0][0]) | sort_by(.regions[0][0])
      | if length > 0 then "Functions never called:", (.[] | "- line \(.regions[0][0]): `\(.name)`"), "" else empty end ),
    ( [ $fns[] | select(.count > 0) | .regions[] | select(.[4] == 0 and .[5] == 0 and .[7] == 0) | span ]
      | unique | sort_by(split("-")[0] | tonumber)
      | if length > 0 then "Regions never reached, by line: \(join(", "))", "" else empty end ),
    "</details>",
    ""
' "$CODECOV_JSON")
if [ -n "$DETAILS" ]; then
    # Swift symbol names are mangled in the export: demangle them when the toolchain can
    if swift demangle --help >/dev/null 2>&1; then
        echo "$DETAILS" | swift demangle --simplified
    else
        echo "$DETAILS"
    fi
fi

if [ -n "${COVERAGE_BADGE_SVG:-}" ]; then
    TOTAL=$(echo "$REPORT" | tail -n 2 | sed -n 's/^LINES //p')
    "$(dirname "$0")/coverage-badge.sh" "$COVERAGE_BADGE_SVG" "$TOTAL" >&2
fi
[ "$(echo "$REPORT" | tail -n 1)" = "PASS" ]
