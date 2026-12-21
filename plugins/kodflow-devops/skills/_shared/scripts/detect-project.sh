#!/bin/bash
# ============================================================================
# detect-project.sh - Detect project languages, build system, tools in 1 call
# Usage: detect-project.sh [project_dir]
# Exit 0 = always (fail-open)
#
# Replaces 19 sequential marker checks with 1 script call.
# Used by: /lint, /init, /warmup, /docs, /do, /audit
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

# --- Language detection via markers ---
LANGUAGES="[]"
add_lang() {
    local name="$1" marker="$2" primary="$3"
    LANGUAGES=$(echo "$LANGUAGES" | jq --arg n "$name" --arg m "$marker" --argjson p "$primary" \
        '. + [{"name": $n, "marker": $m, "primary": $p}]')
}

FIRST=true
check_marker() {
    local name="$1" marker="$2"
    if [ -f "$PROJECT_ROOT/$marker" ]; then
        if [ "$FIRST" = true ]; then
            add_lang "$name" "$marker" true
            FIRST=false
        else
            add_lang "$name" "$marker" false
        fi
    fi
}

check_marker "go" "go.mod"
check_marker "rust" "Cargo.toml"
check_marker "nodejs" "package.json"
check_marker "python" "pyproject.toml"
[ -f "$PROJECT_ROOT/setup.py" ] && ! echo "$LANGUAGES" | jq -e '.[] | select(.name=="python")' &>/dev/null && add_lang "python" "setup.py" "$([[ "$FIRST" == true ]] && echo true || echo false)"
check_marker "java" "pom.xml"
[ -f "$PROJECT_ROOT/build.gradle" ] && ! echo "$LANGUAGES" | jq -e '.[] | select(.name=="java")' &>/dev/null && add_lang "java" "build.gradle" "$([[ "$FIRST" == true ]] && echo true || echo false)"
[ -f "$PROJECT_ROOT/build.gradle.kts" ] && ! echo "$LANGUAGES" | jq -e '.[] | select(.name=="kotlin")' &>/dev/null && add_lang "kotlin" "build.gradle.kts" "$([[ "$FIRST" == true ]] && echo true || echo false)"
# csproj uses glob - check with find instead of -f
if find "$PROJECT_ROOT" -maxdepth 1 -name "*.csproj" -print -quit 2>/dev/null | grep -q .; then
    if [ "$FIRST" = true ]; then add_lang "csharp" "*.csproj" true; FIRST=false
    else add_lang "csharp" "*.csproj" false; fi
fi
check_marker "ruby" "Gemfile"
check_marker "php" "composer.json"
check_marker "elixir" "mix.exs"
check_marker "dart" "pubspec.yaml"
check_marker "scala" "build.sbt"
check_marker "swift" "Package.swift"
check_marker "fortran" "fpm.toml"
check_marker "ada" "alire.toml"
check_marker "c_cpp" "CMakeLists.txt"

# Sub-check: TypeScript detection
if echo "$LANGUAGES" | jq -e '.[] | select(.name=="nodejs")' &>/dev/null; then
    if [ -f "$PROJECT_ROOT/tsconfig.json" ]; then
        add_lang "typescript" "tsconfig.json" false
    fi
fi

