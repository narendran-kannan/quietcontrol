#!/usr/bin/env bash
#
# Fail if package/app Swift sources reference networking frameworks/APIs,
# telemetry/analytics SDKs, or non-allowlisted remote URLs.
#
# Policy: QuietControl is local-only and makes no network calls. The only
# remote URLs permitted in Sources are the four static GitHub repo/docs/issues/
# notices link constants in Sources/QuietControl/AppPresentation.swift, which
# are opened in the browser via NSWorkspace only on an explicit user click.
# Local quietcontrol:// URLs, x-apple.systempreferences: URLs, comments,
# bundle identifiers, and docs/Markdown are not flagged.
#
# Exit codes: 0 clean, 1 violations found, 2 tooling problem.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if ! command -v grep >/dev/null 2>&1 || ! command -v find >/dev/null 2>&1; then
  echo "error: grep and find are required" >&2
  exit 2
fi

# Explicit non-word-char boundaries keep macOS BSD grep ERE compatible while
# avoiding false positives such as `audioSourcesMetadataTask` (contains
# "dataTask") or `segment` (contains "segment" from SegmentAnalytics).
network_pattern='(^|[^A-Za-z0-9_])import[[:space:]]+(Network|NetworkExtension|CFNetwork|WebKit)([^A-Za-z0-9_]|$)|(^|[^A-Za-z0-9_])(URLSession|URLSessionConfiguration|URLRequest|NWConnection|NWListener|NWBrowser|NWPathMonitor|nw_connection|NSURLConnection|CFSocket|SCNetworkReachability|WKWebView|TelemetryDeck|FirebaseAnalytics|Sentry|Amplitude|Mixpanel|PostHog|GoogleAnalytics|SegmentAnalytics|CocoaLumberjack)([^A-Za-z0-9_]|$)|(^|[^A-Za-z0-9_])socket[[:space:]]*\(|(^|[^A-Za-z0-9_])CFHTTP[A-Za-z]*([^A-Za-z0-9_]|$)'

allowed_urls=(
  "https://github.com/narendran-kannan/quietcontrol"
  "https://github.com/narendran-kannan/quietcontrol/tree/main/docs"
  "https://github.com/narendran-kannan/quietcontrol/issues"
  "https://github.com/narendran-kannan/quietcontrol/blob/main/THIRD_PARTY_NOTICES.md"
)

violations=0
scanned=0

while IFS= read -r -d '' file; do
  scanned=$((scanned + 1))

  # Ignore full-line doc/line comments before scanning (same spirit as the
  # Swift Testing source guards). Trailing inline comments are not expected to
  # contain network code; URL literals are checked on retained lines.
  code="$(
    awk '
      {
        line = $0
        if (line ~ /^[[:space:]]*\/\//) next
        if (line ~ /^[[:space:]]*\/\*/) next
        if (line ~ /^[[:space:]]*\*/) next
        print line
      }
    ' "$file"
  )"

  if matches="$(printf '%s\n' "$code" | grep -nE -- "$network_pattern" 2>/dev/null)"; then
    echo "forbidden network API/framework/SDK in ${file}:" >&2
    printf '%s\n' "$matches" | sed 's/^/  /' >&2
    violations=$((violations + 1))
  fi

  if matches="$(printf '%s\n' "$code" | grep -nE 'https?://' 2>/dev/null)"; then
    while IFS= read -r match; do
      [ -n "$match" ] || continue
      line_number="${match%%:*}"
      content="${match#*:}"
      allowed=0
      for url in "${allowed_urls[@]}"; do
        if [[ "$content" == *"\"$url\""* ]]; then
          allowed=1
        fi
      done
      if [[ "$file" == "Sources/QuietControl/AppPresentation.swift" && "$allowed" -eq 1 ]]; then
        continue
      fi
      echo "forbidden remote endpoint in ${file}:${line_number}:" >&2
      printf '  %s\n' "$content" >&2
      violations=$((violations + 1))
    done <<< "$matches"
  fi
done < <(find Sources -type f -name '*.swift' -print0 | sort -z)

if [[ "$scanned" -eq 0 ]]; then
  echo "error: no Swift files scanned under Sources/" >&2
  exit 2
fi

if [[ "$violations" -gt 0 ]]; then
  echo "check-no-network: FAILED (${violations} violation(s))" >&2
  exit 1
fi

echo "check-no-network: clean (${scanned} Swift source file(s) scanned)"
exit 0
