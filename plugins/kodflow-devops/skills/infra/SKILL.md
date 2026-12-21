---
name: infra
description: Infrastructure automation with Terraform/Terragrunt. Dispatches to DevOps specialist
  agents for cloud-specific analysis.
when_to_use: 'Use for Terraform, OpenTofu or Terragrunt work: planning a change, reading a
  plan critically, validating, or documenting modules.'
argument-hint: --init | --plan | --apply | --validate | --docs [--module <path>]
model: inherit
effort: medium
allowed-tools:
- Read(**/*)
- Glob(**/*)
- mcp__context7__*
- Grep(**/*)
- Write(**/*)
- Edit(**/*)
- Bash(terraform fmt:*)
- Bash(terraform validate:*)
- Bash(terraform init:*)
- Bash(terraform plan:*)
- Bash(terraform show:*)
- Bash(terraform output:*)
- Bash(terraform version:*)
- Bash(tofu fmt:*)
- Bash(tofu validate:*)
- Bash(tofu init:*)
- Bash(tofu plan:*)
- Bash(tofu show:*)
- Bash(tofu output:*)
- Bash(tofu version:*)
- Bash(terragrunt run --all plan:*)
- Bash(terragrunt dag graph:*)
- Bash(tflint:*)
- Bash(tfsec:*)
- Bash(trivy config:*)
- Bash(checkov:*)
- Bash(terraform-docs:*)
- Bash(op item list:*)
- Bash(bash "${CLAUDE_PLUGIN_ROOT}"/skills/_shared/scripts/route-agent.sh:*)
- Bash(bash "${CLAUDE_PLUGIN_ROOT}"/skills/_shared/scripts/team-mode-primitives.sh:*)
- Bash(git status:*)
- Bash(git diff:*)
- Task(*)
- AskUserQuestion(*)
---

# /infra - Infrastructure Automation (Terraform/Terragrunt)

## CONTEXT7 (RECOMMENDED)

Use `mcp__context7__resolve-library-id` + `mcp__context7__query-docs` to:
- Fetch Terraform provider documentation for resource configuration
- Verify cloud service API references (AWS, GCP, Azure)
- Check HashiCorp tool documentation (Vault, Consul, Nomad)

---

## Overview

Automates Terraform and Terragrunt workflows with RLM patterns:

- **Peek** - Analyze infrastructure state before changes
- **Validate** - Run tflint, tfsec, and terraform validate
- **Plan** - Generate and review execution plan
- **Apply** - Apply changes with safety checks
- **Docs** - Generate documentation with terraform-docs

---

## Arguments

| Pattern | Action |
|---------|--------|
| `--init` | Initialize Terraform/Terragrunt |
| `--plan` | Generate execution plan |
| `--apply` | Apply changes (requires plan) |
| `--destroy` | Destroy infrastructure (with confirmation) |
| `--validate` | Run all validations (tflint, tfsec, validate) |
| `--docs` | Generate documentation |
| `--help` | Show help |

### Options

| Option | Description |
|--------|-------------|
| `--module <path>` | Target specific module |
| `--all` | Run on all modules (Terragrunt `run --all`) |
| `--auto-approve` | Skip interactive approval |
| `--dry-run` | Show what would be done |

---

## --help

```
═══════════════════════════════════════════════════════════════
  /infra - Infrastructure Automation (Terraform/Terragrunt)
═══════════════════════════════════════════════════════════════

Usage: /infra <action> [options]

Actions:
  --init          Initialize providers and modules
  --plan          Generate and review execution plan
  --apply         Apply infrastructure changes
  --destroy       Destroy infrastructure (with confirmation)
  --validate      Run validation suite (tflint, tfsec, validate)
  --docs          Generate documentation with terraform-docs

Options:
  --module <path> Target specific module directory
  --all           Apply to all modules (Terragrunt run --all)
  --auto-approve  Skip interactive approval (use with caution)
  --dry-run       Show what would be done without executing

RLM Patterns:
  1. Peek      - Check current state
  2. Validate  - Run all checks
  3. Plan      - Generate plan
  4. Apply     - Execute changes
  5. Docs      - Update documentation

Examples:
  /infra --validate                    # Validate all
  /infra --plan --module terraform/k8s # Plan specific module
  /infra --apply --all                 # Plan every unit, then apply those plans
  /infra --docs                        # Generate all docs

Safety:
  - Never auto-approve destroy
  - Always validate before apply
  - Review plan output before proceeding

═══════════════════════════════════════════════════════════════
```

---

## Module Reference

| Action | Module |
|--------|--------|
| Detection, plan, apply, docs, Terragrunt | Read `terraform.md` |
| Agent dispatch & skill integration | Read `agents.md` |
| Validation suite & safety guards | Read `validate.md` |

---

## Execution Mode Detection (Agent Teams)

Before Phase 1.5 (agent dispatch), run
`bash "${CLAUDE_PLUGIN_ROOT}"/skills/_shared/scripts/team-mode-primitives.sh`: it prints the mode.
Only when it answers `TEAMS_TMUX` or `TEAMS_INPROCESS`, read `../_shared/team-mode.md`.
Then branch:

- `TEAMS_TMUX` / `TEAMS_INPROCESS` → **TEAMS cloud dispatch** (below)
- `SUBAGENTS` → legacy specialist dispatch in `agents.md` (unchanged)

### TEAMS cloud dispatch

Lead: `devops-orchestrator`. Spawn cloud specialists only for clouds detected in the repo (via `.tf` provider scan). Up to 4 teammates:

```text
TaskCreate × N (where N ≤ 5, only for present clouds):
  cloud-hashicorp   → using devops-specialist-hashicorp   (if vault/consul/nomad detected)
```

### Cloud routing (PR7 — Skills Architecture v1.3)

```bash
# apply goes to the infrastructure specialist, and to the Kubernetes one when
# the profile has k8s: true (_shared/routing-table.jsonl)
bash "${CLAUDE_PLUGIN_ROOT}"/skills/_shared/scripts/route-agent.sh --skill /infra --phase apply --profile .claude/state/profile.json
# Prints the Agent-tool arguments (subagent_type, resolved_model, effort) per specialist.
```

Each task embeds a task-contract v1 block:
- `access_mode: "read-only"` for plan/validate operations (default)
- `access_mode: "write"` with explicit `owned_paths` for apply operations (user confirmation required)

Wait for all teammates (timeout: 300s per teammate, 600s total) → aggregate plan outputs → Phase 4.0 validation. Token ceiling ≤ 2x (cloud ops are IO-bound). If a teammate fails to report within timeout, proceed with partial results and log a warning.

---

## Routing

1. **Phase 1.0** Detection: Refer to `terraform.md` for tool/backend detection
2. **Phase 1.5** Agent Dispatch: Refer to `agents.md` for parallel specialist dispatch
3. **Phase 2.0** Secret Discovery: Refer to `terraform.md` for 1Password integration
4. **--validate**: Refer to `validate.md` for validation suite
5. **--plan / --apply / --docs**: Refer to `terraform.md` for workflows
6. **Safety guards**: Refer to `validate.md` for blocked commands
