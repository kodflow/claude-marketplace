#!/bin/bash
# ============================================================================
# detect-project.sh - Detect project languages, build system, tools in 1 call
# Usage: detect-project.sh [project_dir]
# Exit 0 = always (fail-open)
#
# Replaces 19 sequential marker checks with 1 script call.
# Used by: /lint; route-agent.sh takes its output as a profile
# ============================================================================

set +e  # Fail-open

PROJECT_DIR="${1:-${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}}"
# Absolute first: a relative path would make the climb below loop on ".".
PROJECT_DIR=$(cd "$PROJECT_DIR" 2>/dev/null && pwd -P) || exit 0

# Source shared utilities
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ -f "$SCRIPT_DIR/common.sh" ] && . "$SCRIPT_DIR/common.sh"

# Guard: find_project_root may not exist if common.sh missing
if type find_project_root &>/dev/null; then
    PROJECT_ROOT=$(find_project_root "$PROJECT_DIR" "$PROJECT_DIR")
else
    PROJECT_ROOT="$PROJECT_DIR"
fi

# Stay inside the repository: never take a parent project's manifests.
TOP=$(git -C "$PROJECT_DIR" rev-parse --show-toplevel 2>/dev/null)
if [ -n "$TOP" ]; then
    case "$PROJECT_ROOT/" in
        "$TOP"/*) ;;
        *) PROJECT_ROOT="$TOP" ;;
    esac
fi

# Require jq for JSON output
if ! command -v jq &>/dev/null; then
    echo '{"error":"jq not installed"}' >&2
    exit 0
fi

# --- Files ---
# The tracked files and the untracked ones that are not ignored (or a shallow
# listing outside git), without vendor/, node_modules/ and testdata/.
if git -C "$PROJECT_ROOT" rev-parse --is-inside-work-tree &>/dev/null; then
    IN_GIT=true
    FILES=$(git -C "$PROJECT_ROOT" -c core.quotepath=off ls-files --cached --others --exclude-standard 2>/dev/null)
else
    IN_GIT=false
    FILES=$(cd "$PROJECT_ROOT" && find . -maxdepth 5 \( -name .git -o -name node_modules -o -name vendor -o -name testdata \) -prune -o -type f -print 2>/dev/null | sed 's|^\./||')
fi
FILES=$(echo "$FILES" | grep -vE '(^|/)(vendor|node_modules|testdata)/')
# Manifests at most 4 folders deep, shallowest first.
MANIFESTS=$(echo "$FILES" \
    | grep -E '(^|/)(go\.mod|Cargo\.toml|package\.json|tsconfig\.json|pyproject\.toml|pom\.xml|CMakeLists\.txt)$' \
    | awk -F/ 'NF<=5 {print NF "\t" $0}' | sort -s -k1,1n | cut -f2-)

# --- Language detection via markers ---
# One row per language: name : markers looked for at the root, the first one
# found wins : manifest also looked for below the root : source extensions.
SPECS='go:go.mod:go.mod:go
rust:Cargo.toml:Cargo.toml:rs
nodejs:package.json:package.json:js|jsx|ts|tsx|mjs|cjs|vue|svelte
python:pyproject.toml setup.py:pyproject.toml:py
java:pom.xml build.gradle:pom.xml:java
kotlin:build.gradle.kts::kt
csharp:*.csproj::cs
ruby:Gemfile::rb
php:composer.json::php
elixir:mix.exs::ex|exs
dart:pubspec.yaml::dart
scala:build.sbt::scala
swift:Package.swift::swift
fortran:fpm.toml::f90|f95|f03|f08|f
ada:alire.toml::adb|ads
c_cpp:CMakeLists.txt:CMakeLists.txt:c|cc|cpp|cxx|h|hpp'

# SOURCES<TAB>NAME<TAB>MARKER[<TAB>MARKER...], the marker of the root first.
language_rows() {
    local name roots below ext marker nested count m typescript
    set -f  # *.csproj is a pattern for find, not for the shell
    while IFS=: read -r name roots below ext; do
        marker=""
        for m in $roots; do
            [ -n "$(find "$PROJECT_ROOT/" -maxdepth 1 -name "$m" ! -type d 2>/dev/null | head -1)" ] && { marker=$m; break; }
        done
        nested=""
        [ -n "$below" ] && nested=$(echo "$MANIFESTS" | awk -F/ -v f="$below" -v root="$marker" '$NF == f && $0 != root')
        count=$(echo "$FILES" | grep -cE "\\.($ext)\$")
        typescript=""
        if [ "$name" = nodejs ]; then
            typescript=$(echo "$MANIFESTS" | awk '
                { d = $0; sub(/[^\/]*$/, "", d) }
                /(^|\/)package\.json$/ { node[d] = 1 }
                /(^|\/)tsconfig\.json$/ { ts[++n] = $0; at[n] = d }
                END { for (i = 1; i <= n; i++) if (at[i] != "" && at[i] in node) print ts[i] }')
            [ -f "$PROJECT_ROOT/tsconfig.json" ] && typescript=$(printf 'tsconfig.json\n%s\n' "$typescript")
        fi
        # Below the root, a manifest without a source file is no language.
        if [ -z "$marker" ] && { [ -z "$nested" ] || [ "$count" -eq 0 ]; }; then
            [ -n "$typescript" ] && { [ "$count" -gt 0 ] || [ -f "$PROJECT_ROOT/tsconfig.json" ]; } && printf '%s\ttypescript\t%s\n' "$count" "$(printf '%s\n' "$typescript" | grep . | tr '\n' '\t')"
            continue
        fi
        printf '%s\t%s\t%s\n' "$count" "$name" "$(printf '%s\n%s\n' "$marker" "$nested" | grep . | tr '\n' '\t')"
        [ -n "$typescript" ] && printf '%s\ttypescript\t%s\n' "$count" "$(printf '%s\n' "$typescript" | grep . | tr '\n' '\t')"
    done <<EOF2
$SPECS
EOF2
    set +f
}
# No manifest anywhere: at least 5 tracked files of one extension.
extension_rows() {
    local ext_lang ext count
    for ext_lang in "lua:.lua" "perl:.pl" "r:.R" "pascal:.pas" "vbnet:.vb" "cobol:.cob" "fortran:.f90" "ada:.adb" "scala:.scala" "kotlin:.kt"; do
        ext="${ext_lang#*:}"
        count=$(echo "$FILES" | grep -cE "${ext//./\\.}\$")
        [ "$count" -ge 5 ] && printf '%s\t%s\t*%s\n' "$count" "${ext_lang%%:*}" "$ext"
    done
}
ROWS=$(language_rows)
[ -n "$ROWS" ] || ROWS=$(extension_rows)
# Most source files first: that language is primary. `marker` is the root's, or
# the shallowest; `markers` holds them all, 50 at most, the rest being counted.
LANGUAGES=$(printf '%s\n' "$ROWS" | sort -s -k1,1nr | jq -R -s '
    [split("\n")[] | select(length > 0) | split("\t") | {name: .[1], markers: (.[2:] | map(select(length > 0)))}]
    | to_entries | map({name: .value.name, marker: .value.markers[0], primary: (.key == 0), markers: .value.markers[:50]}
        + (if (.value.markers | length) > 50 then {markers_left_out: ((.value.markers | length) - 50)} else {} end))')

# --- Build system ---
HAS_MAKEFILE=false
TARGETS="[]"
# Makefiles on stdin: the files they include by a literal name, tracked ones only
# in a repository. Paths are relative to the root, where make runs.
included_makefiles() {
    local mk word
    while IFS= read -r mk; do
        awk '{ sub(/\r$/, ""); sub(/#.*/, "") }
             /^ *[-s]?include[ \t]/ { for (i = 2; i <= NF; i++) if ($i !~ /[$*?[]|^\/|(^|\/)\.\.\// ) print $i }' "$PROJECT_ROOT/$mk"
    done | while IFS= read -r word; do
        [ -f "$PROJECT_ROOT/$word" ] || continue
        [ "$IN_GIT" = false ] || git -C "$PROJECT_ROOT" --literal-pathspecs ls-files --error-unmatch -- "$word" &>/dev/null || continue
        printf '%s\n' "$word"
    done
}
for mf in GNUmakefile makefile Makefile; do
    if [ -f "$PROJECT_ROOT/$mf" ]; then
        HAS_MAKEFILE=true
        first=$(printf '%s\n' "$mf" | included_makefiles)
        second=$([ -z "$first" ] || printf '%s\n' "$first" | included_makefiles)
        TARGETS=$(printf '%s\n' "$mf" "$first" "$second" | grep . | sort -u | while IFS= read -r mk; do
                grep -hE '^[A-Za-z0-9][A-Za-z0-9_./%-]*([[:space:]]+[A-Za-z0-9_./%-]+)*[[:space:]]*:([^=:]|:[^=:]|:?$)' "$PROJECT_ROOT/$mk" 2>/dev/null
            done | sed 's/:.*//' | tr -s ' \t' '\n' | grep -v '%' | grep -v '^$' | sort -u \
            | jq -R . | jq -s . 2>/dev/null || echo "[]")
        break
    fi
done

# --- Tool availability (extended for PR2a/PR2b — Skills Arch v1.3) ---
tools_json() {
    local result="{}" dirs dir bin found
    # A tool may stand beside the manifest that asks for it, at the root or below.
    dirs=$(echo "$LANGUAGES" | jq -r '.[].markers[]' | awk '{ if (!sub(/\/[^\/]*$/, "")) next; if (!seen[$0]++) print }')
    # project-linter is ktn-linter's old name: reported so /lint can fall back on
    # it when ktn-linter is absent, never preferred to it.
    for tool in ktn-linter project-linter eslint ruff golangci-lint cargo-clippy rubocop phpstan ktlint swiftlint luacheck shellcheck hadolint clang-tidy mypy tsc prettier wrangler psql postgres; do
        local safe_name
        safe_name=$(echo "$tool" | tr '-' '_')
        found=""
        command -v "$tool" &>/dev/null && found=1
        while [ -z "$found" ] && IFS= read -r dir; do
            for bin in node_modules/.bin vendor/bin .venv/bin; do
                [ -x "$PROJECT_ROOT/$dir/$bin/$tool" ] && found=1
            done
        done <<EOF2
.
$dirs
EOF2
        if [ -n "$found" ]; then
            result=$(echo "$result" | jq --arg k "$safe_name" '. + {($k): true}')
        else
            result=$(echo "$result" | jq --arg k "$safe_name" '. + {($k): false}')
        fi
    done
    if [ -f "$PROJECT_ROOT/package.json" ] && jq -e '.dependencies.react // .devDependencies.react' "$PROJECT_ROOT/package.json" &>/dev/null; then
        result=$(echo "$result" | jq '. + {react: true}')
    else
        result=$(echo "$result" | jq '. + {react: false}')
    fi
    if { [ -f "$PROJECT_ROOT/package.json" ] && jq -e '.dependencies["@playwright/test"] // .devDependencies["@playwright/test"]' "$PROJECT_ROOT/package.json" &>/dev/null; } \
       || [ -f "$PROJECT_ROOT/playwright.config.ts" ] || [ -f "$PROJECT_ROOT/playwright.config.js" ]; then
        result=$(echo "$result" | jq '. + {playwright: true}')
    else
        result=$(echo "$result" | jq '. + {playwright: false}')
    fi
    if [ -f "$PROJECT_ROOT/wrangler.toml" ] || command -v wrangler &>/dev/null; then
        result=$(echo "$result" | jq '. + {wrangler: true}')
    fi
    echo "$result"
}

# --- Facets (PR2a — Skills Architecture v1.3) ---
# WHY: the router conditions on cloud[]/container[]/k8s/os/ci/test_frameworks[]
# to dispatch cloud/container/k8s/CI specialists. Marker-first, binary fallback.
cloud_facet() {
    local result="[]"
    if [ -d "$PROJECT_ROOT/.aws" ] || [ -f "$PROJECT_ROOT/aws-cli.yml" ] || ls "$PROJECT_ROOT"/*.tf 2>/dev/null | xargs grep -l 'provider "aws"' &>/dev/null; then
        result=$(echo "$result" | jq '. + ["aws"]')
    fi
    if [ -d "$PROJECT_ROOT/.gcp" ] || ls "$PROJECT_ROOT"/*.tf 2>/dev/null | xargs grep -l 'provider "google"' &>/dev/null; then
        result=$(echo "$result" | jq '. + ["gcp"]')
    fi
    if [ -d "$PROJECT_ROOT/.azure" ] || ls "$PROJECT_ROOT"/*.tf 2>/dev/null | xargs grep -l 'provider "azurerm"' &>/dev/null; then
        result=$(echo "$result" | jq '. + ["azure"]')
    fi
    if [ -f "$PROJECT_ROOT/wrangler.toml" ]; then
        result=$(echo "$result" | jq '. + ["cloudflare"]')
    fi
    echo "$result"
}

container_facet() {
    local result="[]"
    if [ -f "$PROJECT_ROOT/Dockerfile" ] || [ -f "$PROJECT_ROOT/docker-compose.yml" ] || [ -f "$PROJECT_ROOT/compose.yml" ]; then
        result=$(echo "$result" | jq '. + ["docker"]')
    fi
    if [ -f "$PROJECT_ROOT/Containerfile" ]; then
        result=$(echo "$result" | jq '. + ["podman"]')
    fi
    echo "$result"
}

k8s_facet() {
    if [ -d "$PROJECT_ROOT/k8s" ] || [ -d "$PROJECT_ROOT/manifests" ] \
       || [ -f "$PROJECT_ROOT/Chart.yaml" ] || [ -f "$PROJECT_ROOT/kustomization.yaml" ]; then
        echo "true"
    else
        echo "false"
    fi
}

os_facet() {
    case "$OSTYPE" in
        darwin*)        echo "macos" ;;
        linux-gnu*)     echo "linux" ;;
        msys*|cygwin*)  echo "windows" ;;
        *)              echo "unknown" ;;
    esac
}

ci_facet() {
    if [ -d "$PROJECT_ROOT/.github/workflows" ]; then echo "github"
    elif [ -f "$PROJECT_ROOT/.gitlab-ci.yml" ]; then echo "gitlab"
    elif [ -f "$PROJECT_ROOT/.circleci/config.yml" ]; then echo "circleci"
    elif [ -f "$PROJECT_ROOT/azure-pipelines.yml" ]; then echo "azure-devops"
    else echo "none"
    fi
}

test_frameworks_facet() {
    local result="[]"
    if [ -f "$PROJECT_ROOT/package.json" ]; then
        jq -e '.dependencies["@playwright/test"] // .devDependencies["@playwright/test"]' "$PROJECT_ROOT/package.json" &>/dev/null \
            && result=$(echo "$result" | jq '. + ["playwright"]')
        jq -e '.dependencies.jest // .devDependencies.jest' "$PROJECT_ROOT/package.json" &>/dev/null \
            && result=$(echo "$result" | jq '. + ["jest"]')
        jq -e '.dependencies.vitest // .devDependencies.vitest' "$PROJECT_ROOT/package.json" &>/dev/null \
            && result=$(echo "$result" | jq '. + ["vitest"]')
    fi
    if [ -f "$PROJECT_ROOT/pytest.ini" ] || { [ -d "$PROJECT_ROOT/tests" ] && grep -rql 'pytest' "$PROJECT_ROOT/tests" 2>/dev/null; }; then
        result=$(echo "$result" | jq '. + ["pytest"]')
    fi
    echo "$result"
}

TOOLS=$(tools_json)
CLOUD=$(cloud_facet)
CONTAINER=$(container_facet)
K8S=$(k8s_facet)
OS_NAME=$(os_facet)
CI=$(ci_facet)
TEST_FRAMEWORKS=$(test_frameworks_facet)

# --- Project type ---
PROJECT_TYPE="code"
if [ -f "$PROJECT_ROOT/main.tf" ] || [ -f "$PROJECT_ROOT/terragrunt.hcl" ]; then
    PROJECT_TYPE="iac"
elif [ "$(echo "$LANGUAGES" | jq length)" = "0" ]; then
    PROJECT_TYPE="none"
fi

# --- Output JSON ---
jq -n \
    --argjson languages "$LANGUAGES" \
    --argjson has_makefile "$HAS_MAKEFILE" \
    --argjson targets "$TARGETS" \
    --argjson tools "$TOOLS" \
    --argjson cloud "$CLOUD" \
    --argjson container "$CONTAINER" \
    --argjson k8s "$K8S" \
    --arg os "$OS_NAME" \
    --arg ci "$CI" \
    --argjson test_frameworks "$TEST_FRAMEWORKS" \
    --arg project_root "$PROJECT_ROOT" \
    --arg project_type "$PROJECT_TYPE" \
    '{
        languages: $languages,
        build_system: {makefile: $has_makefile, targets: $targets},
        tools: $tools,
        cloud: $cloud,
        container: $container,
        k8s: $k8s,
        os: $os,
        ci: $ci,
        test_frameworks: $test_frameworks,
        project_root: $project_root,
        project_type: $project_type
    }'
