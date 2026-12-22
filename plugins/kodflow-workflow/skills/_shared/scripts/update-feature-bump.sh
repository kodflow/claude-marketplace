#!/usr/bin/env bash
# update-feature-bump.sh
#
# Template-mode auto-fix: bump the "version" field in a feature's
# devcontainer-feature.json when its install.sh (or other non-docs content)
# has changed since the last bump.
#
# Called by kodflow-devops:update (scripts/update.sh --fix-features), from the
# project root, with the features update-feature-scan.sh found stale: one name
# per line on stdin. Every name is bumped. Each bump is staged, NOT committed:
# the skill creates the branch and the single commit.
#
# Usage:
#   echo -e "go\nkubernetes" | update-feature-bump.sh
#
# Output: one line per feature:
#   <feature_name>|<old_version>|<new_version>|<bump_type>
#
# Exit codes:
#   0 — every feature bumped
#   1 — prerequisite missing, or a feature that could not be bumped. On stderr,
#       in place of its line: not-written (the file is as it was), or
#       written-not-staged (the file holds the new version, the index does not)

set -euo pipefail

command -v jq >/dev/null || { echo "jq required" >&2; exit 1; }

# Find a feature's devcontainer-feature.json path from its short name.
feature_path() {
    local name="$1"
    for p in ".devcontainer/features/languages/${name}/devcontainer-feature.json" \
             ".devcontainer/features/${name}/devcontainer-feature.json"; do
        [ -f "$p" ] && { echo "$p"; return 0; }
    done
    return 1
}

# version_in SPEC: the version that a commit holds, or nothing
version_in() { git show "$1" 2>/dev/null | jq -r '.version // empty' 2>/dev/null | tr -d '\r' || true; }

# held_by FILE COMMIT: the version that FILE has at COMMIT. Where it cannot be
# read, the last one that could be before; nothing when there is no file.
held_by() {
    local at="$2" version
    while [ -n "$at" ] && git cat-file -e "$at:./$1" 2>/dev/null; do
        version=$(version_in "$at:./$1")
        if [ -n "$version" ]; then echo "$version"; return 0; fi
        at=$(git log -1 --format=%H "$at^" -- "$1" 2>/dev/null || true)
    done
}

# last_bump FILE: the commit since which HEAD's version stands: it holds that
# version itself, and none of its parents did. Values are compared: a line moved
# or indented again is no bump, nor is the repair of a file that could not be
# read. Fails when HEAD holds no version.
last_bump() {
    local now commit commits parent
    now=$(version_in "HEAD:./$1")
    [ -n "$now" ] || return 1
    commits=$(git log --format=%H -- "$1" 2>/dev/null) || return 1
    for commit in $commits; do
        [ "$(version_in "$commit:./$1")" = "$now" ] || continue
        for parent in $(git log -1 --format=%P "$commit" 2>/dev/null); do
            [ "$(held_by "$1" "$parent")" != "$now" ] || continue 2
        done
        echo "$commit"
        return 0
    done
    return 1
}

# Decide the bump kind based on the diff since last version change.
# - If install.sh changed → patch
# - If devcontainer-feature.json.options changed → minor
# - If anything changed the public surface (containerEnv/onCreateCommand) → minor
# - Otherwise → patch (safe default)
classify_bump() {
    local path="$1"
    local dir
    dir=$(dirname "$path")
    # Find the commit that last changed the version.
    local last_bump_sha
    last_bump_sha=$(last_bump "$path" || true)
    [ -z "$last_bump_sha" ] && { echo "patch"; return 0; }
    local changed
    changed=$(git diff --name-only "${last_bump_sha}"..HEAD -- "$dir" 2>/dev/null || true)
    if git diff "${last_bump_sha}"..HEAD -- "$path" 2>/dev/null \
           | grep -E '^[-+][[:space:]]*"(options|containerEnv|onCreateCommand|postCreateCommand|postStartCommand)"' >/dev/null; then
        echo "minor"
    elif echo "$changed" | grep -q install.sh; then
        echo "patch"
    else
        echo "patch"
    fi
}

# Bump x.y.z per kind.
bump_version() {
    local cur="$1" kind="$2"
    local x y z
    IFS=. read -r x y z <<< "$cur"
    case "$kind" in
        major) x=$((x+1)); y=0; z=0 ;;
        minor) y=$((y+1)); z=0 ;;
        patch) z=$((z+1)) ;;
    esac
    echo "${x}.${y}.${z}"
}

# replace_version FILE VERSION: one step, so that a full disk leaves the file
# whole, and staged or put back. Its mode stays. 1: as it was, 2: not staged.
replace_version() {
    local new="" old=""
    if [ -w "$1" ] && new=$(mktemp "$1.XXXXXX") && old=$(mktemp "$1.XXXXXX") \
        && cp -p "$1" "$old" && cp -p "$1" "$new" \
        && jq --arg v "$2" '.version = $v' "$1" > "$new" && mv -f "$new" "$1"; then
        if git add -- "$1"; then rm -f "$old"; return 0; fi
        if mv -f "$old" "$1"; then return 1; fi
        rm -f "$old"
        return 2
    fi
    [ -z "$new" ] || rm -f "$new"
    [ -z "$old" ] || rm -f "$old"
    return 1
}

failed=0
while IFS= read -r name; do
    [ -z "$name" ] && continue
    path=$(feature_path "$name") || { echo "${name}|?|?|no-metadata-file" >&2; failed=1; continue; }
    old=$(jq -r '.version' "$path")
    kind=$(classify_bump "$path")
    new=$(bump_version "$old" "$kind")
    rc=0
    replace_version "$path" "$new" || rc=$?
    if [ "$rc" != 0 ]; then
        if [ "$rc" = 2 ]; then echo "${name}|${old}|${new}|written-not-staged" >&2
        else echo "${name}|${old}|?|not-written" >&2; fi
        failed=1
        continue
    fi
    printf '%s|%s|%s|%s\n' "$name" "$old" "$new" "$kind"
done
[ "$failed" -eq 0 ]
