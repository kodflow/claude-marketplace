# Apply Changes

## Phase 4.0: Extract & Apply (From Tarball)

**Copy files from extracted tarballs to their destinations.
No per-file HTTP validation needed: the tarball is already validated.**

```yaml
extract_workflow:
  rule: "Copy from extracted tarball, validate non-empty"

  devcontainer_extract:
    strategy: "cp from extract dir to local paths"
    compose_strategy: "REPLACE devcontainer service, PRESERVE custom"

  infra_extract:
    strategy: "cp with protected path filtering"
    skip_protected: true
```

**Implementation:** run the complete script of `validate.md`. It removes nothing:
retired items are listed with the command that removes each.

### 5.7: Update devcontainer version file

The script writes `.template-version` (and `.infra-template-version` for the
infrastructure profile) only when at least one component of that source was
compared or copied and no write failed. A source whose download failed is skipped entirely: nothing
is copied from it and its version file stays as it was.

### 5.8: Cleanup temp directories

```bash
# Temp directories are cleaned up automatically by trap EXIT
# Registered via CLEANUP_DIRS during download phase
```

### 5.9: Consolidated report

Report only the components the script printed with a tick, and repeat its warnings,
the `devcontainer.json` difference and the retired items.

**Output (devcontainer only):**

```
═══════════════════════════════════════════════
  ✓ DevContainer updated successfully
═══════════════════════════════════════════════

  Profile : devcontainer
  Method  : git tarball (1 API call)
  Source  : kodflow/devcontainer-template
  Version : def5678

  Updated components:
    ✓ plugins        (enabled kodflow plugins)
    ✓ hooks          (7 quality scripts)
    ✓ lifecycle      (delegation stubs)
    ✓ image-hooks    (image-embedded hooks)
    ✓ shared-utils   (utils.sh)
    ✓ p10k           (powerlevel10k)
    ✓ settings       (settings.json, container only)
    ✓ compose        (devcontainer service)
    ✓ mcp-template   (mcp.json.tpl)
    ✓ mcp-fragments  (context7, project-linter)
    ✓ features       (devcontainer features, 25 languages)
    ✓ docs           (design patterns KB)
    ✓ templates      (project/docs templates)
    ✓ devcontainer   (feature refs)
    ✓ Dockerfile     (image FROM)
    ✓ vscode         (.vscode/settings.json)

═══════════════════════════════════════════════
```

**Output (infrastructure profile):**

```
═══════════════════════════════════════════════
  ✓ DevContainer updated successfully
═══════════════════════════════════════════════

  Profile : infrastructure
  Method  : git tarball (2 API calls)
  Sources :
    - kodflow/devcontainer-template (def5678)
    - kodflow/infrastructure-template (abc1234)

  DevContainer components:
    ✓ plugins, hooks, lifecycle
    ✓ image-hooks, shared-utils, p10k, settings
    ✓ compose

  Infrastructure components:
    ✓ modules/ (12 files)
    ✓ stacks/ (8 files)
    ✓ ansible/ (15 files)
    ✓ packer/ (4 files)
    ✓ ci/ (6 files)
    ✓ tests/ (9 files)
    Protected: 3 skipped (inventory/, terragrunt.hcl)

═══════════════════════════════════════════════
```
