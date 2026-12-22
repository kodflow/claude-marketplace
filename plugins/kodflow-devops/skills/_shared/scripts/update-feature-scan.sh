#!/usr/bin/env bash
# update-feature-scan.sh
#
# Compare the kodflow devcontainer features with what the registry serves.
# Called by kodflow-devops:update (scripts/update.sh), from the project root.
#
# Usage:
#   update-feature-scan.sh --template-root <path> [--mode downstream|template]
#
# downstream  every kodflow feature named in devcontainer.json and
#             devcontainer.local.json; stale: the template's version is higher
#             than the highest one published.
# template    every feature of <path>; stale: its content (Markdown aside)
#             changed in a commit after its last version bump, and that version
#             is already published. The devcontainer CLI never republishes an
#             existing version, so such a change does not reach anyone.
#
# Output: one line per feature
#   <ref without tag>|<pinned tag>|<published version>|<template version>|<state>
# where a pinned digest is kept with its @ (1@sha256:..., @sha256:...), and state
# is fresh, stale, missing (not in the template) or unknown (the registry did not
# answer, a version cannot be read, or in template mode the history cannot: no
# commit holds the version, or the clone is shallow).
#
# Exit codes: 0 scan completed, 1 prerequisite missing or file unreadable,
# 2 nothing to scan (no devcontainer.json).

set -euo pipefail

PREFIX="ghcr.io/kodflow/devcontainer-features"
TEMPLATE_ROOT=""
MODE="downstream"
while [ $# -gt 0 ]; do
    case "$1" in
        --template-root) TEMPLATE_ROOT="${2:-}"; shift 2 || shift ;;
        --mode) MODE="${2:-}"; shift 2 || shift ;;
        *) echo "unknown option: $1" >&2; exit 1 ;;
    esac
done
[ -d "$TEMPLATE_ROOT/.devcontainer" ] || { echo "--template-root must name an extracted template" >&2; exit 1; }
command -v jq >/dev/null || { echo "jq required" >&2; exit 1; }
command -v curl >/dev/null || { echo "curl required" >&2; exit 1; }

# devcontainer.json holds comments and trailing commas; jq reads neither.
strip_jsonc() {
    awk '{ src = src $0 "\n" }
    END {
        n = length(src); i = 1; instr = 0; out = ""
        while (i <= n) {
            c = substr(src, i, 1); two = substr(src, i, 2)
            if (instr) {
                if (c == "\\") { out = out two; i += 2; continue }
                if (c == "\"") instr = 0
            } else if (two == "//") {
                while (i <= n && substr(src, i, 1) != "\n") i++
                continue
            } else if (two == "/*") {
                i += 2
                while (i <= n && substr(src, i, 2) != "*/") i++
                i += 2
                continue
            } else if (c == "\"") {
                instr = 1
            } else if (c == "]" || c == "}") {
                sub(/,[ \t\r\n]*$/, "", out)
            }
            out = out c; i++
        }
        print out
    }' "$1"
}

is_version() { [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; }
highest() { sort -t. -k1,1n -k2,2n -k3,3n | tail -1; }
higher() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | highest)" = "$1" ]; }

# Folder of a feature in the template, from its short name.
feature_dir() {
    local dir
    for dir in ".devcontainer/features/languages/$1" ".devcontainer/features/$1"; do
        if [ -f "$TEMPLATE_ROOT/$dir/devcontainer-feature.json" ]; then echo "$dir"; return 0; fi
    done
}

# Highest x.y.z the registry serves. The anonymous token is required even for a
# public package.
fetch() { curl -fsSL --connect-timeout 5 --max-time 20 "$@" 2>/dev/null; }
published_version() {
    local repo="kodflow/devcontainer-features/$1" token
    token=$(fetch "https://ghcr.io/token?scope=repository:${repo}:pull" \
            | jq -r '.token // empty' 2>/dev/null) || return 0
    [ -n "$token" ] || return 0
    fetch -H "Authorization: Bearer ${token}" "https://ghcr.io/v2/${repo}/tags/list?n=1000" \
        | jq -r '.tags[]?' 2>/dev/null | tr -d '\r' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | highest || true
}

# version_in SPEC: the version that a commit holds, or nothing
version_in() { git -C "$TEMPLATE_ROOT" show "$1" 2>/dev/null | jq -r '.version // empty' 2>/dev/null | tr -d '\r' || true; }

