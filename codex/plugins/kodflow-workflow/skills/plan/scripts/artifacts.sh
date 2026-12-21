#!/bin/bash
# ============================================================================
# artifacts.sh - Where the files of one subject are, for /plan, /challenge and
#                /refine: its plan, its research, its contract, its issue
# Usage: artifacts.sh <slug | path.md | ->      `-` is the most recent plan
# Output: ROOT, SLUG, PLAN, CONTEXT, GOAL, ISSUE (absolute paths, empty when
#         absent) and GOAL_NEWER (1 when the contract is newer than its plan)
# Exit 0 = a plan, a context or a contract was found
#      3 = none of them: the same lines, then the newest plans, five RECENT
#          lines at most · 2 = usage
# ============================================================================
# One `KEY: value` per line, the value as it is, never quoted nor to be
# evaluated. The space matters: `KEY=/a/path1` is one long word, and the filter
# of kodflow-hooks that hides secrets would take it for one.
#
# The work tree is searched first, then the main checkout: .claude/plans and
# .claude/goals are often ignored by git, so a linked worktree lacks them. ROOT
# is where the plan is, else the contract, else the work tree. The plan and the
# contract come from ROOT alone, so GOAL_NEWER compares two files of one place.
# ISSUE is the .claude/issues file whose `branch:` is the current branch.
#
# Writes nothing. Bash 3.2 safe.
# ============================================================================

set -u

usage() { sed -n '3,10p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

[ $# -eq 1 ] || usage
arg=$1
case "$arg" in ''|*[[:cntrl:]]*|-?*) usage ;; esac

top=$(git rev-parse --show-toplevel 2>/dev/null) || top=''
main=''
repo=1
if [ -n "$top" ]; then
    # Empty on a git too old for --path-format: the work tree is then the only place
    common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || common=''
    case "$common" in */.git) main=${common%/.git} ;; esac
    [ "$main" != "$top" ] || main=''
else
    top=$(pwd -P)
    repo=0
fi

newest() { # the most recent of the files given, nothing when none exists
    local f best=''
    for f in "$@"; do
        [ -f "$f" ] || continue
        if [ -z "$best" ] || [ "$f" -nt "$best" ]; then best=$f; fi
    done
    printf '%s' "$best"
}
places() { # the folders to search, one per line
    printf '%s\n' "$top"
    [ -z "$main" ] || printf '%s\n' "$main"
}
first() { # path below a place -> the first place that has it
    local place
    places | while IFS= read -r place; do
        [ ! -f "$place/$1" ] || { printf '%s' "$place"; break; }
    done
}

# A path typed without its extension
case "$arg" in
    *.md) ;;
    */*) if [ -f "$arg.md" ] || [ -n "$(first "$arg.md")" ]; then arg=$arg.md; fi ;;
esac

root='' slug='' plan='' context='' goal=''

given='' # the file a path argument names
lookup=1 # 0 when a path names no file: its last part is not a subject's name
case "$arg" in
    -)
        plan=$(newest "$top"/.claude/plans/*.md)
        [ -n "$plan" ] || [ -z "$main" ] || plan=$(newest "$main"/.claude/plans/*.md)
        slug=${plan##*/}; slug=${slug%.md} ;;
    *.md)
        if [ -f "$arg" ]; then given=$arg
        else
            case "$arg" in /*) ;; *) place=$(first "$arg"); [ -z "$place" ] || given=$place/$arg ;; esac
            case "$arg" in .claude/plans/*|.claude/goals/*|.claude/contexts/*) ;; */*) [ -n "$given" ] || lookup=0 ;; esac
        fi
        slug=${arg##*/}; slug=${slug%.md} ;;
    */*) usage ;;
    *) slug=$arg ;;
esac

if [ -n "$given" ]; then
    case "$given" in */*) dir=${given%/*} ;; *) dir=. ;; esac
    dir=$(cd -- "${dir:-/}" && pwd -P) || exit 3
    given=${dir%/}/${given##*/}
    case "$dir" in
        */.claude/plans|*/.claude/goals) root=${dir%/.claude/*} ;;
        */.claude/contexts)
            # The research says where the plan is only when the plan is beside it
            context=$given
            for file in "${dir%/*}/plans/$slug.md" "${dir%/*}/goals/$slug.md"; do
                [ ! -f "$file" ] || root=${dir%/.claude/*}
            done ;;
        *)
            # /search writes there without a repository; anywhere else, the file
            # is the plan itself
            conf=$(cd -- "${CLAUDE_CONFIG_DIR:-${HOME:-}/.claude}/contexts" 2>/dev/null && pwd -P) || conf=''
            if [ "$dir" = "$conf" ]; then context=$given; else plan=$given; fi ;;
    esac
elif [ -n "$plan" ]; then
    root=${plan%/.claude/plans/*}
fi

if [ -n "$slug" ] && [ "$lookup" = 1 ]; then
    [ -n "$root" ] || root=$(first ".claude/plans/$slug.md")
    [ -n "$root" ] || root=$(first ".claude/goals/$slug.md")
    [ -n "$root" ] || root=$top
    [ -n "$plan" ] || [ ! -f "$root/.claude/plans/$slug.md" ] || plan=$root/.claude/plans/$slug.md
    [ ! -f "$root/.claude/goals/$slug.md" ] || goal=$root/.claude/goals/$slug.md
    # /search writes in the configuration folder when it has no repository:
    # there, it comes before a .claude/contexts of the current folder
    conf=${CLAUDE_CONFIG_DIR:-${HOME:-}/.claude}/contexts/$slug.md
    [ "$repo" = 1 ] || [ -n "$context" ] || [ ! -f "$conf" ] || context=$conf
    while IFS= read -r file; do
        [ -z "$context" ] || break
        [ ! -f "$file" ] || context=$file
    done <<LIST
$root/.claude/contexts/$slug.md
$(places | while IFS= read -r place; do printf '%s\n' "$place/.claude/contexts/$slug.md"; done)
$conf
LIST
fi

issue=''
if branch=$(git symbolic-ref --short -q HEAD 2>/dev/null) && [ -n "$branch" ]; then
    while IFS= read -r place; do
        for file in "$place"/.claude/issues/*.md; do
            [ -f "$file" ] || continue
            of=$(awk '{ sub(/\r$/, "") } NR == 1 { if ($0 != "---") exit; next } $0 == "---" { exit }
                /^branch:/ { sub(/^branch:[ \t]*/, ""); sub(/[ \t]+#.*$/, ""); sub(/[ \t]+$/, "")
                    if ($0 ~ /^".*"$/ || $0 ~ /^\047.*\047$/) $0 = substr($0, 2, length($0) - 2); print; exit }' "$file")
            [ "$of" != "$branch" ] || issue=$(newest "$file" "$issue")
        done
        [ -z "$issue" ] || break
    done <<LIST
$(places)
LIST
fi

newer=0
[ -z "$plan" ] || [ -z "$goal" ] || [ ! "$goal" -nt "$plan" ] || newer=1

printf '%s\n' "ROOT: ${root:-$top}" "SLUG: $slug" "PLAN: $plan" "CONTEXT: $context" "GOAL: $goal" "ISSUE: $issue" "GOAL_NEWER: $newer"
[ -z "$plan$context$goal" ] || exit 0

places | while IFS= read -r place; do
    # shellcheck disable=SC2012  # by date, which find cannot do on every system
    ls -t "$place"/.claude/plans/*.md 2>/dev/null
done | sed -n '1,5s/^/RECENT: /p'
exit 3
