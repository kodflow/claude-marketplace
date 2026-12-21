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
#   1 — prerequisite missing, or a feature that could not be bumped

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

# Decide the bump kind based on the diff since last version change.
# - If install.sh changed → patch
# - If devcontainer-feature.json.options changed → minor
# - If anything changed the public surface (containerEnv/onCreateCommand) → minor
# - Otherwise → patch (safe default)
classify_bump() {
    local path="$1"
    local dir
    dir=$(dirname "$path")
    # Find the commit that last touched the version field.
    local last_bump_sha
    last_bump_sha=$(git log -1 -G'"version":[[:space:]]*"[0-9]' --format=%H -- "$path" 2>/dev/null || true)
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

failed=0
while IFS= read -r name; do
    [ -z "$name" ] && continue
    path=$(feature_path "$name") || { echo "${name}|?|?|no-metadata-file" >&2; failed=1; continue; }
    old=$(jq -r '.version' "$path")
    kind=$(classify_bump "$path")
    new=$(bump_version "$old" "$kind")
    # Rewrite JSON in place, preserving 2-space formatting.
    tmp=$(mktemp)
    # cat, not mv: the file keeps its mode.
    if ! jq --arg v "$new" '.version = $v' "$path" > "$tmp" || ! cat "$tmp" > "$path" || ! git add "$path"; then
        rm -f "$tmp"
        echo "${name}|${old}|?|not-written" >&2
        failed=1
        continue
    fi
    rm -f "$tmp"
    printf '%s|%s|%s|%s\n' "$name" "$old" "$new" "$kind"
done
[ "$failed" -eq 0 ]
