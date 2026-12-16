#!/usr/bin/env bash
#
# Fail if proprietary ANCBuddy / Lemon Squeezy / Supabase material appears in
# source or build files.
#
# Policy: docs/ (and Markdown generally) may legitimately discuss the closed-source
# ANCBuddy app for interoperability analysis (see docs/ANALYSIS_AND_PLAN.md and
# docs/adr/0001-base-stack-and-licensing.md). Code, scripts, workflows, plists and
# configuration must never contain ANCBuddy code, endpoints, licence logic, keys or
# service names.
#
# Scanned: tracked files plus untracked-but-not-ignored files (so a local violation
# is caught before commit). Skipped: docs/, Markdown, this script, and build output.
#
# Exit codes: 0 clean, 1 violations found, 2 tooling problem.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if ! command -v git >/dev/null 2>&1; then
  echo "error: git is required to enumerate repository files" >&2
  exit 2
fi

SELF="scripts/lint-no-proprietary.sh"

# Case-insensitive, extended regex. Keep in sync with docs/IMPLEMENTATION_PLAN.md §4.
PATTERN='ancbuddy|lemon[ _-]?squeezy|supabase|eq[-_]recommend'

violations=0
scanned=0

while IFS= read -r -d '' file; do
  case "$file" in
    docs/* | *.md | "$SELF" | build/* | .build/* | .git/*) continue ;;
  esac

  [[ -f "$file" ]] || continue

  scanned=$((scanned + 1))

  # grep -I treats binary files as non-matching, so embedded assets are skipped
  # without needing an extension allowlist.
  if matches="$(grep -InEi -- "$PATTERN" "$file" 2>/dev/null)"; then
    echo "forbidden proprietary marker in ${file}:" >&2
    printf '%s\n' "$matches" | sed 's/^/  /' >&2
    violations=$((violations + 1))
  fi
done < <(
  git ls-files -z
  git ls-files -z --others --exclude-standard
)

if [[ "$violations" -gt 0 ]]; then
  echo "lint-no-proprietary: FAILED (${violations} file(s) with forbidden markers)" >&2
  echo "Only docs/ and Markdown may reference ANCBuddy; remove the marker from source." >&2
  exit 1
fi

echo "lint-no-proprietary: clean (${scanned} source/build file(s) scanned)"
exit 0
