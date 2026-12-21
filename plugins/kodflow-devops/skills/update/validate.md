# Post-Update Validation

## What the script never does

- It never writes `~/.claude/settings.json`: hooks come from the plugins, and the
  user's settings belong to the user. Only the copy under
  `.devcontainer/images/.claude/` is refreshed, in a container.
- It deletes nothing. A retired item (the `codacy` and `taskmaster` MCP entries,
  `.taskmaster/`) is listed with the command that removes it. Show the list;
  run a command only when the user asks for it.
- It installs no plugin. It refreshes the enabled ones that
  `claude plugin list --json` shows from the kodflow marketplace.
- It copies a knowledge-base document only when it is absent, or when its
  `verified` date is older than the template's. `docs/learned/`
  is never touched. `reindex.py` then rebuilds the index.
- It keeps a document with no date to compare. When it differs from the template,
  the output names it: relay the names. `reindex.py` is a tool, not a document,
  and is refreshed whenever it differs.
- It keeps a `devcontainer.json` that differs from the template and prints the
  difference. Show it; the user decides what to take over.

A run that ends with `Update incomplete` exits non-zero: relay the failed downloads,
the components that could not be written and the plugins that could not be
refreshed, and never report it as a success.

---

## Phase 7.0: Script Validation

**Goal:** Validate that all scripts referenced in hooks exist.

```yaml
validate_workflow:
  1_extract:
    action: "Extract all script paths from hooks"
    tool: jq
    pattern: ".hooks | .. | .command? // empty"

  2_verify:
    action: "Verify that each script exists"
    for_each: script_path
    check: "[ -f $script_path ]"

  3_report:
    on_missing: "List missing scripts with fix suggestion"
    on_success: "All scripts validated"
```

**Implementation:**

```bash
validate_hook_scripts() {
    local settings_file="$HOME/.claude/settings.json"
    local scripts_dir="$HOME/.claude/scripts"
    local missing_count=0

    if [ ! -f "$settings_file" ]; then
        echo "  ⚠ No settings.json to validate"
        return 0
    fi

    # Extract all script paths from hooks
    local scripts
    scripts=$(jq -r '.hooks | .. | .command? // empty' "$settings_file" 2>/dev/null \
        | grep -oE '$HOME/.claude/scripts/[^ "]+' \
        | sed 's/ .*//' \
        | sort -u)

    if [ -z "$scripts" ]; then
        echo "  ⚠ No hook scripts found in settings.json"
        return 0
    fi

    echo "  Validating hook scripts..."

    # Use while read for zsh compatibility (for x in $VAR breaks in zsh)
    echo "$scripts" | while IFS= read -r script_path; do
        [ -z "$script_path" ] && continue
        local script_name=$(basename "$script_path")

        if [ -f "$script_path" ]; then
            echo "    ✓ $script_name"
        else
            echo "    ✗ $script_name (MISSING)"
            missing_count=$((missing_count + 1))
        fi
    done

    if [ $missing_count -gt 0 ]; then
        echo ""
        echo "  ⚠ $missing_count missing script(s) detected!"
        echo "  → Run: /kodflow-devops:update --component hooks"
        return 1
    fi

    echo "  ✓ All hook scripts validated"
    return 0
}
```

---

## Guardrails (ABSOLUTE)

| Action | Status | Reason |
|--------|--------|--------|
| Per-file curl instead of tarball | **FORBIDDEN** | Use git tarball (1 API call) |
| Add CLI flags for profile | **FORBIDDEN** | Auto-detect only, no flags |
| Overwrite protected paths | **FORBIDDEN** | inventory/, terragrunt.hcl, .env*, CLAUDE.md, etc. |
| Write without validation | **FORBIDDEN** | Corruption risk |
| Non-official source | **FORBIDDEN** | Security |
| Write `~/.claude/settings.json` | **FORBIDDEN** | It belongs to the user; hooks come from the plugins |
| Delete a retired item unasked | **FORBIDDEN** | List it with the command that removes it |
| Install a plugin | **FORBIDDEN** | Refresh the enabled ones only |
| Go on with a source whose download failed | **FORBIDDEN** | Nothing copied, no version file |
| Skip script validation | **FORBIDDEN** | Error detection MANDATORY |
| Skip profile detection | **FORBIDDEN** | Must auto-detect before sync |
| `for x in $VAR` pattern | **FORBIDDEN** | Breaks in zsh ($SHELL=zsh) |
| Inline execution without bash | **FORBIDDEN** | Always `bash /tmp/script.sh` |

---

## Affected files

**Updated by /update (devcontainer - always):**
```
.devcontainer/
├── docker-compose.yml            # Update devcontainer service
├── hooks/
│   ├── lifecycle/*.sh            # Delegation stubs
│   └── shared/utils.sh          # Shared utilities (host)
├── images/
│   ├── .p10k.zsh
│   ├── hooks/                    # Image-embedded hooks (real logic)
│   │   ├── shared/utils.sh
│   │   └── lifecycle/*.sh
│   └── .claude/
│       ├── scripts/*.sh            # 7 quality scripts; skills/agents/hooks: marketplace
│       └── settings.json
└── .template-version
```