# No root marker: look for nested manifests, then fall back on extensions.
# FILES holds the tracked files (or a shallow listing outside git), without
# vendor/, node_modules/ and testdata/.
if [ "$(echo "$LANGUAGES" | jq length)" = "0" ]; then
    if git -C "$PROJECT_ROOT" rev-parse --is-inside-work-tree &>/dev/null; then
        FILES=$(git -C "$PROJECT_ROOT" -c core.quotepath=off ls-files 2>/dev/null)
    else
        FILES=$(cd "$PROJECT_ROOT" && find . -maxdepth 5 \( -name .git -o -name node_modules -o -name vendor -o -name testdata \) -prune -o -type f -print 2>/dev/null | sed 's|^\./||')
    fi
    FILES=$(echo "$FILES" | grep -vE '(^|/)(vendor|node_modules|testdata)/')

    # Manifests at most 4 folders deep, shallowest first.
    MANIFESTS=$(echo "$FILES" \
        | grep -E '(^|/)(go\.mod|Cargo\.toml|package\.json|pyproject\.toml|pom\.xml|CMakeLists\.txt)$' \
        | awk -F/ 'NF<=5 {print NF "\t" $0}' | sort -s -k1,1n | cut -f2-)
    FOUND=""
    for spec in "go:go.mod:\.go" "rust:Cargo.toml:\.rs" "nodejs:package.json:\.(js|jsx|ts|tsx|mjs|cjs)" \
                "python:pyproject.toml:\.py" "java:pom.xml:\.java" "c_cpp:CMakeLists.txt:\.(c|cc|cpp|cxx|h|hpp)"; do
        lang="${spec%%:*}"; rest="${spec#*:}"
        mfile="${rest%%:*}"; ext="${rest#*:}"
        marker=$(echo "$MANIFESTS" | grep -E "(^|/)${mfile//./\\.}\$" | head -1)
        [ -z "$marker" ] && continue
        count=$(echo "$FILES" | grep -cE "${ext}\$")
        FOUND="${FOUND}${count}	${lang}	${marker}
"
    done
    if [ -n "$FOUND" ]; then
        # Most tracked source files first: that language is primary.
        while IFS="	" read -r _ lang marker; do
            [ -z "$lang" ] && continue
            add_lang "$lang" "$marker" "$([[ "$FIRST" == true ]] && echo true || echo false)"
            FIRST=false
            if [ "$lang" = "nodejs" ] && echo "$FILES" | grep -qxF "$(dirname "$marker")/tsconfig.json" ; then
                add_lang "typescript" "$(dirname "$marker")/tsconfig.json" false
            fi
        done <<EOF2
$(printf '%s' "$FOUND" | sort -s -k1,1nr)
EOF2
    else
        for ext_lang in "lua:.lua" "perl:.pl" "r:.R" "pascal:.pas" "vbnet:.vb" "cobol:.cob" "fortran:.f90" "ada:.adb" "scala:.scala" "kotlin:.kt"; do
            lang="${ext_lang%%:*}"
            ext="${ext_lang#*:}"
            if [ "$(echo "$FILES" | grep -cE "${ext//./\\.}\$")" -ge 5 ]; then
                add_lang "$lang" "*${ext}" "$([[ "$FIRST" == true ]] && echo true || echo false)"
                FIRST=false
            fi
        done
    fi
fi

# --- Build system ---
HAS_MAKEFILE=false
TARGETS="[]"
for mf in Makefile GNUmakefile makefile; do
    if [ -f "$PROJECT_ROOT/$mf" ]; then
        HAS_MAKEFILE=true
        TARGETS=$(grep -E '^[A-Za-z0-9][A-Za-z0-9_./%-]*([[:space:]]+[A-Za-z0-9_./%-]+)*[[:space:]]*:([^=]|$)' "$PROJECT_ROOT/$mf" 2>/dev/null \
            | sed 's/:.*//' | tr -s ' \t' '\n' | grep -v '%' | grep -v '^$' | sort -u \
            | jq -R . | jq -s . 2>/dev/null || echo "[]")
        break
    fi
done

# --- Tool availability (extended for PR2a/PR2b — Skills Arch v1.3) ---
tools_json() {
    local result="{}"
    # project-linter is ktn-linter's old name: reported so /lint can fall back on
    # it when ktn-linter is absent, never preferred to it.
    for tool in ktn-linter project-linter eslint ruff golangci-lint cargo-clippy rubocop phpstan ktlint swiftlint luacheck shellcheck hadolint clang-tidy mypy tsc prettier wrangler psql postgres; do
        local safe_name
        safe_name=$(echo "$tool" | tr '-' '_')
        if command -v "$tool" &>/dev/null \
           || [ -x "$PROJECT_ROOT/node_modules/.bin/$tool" ] \
           || [ -x "$PROJECT_ROOT/vendor/bin/$tool" ] \
           || [ -x "$PROJECT_ROOT/.venv/bin/$tool" ]; then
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
