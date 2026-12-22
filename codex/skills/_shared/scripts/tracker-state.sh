#!/usr/bin/env bash
# The state /feature and /fix need before they start: what detect-tracker.sh
# reports, then one line for each of the 20 most recent ledger files, and one for
# each of 20 more that only the tip of a local feature/* or fix/* branch holds:
#   LEDGER <path> | <branch> | <title>
#   LEDGER <branch>:<path> | <branch> | <title>
# The title, and the branch of a file in the checkout, come from the front
# matter, empty when absent. Injected into the skill when it loads.
#
# It takes no argument, reads only, and always exits 0 so that the skill loads
# even outside a repository.
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
out=$(bash "$here/detect-tracker.sh" 2>&1) || true
printf '%s\n' "$out"

dir=$(printf '%s\n' "$out" | sed -n 's/^LEDGER_DIR=//p')
root=$(printf '%s\n' "$out" | sed -n 's/^REPO_ROOT=//p')
[ -n "$dir" ] && [ -n "$root" ] || exit 0

entry() { # path [branch]: the line of the ledger on stdin
  awk -v path="$1" -v branch="${2:-}" '
    function value(   v) { v = $0; sub(/^[a-z]+:[ \t]*/, "", v); sub(/[ \t]+$/, "", v); return v }
    { sub(/\r$/, "") }
    NR == 1 { if ($0 != "---") exit; next }
    $0 == "---" { exit }
    /^branch:/ { if (branch == "") branch = value() }
    /^title:/ { title = value() }
    END { printf "LEDGER %s | %s | %s\n", path, branch, substr(title, 1, 120) }'
}

# shellcheck disable=SC2012 # by date, which find cannot do on every system
ls -t "$dir"/*.md 2>/dev/null | sed -n '1,20p' | while IFS= read -r f; do
  # shellcheck disable=SC2094 # the name is printed, the file only read
  [ -f "$f" ] && entry "$f" < "$f"
done

# A ledger written by a subagent is committed on the subject's branch and is not
# in this checkout: the tip of each recent branch, each file once.
seen=$'\n'
git -C "$root" for-each-ref --count=50 --sort=-committerdate --format='%(refname)' \
    refs/heads/feature refs/heads/fix 2>/dev/null | while IFS= read -r ref; do
  while IFS= read -r file; do
    case "$file" in *.md) ;; *) continue ;; esac
    [ ! -e "$root/$file" ] || continue
    case "$seen" in *$'\n'"$file"$'\n'*) continue ;; esac
    seen="$seen$file"$'\n'
    git -C "$root" show "$ref:$file" 2>/dev/null | entry "${ref#refs/heads/}:$file" "${ref#refs/heads/}"
  done <<EOF
$(git -C "$root" -c core.quotePath=false ls-tree --name-only "$ref" .claude/issues/ 2>/dev/null)
EOF
done | sed -n '1,20p'
exit 0