**Updated by /update (infrastructure - if profile detected):**
```
modules/                          # Terraform modules
stacks/                           # Terragrunt stacks
ansible/                          # Roles and playbooks
packer/                           # Machine images
ci/                               # CI/CD pipelines
tests/                            # Terratest + Molecule
.infra-template-version           # Infrastructure version
```

**Protected paths (NEVER overwritten if they exist):**
```
inventory/                        # Ansible inventory (project-specific)
terragrunt.hcl                    # Root terragrunt config
.env*                             # Environment files
CLAUDE.md                         # Project documentation
AGENTS.md                         # Agent configuration
README.md                         # Project readme
Makefile                          # Build configuration
docs/                             # Documentation
```

**Also updated (container only):**
```
.devcontainer/
├── devcontainer.json      # Feature refs (GHCR): created when absent, never replaced
├── Dockerfile             # Image FROM reference
└── images/
    ├── mcp.json.tpl       # MCP server template
    └── mcp-fragments/     # MCP server fragments
```

---

## Complete script (reference)

**IMPORTANT: This script uses `#!/bin/bash`. Always write to a temp file and execute with `bash`:**
```bash
cat > /tmp/update-devcontainer.sh << 'SCRIPT'
# ... (script below) ...
SCRIPT
bash /tmp/update-devcontainer.sh && rm -f /tmp/update-devcontainer.sh
```

