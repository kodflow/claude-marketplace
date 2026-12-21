---
name: infra
description: 'Infrastructure automation with Terraform/Terragrunt. Dispatches to DevOps specialist
  agents for cloud-specific analysis. Use when for Terraform, OpenTofu or Terragrunt work:
  planning a change, reading a plan critically, validating, or documenting modules.'
metadata:
  short-description: Infrastructure automation with Terraform/Terragrunt
  generated-from: plugins/*/skills/infra
  argument-hint: --init | --plan | --apply | --destroy | --validate | --docs [--module <path>]
    [--all] [--environment <name>]
---
> Paths below are rooted at `${CODEX_HOME:-$HOME/.codex}/plugins/cache/kodflow/kodflow-devops/0.0.0-rc240e0f8ae9c`, where Codex installs this plugin. If that directory is missing, the plugin root is the directory two levels above this SKILL.md.


# /infra - Infrastructure Automation (Terraform, OpenTofu, Terragrunt)

Use the library-documentation tool and the library-documentation tool for provider documentation, cloud API references and HashiCorp tools.

Steps: peek at the state, validate, plan, apply, document. The tool is the detected binary (`terraform`, `tofu` or `terragrunt`); the commands use `<tool>`.

## Arguments

| Pattern | Action |
|---------|--------|
| `--init` | Initialize providers and modules |
| `--plan` | Generate and review the execution plan |
| `--apply` | Apply the saved plan (never without one) |
| `--destroy` | Destroy infrastructure, always with confirmation |
| `--validate` | Format, validate, tflint, security scan |
| `--docs` | Generate documentation with terraform-docs |
| `--help` | Print this table |
| `--module <path>` | Target one module |
| `--all` | Every unit (Terragrunt `run --all`) |
| `--environment <name>` | Environment of `.infra.yml`; one with `require_approval` is always confirmed |
| `--auto-approve` | Skip the apply question; never for destroy |
| `--dry-run` | Show the commands without running them |

## Report

End with one list: tool, module, backend, counts of create, update, replace and delete, replacements, sensitive changes, scan results, next command.

## Module Reference

| Step | Read |
|------|------|
| Detection, init, plan, apply, docs | `terraform.md` |
| Terragrunt `--all` | `references/terragrunt.md` |
| Reading a plan | `references/plan-review.md` |
| Destroy | `references/destroy.md` |
| Secrets | `references/secrets.md` |
| Specialist dispatch | `agents.md` |
| Validation suite and safety guards | `validate.md` |

## Routing

1. Detection: `terraform.md`.
2. Dispatch: read `agents.md`, one message, one Agent call per row that applies, read-only. The main thread runs plan and apply itself.
3. `--validate`: `validate.md`. `--plan`, `--apply`, `--init`, `--docs`: `terraform.md`. `--destroy`: `references/destroy.md`.

## Writing in the repository

If the main thread may not write in this repository (kodflow-hooks refuses with [motif:root], or the session context says that code in a repository goes to a subagent, in whatever language), do not retry. Hand the exact text, the file names and the commands to the running subagent of the epic, or dispatch one with its own worktree. The text goes in the pull request of the change it explains; only a text with no change under way gets its own. Otherwise write directly, on a branch.