# held_by FILE COMMIT: the version that FILE has at COMMIT. Where it cannot be
# read, the last one that could be before; nothing when there is no file.
held_by() {
    local at="$2" version
    while [ -n "$at" ] && git -C "$TEMPLATE_ROOT" cat-file -e "$at:./$1" 2>/dev/null; do
        version=$(version_in "$at:./$1")
        if [ -n "$version" ]; then echo "$version"; return 0; fi
        at=$(git -C "$TEMPLATE_ROOT" log -1 --format=%H "$at^" -- "$1" 2>/dev/null || true)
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
    commits=$(git -C "$TEMPLATE_ROOT" log --format=%H -- "$1" 2>/dev/null) || return 1
    for commit in $commits; do
        [ "$(version_in "$commit:./$1")" = "$now" ] || continue
        for parent in $(git -C "$TEMPLATE_ROOT" log -1 --format=%P "$commit" 2>/dev/null); do
            [ "$(held_by "$1" "$parent")" != "$now" ] || continue 2
        done
        echo "$commit"
        return 0
    done
    return 1
}

# Did a commit after the last version bump change the feature? 0 yes, 1 no, 2 the
# history cannot tell. In a shallow clone the oldest commit looks like a bump.
changed_since_bump() {
    local bump names
    [ "$(git -C "$TEMPLATE_ROOT" rev-parse --is-shallow-repository 2>/dev/null)" = false ] || return 2
    bump=$(last_bump "$1/devcontainer-feature.json") || return 2
    names=$(git -C "$TEMPLATE_ROOT" diff --name-only "$bump" HEAD -- "$1" 2>/dev/null) || return 2
    printf '%s' "$names" | grep -qv '\.md$'
}

scan_one() { # NAME PINNED
    local dir version="" published="" state="unknown" changed=0
    dir=$(feature_dir "$1")
    if [ -z "$dir" ]; then
        printf '%s|%s|||missing\n' "$PREFIX/$1" "$2"
        return 0
    fi
    version=$(jq -r '.version // empty' "$TEMPLATE_ROOT/$dir/devcontainer-feature.json" 2>/dev/null | tr -d '\r' || true)
    if ! is_version "$version"; then
        printf '%s|%s||%s|unknown\n' "$PREFIX/$1" "$2" "$version"
        return 0
    fi
    if [ "$MODE" = template ]; then changed_since_bump "$dir" || changed=$?; fi
    if [ "$changed" != 0 ]; then
        if [ "$changed" = 1 ]; then state="fresh"; fi
        printf '%s|%s||%s|%s\n' "$PREFIX/$1" "$2" "$version" "$state"
        return 0
    fi
    published=$(published_version "$1")
    if is_version "$published"; then
        state="fresh"
        if [ "$MODE" = template ]; then
            if ! higher "$version" "$published"; then state="stale"; fi
        elif higher "$version" "$published"; then
            state="stale"
        fi
    fi
    printf '%s|%s|%s|%s|%s\n' "$PREFIX/$1" "$2" "$published" "$version" "$state"
}

if [ "$MODE" = template ]; then
    find "$TEMPLATE_ROOT/.devcontainer/features" -name devcontainer-feature.json -type f \
        | sed 's|/devcontainer-feature.json$||; s|.*/||' | sort -u \
        | while IFS= read -r name; do scan_one "$name" ""; done
    exit 0
fi

refs="" found=0
for file in .devcontainer/devcontainer.json .devcontainer/devcontainer.local.json; do
    [ -f "$file" ] || continue
    found=1
    keys=$(strip_jsonc "$file" | jq -r '(.features // {}) | keys[]' | tr -d '\r') \
        || { echo "$file cannot be read" >&2; exit 1; }
    refs="$refs$keys"$'\n'
done
[ "$found" = 1 ] || { echo "no devcontainer.json in .devcontainer/" >&2; exit 2; }

printf '%s' "$refs" | { grep "^$PREFIX/" || true; } | sort -u | while IFS= read -r ref; do
    rest="${ref#"$PREFIX"/}"
    name="${rest%%[@:]*}"
    case "$rest" in "$name":*) tag="${rest#*:}" ;; "$name"@*) tag="${rest#"$name"}" ;; *) tag="latest" ;; esac
    scan_one "$name" "$tag"
done