```bash
#!/bin/bash
# /update implementation - Git Tarball + Profile-Aware Sync
# Downloads full tarballs (1 API call per source) instead of per-file curl.
# Auto-detects infrastructure profile (modules/, stacks/, ansible/).
# NOTE: Must be executed with bash (not zsh) due to word splitting in for loops.

set -uo pipefail
set +H 2>/dev/null || true  # Disable bash history expansion

# Configuration
DEVCONTAINER_REPO="kodflow/devcontainer-template"
DEVCONTAINER_BRANCH="main"
INFRA_REPO="kodflow/infrastructure-template"
INFRA_BRANCH="main"
INFRA_COMPONENTS="modules stacks ansible packer ci tests"
PROTECTED_PATHS="inventory/ terragrunt.hcl .env CLAUDE.md AGENTS.md README.md Makefile docs/"

# ═══ Phase 1.0: Environment Detection ═══
detect_context() {
    if [ -f /.dockerenv ]; then
        CONTEXT="container"
        UPDATE_TARGET="/workspace/.devcontainer/images/.claude"
        echo "  Environment: Container"
    else
        CONTEXT="host"
        UPDATE_TARGET="$HOME/.claude"
        echo "  Environment: Host machine"
    fi
    [ -n "${DEVCONTAINER:-}" ] && echo "  (DevContainer env var detected)"
    echo "  Target: $UPDATE_TARGET"
}

# ═══ Phase 1.5: Profile Detection ═══
detect_profile() {
    PROFILE="devcontainer"
    INFRA_DIRS_FOUND=""
    for dir in modules stacks ansible; do
        if [ -d "$dir/" ]; then
            INFRA_DIRS_FOUND="${INFRA_DIRS_FOUND} $dir"
            PROFILE="infrastructure"
        fi
    done
    echo "  Profile: $PROFILE"
    if [ "$PROFILE" = "infrastructure" ]; then
        echo "  Infrastructure dirs:$INFRA_DIRS_FOUND"
        echo "  Sources: devcontainer-template + infrastructure-template"
    else
        echo "  Source: devcontainer-template only"
    fi
}

# ═══ Download & Extract Tarball (1 API call) ═══
download_tarball() {
    local tarball_url="$1"
    local label="$2"
    local tmp_dir=$(mktemp -d)
    local tmp_tar="${tmp_dir}/template.tar.gz"

    echo "  Downloading $label tarball..."
    local http_code
    http_code=$(curl -sL -w "%{http_code}" -o "$tmp_tar" "$tarball_url")

    if [ "$http_code" != "200" ]; then
        echo "  ✗ $label download failed (HTTP $http_code)"
        rm -rf "$tmp_dir"
        return 1
    fi

    if [ ! -s "$tmp_tar" ]; then
        echo "  ✗ $label tarball is empty"
        rm -rf "$tmp_dir"
        return 1
    fi

    if ! tar xzf "$tmp_tar" --strip-components=1 -C "$tmp_dir"; then
        echo "  ✗ $label extraction failed"
        rm -rf "$tmp_dir"
        return 1
    fi
    rm -f "$tmp_tar"

    EXTRACT_DIR="$tmp_dir"

    echo "  ✓ $label downloaded and extracted"
    return 0
}

# ═══ Protected path check (for infra sync) ═══
is_protected() {
    local file_path="$1"
    for protected in $PROTECTED_PATHS; do
        case "$file_path" in
            "$protected"*) return 0 ;;
            */"$protected") return 0 ;;
        esac
        local bn
        bn=$(basename "$file_path")
        if [ "$bn" = "$protected" ]; then
            return 0
        fi
    done
    return 1
}

# ═══ Report one devcontainer component, and count it for the version file ═══
DC_COMPARED=0
component_done() {
    DC_COMPARED=$((DC_COMPARED + 1))
    echo "  ✓ $1"
}

# ═══ Report one component that could not be written: the run ends incomplete ═══
FAILED_COMPONENTS=""
component_failed() {
    FAILED_COMPONENTS="$FAILED_COMPONENTS${FAILED_COMPONENTS:+, }$1"
    echo "  ✗ $1 could not be written"
}

# ═══ `verified` date of a document's frontmatter (empty when it has none) ═══
verified_of() {
    local d
    d=$(awk '{ sub(/\r$/, "") }
        NR == 1 && $0 != "---" { exit }
        NR > 1 && $0 == "---" { exit }
        /^verified:/ { gsub(/["\047]/, "", $2); print $2; exit }' "$1" 2>/dev/null)
    case "$d" in
        [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) echo "$d" ;;
    esac
}

# ═══ Knowledge base index ═══
# reindex.py also rewrites the frontmatter of every document it reads. It runs on
# a copy and only the two index files come back, so no document changes.
# -L: a linked document is copied, never written through its link.
rebuild_docs_index() {
    local docs="$1" copy
    if ! command -v python3 >/dev/null 2>&1; then
        echo "  ⚠ docs: python3 absent, index not rebuilt"
        return 0
    fi
    copy=$(mktemp -d) || return 0
    if cp -RLp "$docs/." "$copy/" \
        && chmod -R u+w "$copy" \
        && python3 "$docs/reindex.py" "$copy" >/dev/null 2>&1 \
        && jq --arg root "$docs" '.root = $root' "$copy/INDEX.json" > "$copy/INDEX.json.new" \
        && [ -f "$copy/INDEX.md" ]; then
        if cp -f "$copy/INDEX.json.new" "$docs/INDEX.json" \
            && cp -f "$copy/INDEX.md" "$docs/INDEX.md"; then
            echo "  ✓ docs index rebuilt"
        else
            component_failed "docs index"
        fi
    else
        echo "  ⚠ docs: index not rebuilt — run: python3 $(printf '%q %q' "$docs/reindex.py" "$docs")"
    fi
    rm -rf "$copy"
}

# ═══ Knowledge base: add what is absent, refresh what is older ═══
sync_docs() {
    local from="$1" to="$2"
    local file rel theirs ours undated=""
    local copied=0 kept=0 failed=0

    while IFS= read -r -d '' file; do
        rel="${file#"$from"/}"
        case "$rel" in
            learned/*|.*|*/.*) continue ;;
        esac
        if [ "$rel" = "reindex.py" ] && ! cmp -s "$file" "$to/$rel"; then
            : # a tool, not a document: refreshed whenever it differs
        elif [ -e "$to/$rel" ] || [ -L "$to/$rel" ]; then
            theirs=$(verified_of "$file")
            ours=$(verified_of "$to/$rel")
            if [ -z "$theirs" ] || [ -z "$ours" ] || [[ ! "$ours" < "$theirs" ]]; then
                kept=$((kept + 1))
                if [ -z "$theirs" ] || [ -z "$ours" ]; then
                    case "$rel" in
                        INDEX.json|INDEX.md) ;; # rebuilt below
                        *) cmp -s "$file" "$to/$rel" || undated="$undated${undated:+, }$rel" ;;
                    esac
                fi
                continue
            fi
        fi
        if mkdir -p "$(dirname "$to/$rel")" && cp -f "$file" "$to/$rel"; then
            copied=$((copied + 1))
        else
            failed=$((failed + 1))
        fi
    done < <(find "$from" -type f -print0 2>/dev/null)

    if [ "$failed" -gt 0 ]; then
        component_failed "docs ($failed file(s))"
    else
        component_done "docs ($copied copied, $kept kept)"
    fi
    if [ -n "$undated" ]; then
        echo "  ⚠ docs: kept although different, no date to compare: $undated"
    fi

    if [ -f "$to/reindex.py" ]; then
        rebuild_docs_index "$to"
    fi
}

# ═══ Plugins: refresh the enabled ones, install nothing ═══
# A refresh that fails makes the run incomplete. The version files do not depend
# on it: they stamp the template, not the plugins.
FAILED_PLUGINS=""
refresh_plugins() {
    # Skills, agents and lifecycle hooks come from the kodflow marketplace, not
    # from the tarball. A copy under ~/.claude would run beside its plugin twin.
    if ! command -v claude >/dev/null 2>&1; then
        echo "  ⚠ plugins: claude CLI absent — skills, agents and hooks not refreshed"
        return 0
    fi

    local list ids id failed="" count=0
    if ! list=$(claude plugin list --json 2>/dev/null </dev/null) || [ -z "$list" ] \
       || ! ids=$(printf '%s' "$list" | jq -r \
            '.[] | select(.enabled == true and (.id | endswith("@kodflow"))) | .id' 2>/dev/null); then
        echo "  ⚠ plugins: \`claude plugin list --json\` could not be read — nothing refreshed"
        FAILED_PLUGINS=" (the list could not be read)"
        return 0
    fi
    if [ -z "$ids" ]; then
        echo "  ⚠ plugins: none enabled from the kodflow marketplace — to install one:"
        echo "     claude plugin marketplace add https://github.com/kodflow/claude-marketplace.git"
        echo "     claude plugin install kodflow-workflow@kodflow"
        return 0
    fi

    claude plugin marketplace update kodflow >/dev/null 2>&1 </dev/null || failed=" marketplace"
    while IFS= read -r id; do
        if claude plugin update "$id" >/dev/null 2>&1 </dev/null; then
            count=$((count + 1))
        else
            failed="$failed $id"
        fi
    done < <(printf '%s\n' "$ids" | sort -u)

    if [ -z "$failed" ]; then
        echo "  ✓ plugins ($count refreshed)"
    else
        echo "  ✗ plugins: refresh failed for:$failed (offline?) — run: claude plugin update <name>@kodflow"
        FAILED_PLUGINS="$failed"
    fi
}

# ═══ devcontainer.json: created when absent, never replaced ═══
compare_devcontainer_json() {
    local theirs="$1" ours=".devcontainer/devcontainer.json"
    if [ ! -f "$ours" ]; then
        if cp "$theirs" "$ours"; then
            component_done "devcontainer.json (created from template)"
        else
            component_failed "devcontainer.json"
        fi
    elif cmp -s "$ours" "$theirs"; then
        component_done "devcontainer.json (same as template)"
    else
        DC_COMPARED=$((DC_COMPARED + 1))
        echo "  ⚠ devcontainer.json differs from the template: kept as it is. Difference (- project, + template):"
        diff -u "$ours" "$theirs" | sed 's/^/     /'
    fi
}

# ═══ Retired items: listed, never removed ═══
list_retired() {
    local mcp="$HOME/.claude/mcp.json" server found="" q
    if [ -f "$mcp" ] && command -v jq >/dev/null 2>&1; then
        q=$(printf '%q' "$mcp")
        for server in codacy taskmaster; do
            if jq -e ".mcpServers.$server" "$mcp" >/dev/null 2>&1; then
                found="yes"
                echo "  - MCP server $server in $mcp. To remove it:"
                echo "      cp -p $q $q.before-$server && jq 'del(.mcpServers.$server)' $q.before-$server > $q"
            fi
        done
    fi
    if [ -d ".taskmaster" ]; then
        found="yes"
        echo "  - $PWD/.taskmaster (may hold task data). To remove it:"
        echo "      rm -r $(printf '%q' "$PWD/.taskmaster")"
    fi
    [ -n "$found" ] || echo "  none"
}

# ═══ Safe glob copy (avoids set -e failures on empty globs) ═══
safe_glob_copy() {
    local pattern="$1" dest="$2" make_exec="${3:-}"
    local dir=$(dirname "$pattern")
    local glob=$(basename "$pattern")
    local failed=0
    while IFS= read -r -d '' f; do
        cp -f "$f" "$dest/" || failed=1
        [ "$make_exec" = "+x" ] && chmod +x "$dest/$(basename "$f")"
    done < <(find "$dir" -maxdepth 1 -name "$glob" -type f -print0 2>/dev/null)
    return "$failed"
}

# ═══ Apply devcontainer components from tarball ═══
apply_devcontainer_tarball() {
    local src="$DEVCONTAINER_EXTRACT_DIR"

    # Quality scripts (the git pre-commit gate)
    if [ -d "$src/.devcontainer/images/.claude/scripts" ]; then
        mkdir -p "$UPDATE_TARGET/scripts"
        if safe_glob_copy "$src/.devcontainer/images/.claude/scripts/*.sh" "$UPDATE_TARGET/scripts" "+x"; then
            component_done "hooks (quality scripts)"
        else
            component_failed "hooks (quality scripts)"
        fi
    fi

    # Copies left by a pre-marketplace template shadow their plugin twins, but
    # ~/.claude/commands and ~/.claude/agents may also hold files the user wrote.
    # Nothing is deleted: the copies are listed, and the user decides.
    local legacy
    for legacy in "$UPDATE_TARGET/commands" "$UPDATE_TARGET/agents"; do
        if [ -d "$legacy" ] && [ -n "$(ls -A "$legacy" 2>/dev/null)" ]; then
            echo "  ⚠ $legacy holds $(find "$legacy" -type f | wc -l | tr -d ' ') file(s) that predate the marketplace;"
            echo "     the plugins ship the same names — review, then remove what is not yours to keep"
        fi
    done

    # Lifecycle stubs (container only)
    if [ "$CONTEXT" = "container" ] && [ -d "$src/.devcontainer/hooks/lifecycle" ]; then
        mkdir -p ".devcontainer/hooks/lifecycle"
        if safe_glob_copy "$src/.devcontainer/hooks/lifecycle/*.sh" ".devcontainer/hooks/lifecycle" "+x"; then
            component_done "lifecycle"
        else
            component_failed "lifecycle"
        fi
    fi

    # Image-embedded hooks (container only)
    if [ "$CONTEXT" = "container" ] && [ -d "$src/.devcontainer/images/hooks" ]; then
        mkdir -p ".devcontainer/images/hooks/shared" ".devcontainer/images/hooks/lifecycle"
        if [ -f "$src/.devcontainer/images/hooks/shared/utils.sh" ]; then
            if cp -f "$src/.devcontainer/images/hooks/shared/utils.sh" ".devcontainer/images/hooks/shared/utils.sh"; then
                chmod +x ".devcontainer/images/hooks/shared/utils.sh"
            else
                component_failed "image-hooks (shared/utils.sh)"
            fi
        fi
        if safe_glob_copy "$src/.devcontainer/images/hooks/lifecycle/*.sh" ".devcontainer/images/hooks/lifecycle" "+x"; then
            component_done "image-hooks"
        else
            component_failed "image-hooks"
        fi
    fi

    # Shared utils (container only)
    if [ "$CONTEXT" = "container" ] && [ -f "$src/.devcontainer/hooks/shared/utils.sh" ]; then
        mkdir -p ".devcontainer/hooks/shared"
        if cp -f "$src/.devcontainer/hooks/shared/utils.sh" ".devcontainer/hooks/shared/utils.sh"; then
            component_done "shared-utils"
        else
            component_failed "shared-utils"
        fi
    fi

    # p10k (container only)
    if [ "$CONTEXT" = "container" ] && [ -f "$src/.devcontainer/images/.p10k.zsh" ]; then
        if cp -f "$src/.devcontainer/images/.p10k.zsh" ".devcontainer/images/.p10k.zsh"; then
            component_done "p10k"
        else
            component_failed "p10k"
        fi
    fi

    # settings.json (container only: on a host it is the user's own file)
    if [ "$CONTEXT" = "container" ] && [ -f "$src/.devcontainer/images/.claude/settings.json" ]; then
        if cp -f "$src/.devcontainer/images/.claude/settings.json" "$UPDATE_TARGET/settings.json"; then
            component_done "settings"
        else
            component_failed "settings"
        fi
    fi

    # MCP template (container only)
    if [ "$CONTEXT" = "container" ] && [ -f "$src/.devcontainer/images/mcp.json.tpl" ]; then
        mkdir -p ".devcontainer/images"
        if cp -f "$src/.devcontainer/images/mcp.json.tpl" ".devcontainer/images/mcp.json.tpl"; then
            component_done "mcp-template"
        else
            component_failed "mcp-template"
        fi
    fi

    # MCP fragments (container only)
    if [ "$CONTEXT" = "container" ] && [ -d "$src/.devcontainer/images/mcp-fragments" ]; then
        mkdir -p ".devcontainer/images/mcp-fragments"
        if safe_glob_copy "$src/.devcontainer/images/mcp-fragments/*.json" ".devcontainer/images/mcp-fragments"; then
            component_done "mcp-fragments"
        else
            component_failed "mcp-fragments"
        fi
    fi

    # Design patterns docs
    if [ -d "$src/.devcontainer/images/.claude/docs" ]; then
        sync_docs "$src/.devcontainer/images/.claude/docs" "$UPDATE_TARGET/docs"
    fi

    # Templates
    if [ -d "$src/.devcontainer/images/.claude/templates" ]; then
        mkdir -p "$UPDATE_TARGET/templates"
        if cp -rf "$src/.devcontainer/images/.claude/templates/"* "$UPDATE_TARGET/templates/"; then
            component_done "templates"
        else
            component_failed "templates"
        fi
    fi

    # devcontainer.json (container only)
    if [ "$CONTEXT" = "container" ] && [ -f "$src/.devcontainer/devcontainer.json" ]; then
        compare_devcontainer_json "$src/.devcontainer/devcontainer.json"
    fi

    # Dockerfile (container only)
    if [ "$CONTEXT" = "container" ] && [ -f "$src/.devcontainer/Dockerfile" ]; then
        if cp -f "$src/.devcontainer/Dockerfile" ".devcontainer/Dockerfile"; then
            component_done "Dockerfile"
        else
            component_failed "Dockerfile"
        fi
    fi

    # docker-compose.yml (container only)
    if [ "$CONTEXT" = "container" ]; then
        update_compose_from_tarball "$src"
    fi
}

# ═══ Compose merge from tarball ═══
update_compose_from_tarball() {
    local src="$1"
    local compose_file=".devcontainer/docker-compose.yml"
    local template_compose="$src/.devcontainer/docker-compose.yml"

    if [ ! -f "$template_compose" ]; then
        return 0
    fi

    if [ ! -f "$compose_file" ]; then
        if cp "$template_compose" "$compose_file"; then
            component_done "compose (created from template)"
        else
            component_failed "compose"
        fi
        return 0
    fi

    local temp_services=$(mktemp --suffix=.yaml)
    local temp_volumes=$(mktemp --suffix=.yaml)
    local temp_networks=$(mktemp --suffix=.yaml)
    local backup_file="${compose_file}.backup"
    local merged=1
    if ! cp "$compose_file" "$backup_file"; then
        rm -f "$temp_services" "$temp_volumes" "$temp_networks"
        component_failed "compose"
        return 0
    fi

    # Extract custom services, volumes, and networks. One step that fails would
    # lose what the user added, so it restores the backup.
    yq '.services | to_entries | map(select(.key != "devcontainer")) | from_entries' \
        "$compose_file" > "$temp_services" || merged=0
    yq '.volumes // {}' "$compose_file" > "$temp_volumes" || merged=0
    yq '.networks // {}' "$compose_file" > "$temp_networks" || merged=0

    cp "$template_compose" "$compose_file" || merged=0

    # Merge back custom services
    if [ -s "$temp_services" ] && [ "$(yq '. | length' "$temp_services")" != "0" ]; then
        yq -i ".services *= load(\"$temp_services\")" "$compose_file" || merged=0
    fi

    # Merge back custom volumes
    if [ -s "$temp_volumes" ] && [ "$(yq '. | length' "$temp_volumes")" != "0" ]; then
        yq -i ".volumes *= load(\"$temp_volumes\")" "$compose_file" || merged=0
    fi

    # Merge back custom networks
    if [ -s "$temp_networks" ] && [ "$(yq '. | length' "$temp_networks")" != "0" ]; then
        yq -i ".networks *= load(\"$temp_networks\")" "$compose_file" || merged=0
    fi

    rm -f "$temp_services" "$temp_volumes" "$temp_networks"

    if [ "$merged" = 1 ] && [ -s "$compose_file" ] && yq '.services.devcontainer' "$compose_file" > /dev/null 2>&1; then
        rm -f "$backup_file"
        component_done "compose (devcontainer replaced, custom preserved)"
    else
        mv "$backup_file" "$compose_file"
        component_failed "compose (merge failed, your file is restored)"
    fi
}

# ═══ Apply infrastructure components with protected paths ═══
apply_infra_tarball() {
    if [ "$PROFILE" != "infrastructure" ]; then
        return 0
    fi

    local src="$INFRA_EXTRACT_DIR"
    local synced=0
    local skipped=0
    INFRA_COMPARED=0

    echo "  Infrastructure components:"
    for component in $INFRA_COMPONENTS; do
        [ ! -d "$src/$component" ] && continue

        local comp_count=0 comp_failed=0
        while IFS= read -r -d '' src_file; do
            local rel_path="${src_file#$src/}"

            # Always skip protected paths (prevents restoring deleted files)
            if is_protected "$rel_path"; then
                skipped=$((skipped + 1))
                continue
            fi

            mkdir -p "$(dirname "$rel_path")"
            if ! cp -f "$src_file" "$rel_path"; then
                echo "    ✗ $rel_path could not be written"
                comp_failed=$((comp_failed + 1))
                continue
            fi
            synced=$((synced + 1))
            comp_count=$((comp_count + 1))

            case "$rel_path" in
                *.sh) chmod +x "$rel_path" ;;
            esac
        done < <(find "$src/$component" -type f -print0 2>/dev/null)

        INFRA_COMPARED=$((INFRA_COMPARED + 1))
        if [ "$comp_failed" -gt 0 ]; then
            component_failed "$component/ ($comp_failed file(s))"
        else
            echo "    ✓ $component/ ($comp_count files)"
        fi
    done

    if [ "$INFRA_COMPARED" -eq 0 ]; then
        echo "    infrastructure-template ships no component, nothing to sync"
        return 0
    fi

    echo "  Synced: $synced files, Protected: $skipped skipped"
}

# ═══ Script validation (Phase 7.0) ═══
validate_hook_scripts() {
    local settings_file="$HOME/.claude/settings.json"
    local missing_count=0

    if [ ! -f "$settings_file" ]; then
        echo "  ⚠ No settings.json to validate"
        return 0
    fi

    local scripts
    scripts=$(jq -r '.hooks | .. | .command? // empty' "$settings_file" 2>/dev/null \
        | grep -oE '$HOME/.claude/scripts/[^ "]+' \
        | sed 's/ .*//' | sort -u)

    if [ -z "$scripts" ]; then
        echo "  ⚠ No hook scripts found"
        return 0
    fi

    echo "  Validating hook scripts..."
    while IFS= read -r script_path; do
        [ -z "$script_path" ] && continue
        local script_name=$(basename "$script_path")
        if [ -f "$script_path" ]; then
            echo "    ✓ $script_name"
        else
            echo "    ✗ $script_name (MISSING)"
            missing_count=$((missing_count + 1))
        fi
    done <<< "$scripts"

    if [ $missing_count -gt 0 ]; then
        echo "  ⚠ $missing_count missing script(s)!"
        return 1
    fi

    echo "  ✓ All scripts validated"
    return 0
}

# ═══════════════════════════════════════════════
#   MAIN EXECUTION
# ═══════════════════════════════════════════════

# Cleanup temp directories on exit (normal or error)
CLEANUP_DIRS=""
cleanup() {
    for d in $CLEANUP_DIRS; do
        rm -rf "$d" 2>/dev/null
    done
}
trap cleanup EXIT

echo "═══════════════════════════════════════════════"
echo "  /update - DevContainer Environment Update"
echo "═══════════════════════════════════════════════"
echo ""

# Phase 1.0: Environment Detection
echo "Phase 1.0: Environment Detection"
detect_context
echo ""

# Phase 1.5: Profile Detection
echo "Phase 1.5: Profile Detection"
detect_profile
echo ""

# Phase 3.0: Download tarballs
echo "Phase 3.0: Download (git tarball)"
DEVCONTAINER_TARBALL="https://api.github.com/repos/$DEVCONTAINER_REPO/tarball/$DEVCONTAINER_BRANCH"
FAILED_SOURCES=""
DEVCONTAINER_EXTRACT_DIR=""
INFRA_EXTRACT_DIR=""
INFRA_COMPARED=0
EXTRACT_DIR=""
if download_tarball "$DEVCONTAINER_TARBALL" "devcontainer-template" && [ -d "$EXTRACT_DIR/.devcontainer" ]; then
    DEVCONTAINER_EXTRACT_DIR="$EXTRACT_DIR"
    CLEANUP_DIRS="$DEVCONTAINER_EXTRACT_DIR"
else
    if [ -n "$EXTRACT_DIR" ]; then
        rm -rf "$EXTRACT_DIR"
        echo "  ✗ devcontainer-template holds no .devcontainer/"
    fi
    FAILED_SOURCES=" $DEVCONTAINER_REPO"
fi

if [ "$PROFILE" = "infrastructure" ]; then
    INFRA_TARBALL="https://api.github.com/repos/$INFRA_REPO/tarball/$INFRA_BRANCH"
    if download_tarball "$INFRA_TARBALL" "infrastructure-template"; then
        INFRA_EXTRACT_DIR="$EXTRACT_DIR"
        CLEANUP_DIRS="$CLEANUP_DIRS $INFRA_EXTRACT_DIR"
    else
        FAILED_SOURCES="$FAILED_SOURCES $INFRA_REPO"
    fi
fi
echo ""

# Phase 4.0: Extract & Apply
echo "Phase 4.0: Apply devcontainer components"
refresh_plugins
if [ -n "$DEVCONTAINER_EXTRACT_DIR" ]; then
    apply_devcontainer_tarball
else
    echo "  ✗ devcontainer-template not usable: nothing copied"
fi

# Migration: old full hooks to delegation stubs
if [ "$CONTEXT" = "container" ] && [ -n "$DEVCONTAINER_EXTRACT_DIR" ]; then
    for hook in onCreate postCreate postStart postAttach updateContent; do
        hook_file=".devcontainer/hooks/lifecycle/${hook}.sh"
        if [ -f "$hook_file" ] && ! grep -q "Delegation stub" "$hook_file"; then
            src_stub="$DEVCONTAINER_EXTRACT_DIR/.devcontainer/hooks/lifecycle/${hook}.sh"
            if [ -f "$src_stub" ]; then
                if cp -f "$src_stub" "$hook_file"; then
                    chmod +x "$hook_file"
                    echo "  Migrated ${hook}.sh to delegation stub"
                else
                    component_failed "lifecycle (${hook}.sh)"
                fi
            fi
        fi
    done
fi

# Infrastructure components
if [ "$PROFILE" = "infrastructure" ]; then
    echo ""
    echo "Phase 4.1: Apply infrastructure components"
    if [ -n "$INFRA_EXTRACT_DIR" ]; then
        apply_infra_tarball
    else
        echo "  ✗ infrastructure-template not downloaded: nothing copied"
    fi
fi
echo ""

# Phase 7.0: Validate hook scripts
echo "Phase 7.0: Validating hook scripts..."
validate_hook_scripts
echo ""

# Version tracking (use git ls-remote for commit SHA). A version file is written
# only for a source with at least one component compared or copied, and never
# after a failed write: the stamp would claim a version that is not there.
echo "Updating version files..."
DC_COMMIT=""
DATE=$(date -u +%Y-%m-%dT%H:%M:%SZ)

if [ -n "$FAILED_COMPONENTS" ]; then
    echo "  version files not written: a component could not be written"
elif [ "$DC_COMPARED" -gt 0 ]; then
    DC_COMMIT=$(git ls-remote "https://github.com/$DEVCONTAINER_REPO.git" "$DEVCONTAINER_BRANCH" | cut -c1-7)
    VERSION_FILE="$UPDATE_TARGET/.template-version"
    [ "$CONTEXT" = "container" ] && VERSION_FILE=".devcontainer/.template-version"
    if echo "{\"commit\": \"$DC_COMMIT\", \"updated\": \"$DATE\"}" > "$VERSION_FILE"; then
        echo "  ✓ .template-version ($DC_COMMIT)"
    else
        component_failed ".template-version"
    fi
else
    echo "  .template-version not written: no component compared"
fi

if [ -n "$FAILED_COMPONENTS" ]; then
    :
elif [ "$INFRA_COMPARED" -gt 0 ]; then
    INFRA_COMMIT=$(git ls-remote "https://github.com/$INFRA_REPO.git" "$INFRA_BRANCH" | cut -c1-7)
    echo "{\"commit\": \"$INFRA_COMMIT\", \"updated\": \"$DATE\"}" > .infra-template-version \
        && echo "  ✓ .infra-template-version ($INFRA_COMMIT)" \
        || component_failed ".infra-template-version"
elif [ "$PROFILE" = "infrastructure" ]; then
    echo "  .infra-template-version not written: no component compared"
fi

# .coderabbit.yaml and .coderabbit.local.yaml are NOT template files and are
# never touched here: kodflow/post-commit's enforce renders .coderabbit.yaml
# from the repository's own .coderabbit.local.yaml and a central part, and
# deleting it would only make the next enforce run open the same pull request.

echo ""
echo "Retired items, for you to review (nothing was removed):"
list_retired

# Temp directories cleaned up automatically by trap EXIT

echo ""
echo "═══════════════════════════════════════════════"
if [ -z "$FAILED_SOURCES$FAILED_COMPONENTS$FAILED_PLUGINS" ]; then
    echo "  ✓ Update complete"
fi
if [ -n "$FAILED_SOURCES" ]; then
    echo "  ✗ Update incomplete — download failed:$FAILED_SOURCES"
fi
if [ -n "$FAILED_COMPONENTS" ]; then
    echo "  ✗ Update incomplete — not written: $FAILED_COMPONENTS"
fi
if [ -n "$FAILED_PLUGINS" ]; then
    echo "  ✗ Update incomplete — plugins not refreshed:$FAILED_PLUGINS"
fi
echo "  Profile: $PROFILE"
echo "  Method: git tarball"
if [ "$PROFILE" = "infrastructure" ]; then
    echo "  Sources: $DEVCONTAINER_REPO + $INFRA_REPO"
else
    echo "  Source: $DEVCONTAINER_REPO"
fi
echo "  Version: ${DC_COMMIT:-unchanged}"
echo "═══════════════════════════════════════════════"
[ -z "$FAILED_SOURCES$FAILED_COMPONENTS$FAILED_PLUGINS" ]
```

