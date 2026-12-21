#!/usr/bin/env bash
# The state /feature and /fix need before they start: what detect-tracker.sh
# reports, then one line for each of the 20 most recent ledger files:
#   LEDGER <path> | <branch> | <title>
# Branch and title come from the front matter, empty when absent. Injected into
# the skill when it loads.
#
# It takes no argument, reads only, and always exits 0 so that the skill loads
# even outside a repository.
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
out=$(bash "$here/detect-tracker.sh" 2>&1) || true
printf '%s\n' "$out"

dir=$(printf '%s\n' "$out" | sed -n 's/^LEDGER_DIR=//p')
[ -n "$dir" ] && [ -d "$dir" ] || exit 0

# shellcheck disable=SC2012 # by date, which find cannot do on every system
ls -t "$dir"/*.md 2>/dev/null | sed -n '1,20p' | while IFS= read -r f; do
  [ -f "$f" ] || continue
  awk -v path="$f" '
    function value(   v) { v = $0; sub(/^[a-z]+:[ \t]*/, "", v); sub(/[ \t]+$/, "", v); return v }
    { sub(/\r$/, "") }
    NR == 1 { if ($0 != "---") exit; next }
    $0 == "---" { exit }
    /^branch:/ { branch = value() }
    /^title:/ { title = value() }
    END { printf "LEDGER %s | %s | %s\n", path, branch, substr(title, 1, 120) }' "$f"
done
exit 0
