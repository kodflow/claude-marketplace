#!/usr/bin/env bash
# The state /feature and /fix need before they start: what detect-tracker.sh
# reports, then one line for each of the 20 most recent ledger files, and one for
# each of 20 more that a feature/* or fix/* branch, local or last fetched from
# origin, holds and the checkout lacks, or holds with another text:
#   LEDGER <path> | <branch> | <title>
#   LEDGER <ref>:<path> | <branch> | <title>
# <branch> and <title> come from the front matter, empty when absent. <ref> is
# only where the file was read: a branch cut later inherits the ledgers of the
# others. The copy of the subject's own branch is the one listed, when it exists.
# Injected into the skill when it loads.
#
# With --all, every ledger file and every such branch: the two limits are for
# display, never for the search that comes before a new subject is created.
#
# With --branch <name>, only the ledgers whose `branch:` is that branch, read on it:
# the local branch, else origin's as last fetched. Nothing when it holds none.
#
# It reads only, and always exits 0 so that the skill loads even outside a
# repository.
set -uo pipefail

cap=20 refs=50
[ "${1:-}" != --all ] || { cap=1000000; refs=1000000; }

entry() { # path: the line of the ledger on stdin
  awk -v path="$1" '
    function value(   v) { v = $0; sub(/^[a-z]+:[ \t]*/, "", v); sub(/[ \t]+$/, "", v); return v }
    { sub(/\r$/, "") }
    NR == 1 { if ($0 != "---") exit; next }
    $0 == "---" { exit }
    /^branch:/ { branch = value(); sub(/[ \t]+#.*$/, "", branch)
      if (branch ~ /^".*"$/ || branch ~ /^\047.*\047$/) branch = substr(branch, 2, length(branch) - 2) }
    /^title:/ { title = value() }
    END { printf "LEDGER %s | %s | %s\n", path, branch, substr(title, 1, 120) }'
}

if [ "${1:-}" = --branch ]; then
  want=${2:-}; want=${want#origin/}
  root=$(git rev-parse --show-toplevel 2>/dev/null) && [ -n "$want" ] || exit 0
  for ref in "$want" "origin/$want"; do
    full=refs/heads/$ref; [ "$ref" = "$want" ] || full=refs/remotes/$ref
    git -C "$root" rev-parse -q --verify "$full" >/dev/null 2>&1 || continue
    git -C "$root" -c core.quotePath=false ls-tree --name-only "$full" .claude/issues/ 2>/dev/null | while IFS= read -r file; do
      case "$file" in *.md) ;; *) continue ;; esac
      line=$(git -C "$root" show "$full:$file" 2>/dev/null | entry "$ref:$file")
      case "$line" in "LEDGER $ref:$file | $want | "*) printf '%s\n' "$line" ;; esac
    done
    break
  done
  exit 0
fi

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
out=$(bash "$here/detect-tracker.sh" 2>&1) || true
printf '%s\n' "$out"

dir=$(printf '%s\n' "$out" | sed -n 's/^LEDGER_DIR=//p')
root=$(printf '%s\n' "$out" | sed -n 's/^REPO_ROOT=//p')
[ -n "$dir" ] && [ -n "$root" ] || exit 0

# shellcheck disable=SC2012 # by date, which find cannot do on every system
ls -t "$dir"/*.md 2>/dev/null | sed -n "1,${cap}p" | while IFS= read -r f; do
  # shellcheck disable=SC2094 # the name is printed, the file only read
  [ -f "$f" ] && entry "$f" < "$f"
done

# A ledger written by a subagent is committed on the subject's branch: this
# checkout lacks it, or holds an earlier text of it. `seen` holds the blobs
# already dealt with, the checkout's first, and the subjects already listed.
seen=$'\n'
for f in "$dir"/*.md; do
  [ -f "$f" ] || continue
  seen="$seen$(git -C "$root" hash-object -- "$f" 2>/dev/null) ${f##*/}"$'\n'
done
n=0
git -C "$root" for-each-ref --count="$refs" --sort=-committerdate --format='%(refname)' \
    refs/heads/feature refs/heads/fix refs/remotes/origin/feature refs/remotes/origin/fix 2>/dev/null | while IFS= read -r ref; do
  while IFS=$'\t' read -r blob file; do
    case "$file" in *.md) ;; *) continue ;; esac
    blob="${blob##* } ${file##*/}"
    case "$seen" in *$'\n'"$blob"$'\n'*) continue ;; esac
    seen="$seen$blob"$'\n'
    branch=$(git -C "$root" cat-file blob "${blob%% *}" 2>/dev/null | entry - | awk -F ' [|] ' '{ print $2 }')
    case "$seen" in *$'\n'"= $branch $file"$'\n'*) continue ;; esac
    seen="$seen= $branch $file"$'\n'
    from=$ref own=""
    [ -z "$branch" ] || for own in "refs/heads/$branch" "refs/remotes/origin/$branch" ""; do
      [ -n "$own" ] && git -C "$root" rev-parse -q --verify "$own:$file" >/dev/null 2>&1 && from=$own && break
    done
    if [ -n "$own" ]; then
      own=$(git -C "$root" rev-parse "$own:$file" 2>/dev/null)
      # The checkout may hold that very text, and the branch read here an older one.
      case "$seen" in *$'\n'"$own ${file##*/}"$'\n'*) [ "$own" = "${blob%% *}" ] || continue ;; esac
    fi
    name=${from#refs/heads/}
    git -C "$root" show "$from:$file" 2>/dev/null | entry "${name#refs/remotes/}:$file"
    n=$((n + 1))
    [ "$n" -lt "$cap" ] || break 2
  done <<EOF
$(git -C "$root" -c core.quotePath=false ls-tree "$ref" .claude/issues/ 2>/dev/null)
EOF
done
exit 0
