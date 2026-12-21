# Infrastructure validation

## Validation (--validate)

Run in this order, with `<tool>` the detected binary:

1. Format: `<tool> fmt -check -recursive`. Fix with `<tool> fmt -recursive`.
2. Validate: `<tool> validate`.
3. `tflint --config .tflint.hcl`. Without that file, `tflint` with its defaults; a config that enables the recommended `terraform` plugin preset is the usual one.
4. Security scan: `trivy config --severity HIGH,CRITICAL --exit-code 1 .`. Keep `tfsec .` only when the project has a `.tfsec` configuration or a CI job that runs it.
5. Optional: `checkov -d . --framework terraform`.

A finding of the scan fails the validation: never add `--soft-fail` or `--exit-code 0`.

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
- `terragrunt destroy --non-interactive`

The same commands with `tofu` are blocked too.
