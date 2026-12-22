# Infrastructure validation

## Validation (--validate)

Run in this order, with `<tool>` as in `SKILL.md`. The validation corrects nothing: it reports.

1. Format: `<tool> fmt -check -recursive`. In a Terragrunt unit: `terragrunt hcl fmt --check`; it reads no `.tf` file, so also check the module it fetched, as in step 4, with `terraform` or `tofu`: `fmt -check -recursive`. A file to format fails this step: name it and go on.
2. Initialise, every time: `<tool> init -backend=false -input=false -lockfile=readonly`. When the lock file lacks an entry, show the message and ask. In a Terragrunt unit, skip this step.
3. Validate: `<tool> validate`.
4. `tflint --config .tflint.hcl`. Without that file, `tflint` with its defaults; a config that enables the recommended `terraform` plugin preset is the usual one. In a Terragrunt unit, steps 4 to 6 run in the module it fetched, after step 3: `terragrunt exec --in-download-dir -- tflint --config <absolute path>/.tflint.hcl` (no `--config` without that file), and the same for the other commands.
5. Security scan: `trivy config --severity HIGH,CRITICAL --exit-code 1 .`. Keep `tfsec .` only when the project has a `.tfsec` configuration or a CI job that runs it.
6. Optional: `checkov -d . --framework terraform`.

A finding of the scan fails the validation: never add `--soft-fail` or `--exit-code 0`.

At the end, when files need formatting, offer the correction apart, and run it only after a yes: `<tool> fmt -recursive`, or `terragrunt hcl fmt` in a Terragrunt unit. Correct the source of a module, never the copy that Terragrunt fetched.

## Safety guards

| Action | Guard |
|--------|-------|
| Destroy | ALWAYS requires confirmation |
| Apply without plan | BLOCKED |
| Apply to an environment with `require_approval` | Requires `--environment <name>` and a confirmation, even with `--auto-approve` |
| Sensitive resource changes | Warning + review |
| State manipulation | BLOCKED (manual only) |

Apply, destroy, import and state commands are left out of the skill's
`allowed-tools` on purpose: they go through the user's permission mode.

### Blocked commands

- `terraform state rm`
- `terraform state mv`
- `terraform import`
- `terraform force-unlock`
- a destroy without a saved plan that was shown: `terragrunt destroy --non-interactive`, `terragrunt run --all --non-interactive -- destroy`

The same commands with `tofu` are blocked too.