---

## Phase 7.5: Feature Staleness Re-verification

**Confirms Phase 4.5 actually closed the gap. Silent on success; loud on
persistent drift so a forgotten PR or broken push surfaces immediately.**

```yaml
staleness_reverification:
  trigger: "Always when STALE_FEATURES was non-empty at Phase 2.5"

  template_mode_rules:
    - "Expect the bump branch to exist locally and all bumps to be committed"
    - "Exit 1 if the staleness set did NOT shrink to zero (bump script crashed)"

  downstream_mode_rules:
    - "Re-run the GHCR digest check — if the local pin uses a floating tag (:1),
      the digest should now match the just-pulled one. Mismatch → warn but do
      not fail (BuildKit prune is best-effort)."

  implementation:
    - "Re-source detect_feature_staleness from detect.md Phase 2.5"
    - "Compare before/after set sizes"
    - "Append one line to the consolidated report"
```

**Implementation:**

```bash
reverify_feature_staleness() {
    [ -z "${STALE_FEATURES_BEFORE:-${STALE_FEATURES:-}}" ] && return 0
    local before
    before=$(echo "${STALE_FEATURES_BEFORE:-${STALE_FEATURES}}" | grep -c . || true)
    detect_feature_staleness
    local after
    after=$(echo "${STALE_FEATURES:-}" | grep -c . || true)

    if [ "$after" -eq 0 ]; then
        echo "  Staleness re-check: PASS (${before} → 0)"
    else
        case "${REPO_MODE:-downstream}" in
          template)
            echo "  Staleness re-check: FAIL (${before} → ${after}) — bump or push likely broken"
            return 1
            ;;
          *)
            echo "  Staleness re-check: WARN (${before} → ${after}) — rebuild may still be needed"
            ;;
        esac
    fi
}
```
