# Terraform, OpenTofu and Terragrunt workflows

Versions checked: Terragrunt 1.2.4, Terraform 1.17.3, 2026-12-21.

Contents: Detection · Init · Plan · Apply · Documentation. Terragrunt: `references/terragrunt.md`. Destroy: `references/destroy.md`. Secrets: `references/secrets.md`. Reading a plan: `references/plan-review.md`.

`<tool>` below is the detected binary. Inside one Terragrunt unit it is `terragrunt run --`.

## Detection

- Terragrunt: a `terragrunt.hcl` in the directory. Use `references/terragrunt.md` for `--all`. Inside one unit, run every command through Terragrunt, which chooses the binary, fetches the module and passes the inputs: `terragrunt run -- plan -input=false -out=<absolute path>/tfplan`, then `terragrunt run -- apply -input=false <absolute path>/tfplan`. Terragrunt initialises by itself: skip the init steps. Remove that plan file like any other.
- OpenTofu: a `.opentofu-version`, a `*.tofu` file, a CI job that calls `tofu`, or only `tofu` installed. Otherwise Terraform. `*.tf` and `.terraform-version` do not tell them apart (the second belongs to tfenv).
- Backend, modules and their dependencies: read them from the `.tf` and `.hcl` files.

## Init (--init)

`<tool> init -input=false`. It honours `.terraform.lock.hcl` and adds missing entries. `init -upgrade` runs only when the user asks to upgrade providers; then put `git diff -- .terraform.lock.hcl` in the report.

## Plan (--plan)

1. When `.terraform` does not exist, or a backend is configured and `.terraform/terraform.tfstate` does not (`--validate` initialises without the backend): `<tool> init -input=false -lockfile=readonly`. It fails when the lock file lacks an entry: show the message and ask before running `<tool> init -input=false`.
2. Before the plan, run the secret check of `references/secrets.md`.
3. `<tool> plan -input=false -out=tfplan`. In a Terragrunt unit `tfplan` is the absolute path of Detection, here and in every step below: the tool runs in another folder.
4. Run the plan summary of `SKILL.md` on `tfplan`. On exit 1, stop: there is no plan to apply.
5. Read the lines against `references/plan-review.md`. Flag the sensitive ones: `aws_iam_*`, `vault_*_secret*`, `*_password*`, `*_token*`.
6. Give the plan file's path and the next command, `/infra --apply`.

The plan file holds sensitive values in clear text: never print it, never paste `show -json`.

## Apply (--apply)

`apply` is outside `allowed-tools`: it goes through the user's permission mode.

1. A `tfplan` must exist and be current. Without one: plan first. Apply without a plan is blocked.
2. Ask with AskUserQuestion: "Apply these changes?" with the summary. `--auto-approve` skips this question, except for an environment whose `require_approval` is true. A saved plan is applied without a prompt, so this question is the only confirmation, and `-auto-approve` has no effect on it.
3. Run in the background (`run_in_background: true`), with `<scratch>` a new directory from `mktemp -d`:

```bash
<tool> apply -input=false -no-color tfplan > "<scratch>/apply.log" 2>&1; rc=$?; echo "exit=$rc" >> "<scratch>/apply.log"; exit $rc
```

4. When `Monitor` is available, follow the log:
   `tail -f "<scratch>/apply.log" | grep --line-buffered -E '(: (Creating|Modifying|Destroying|Creation complete|Modifications complete|Destruction complete)|^Error|^Apply complete|^exit=)'`.
   Otherwise run the command of step 5 when the task ends.
5. Never read or show the raw log: the text of a provider error can hold a credential. On `exit=` other than 0, show only what failed and where, with
   `grep -E '(^|(terraform|tofu): )(Error: |  (with|on) )|^(Apply complete|exit=)' "<scratch>/apply.log"`,
   and give the path of the log to the user, who reads it and deletes it. Never retry the apply; make a new plan.
6. On success, report the totals and delete `<scratch>`. Delete `tfplan` on every way out.

## Documentation (--docs)

For each directory holding `.terraform-docs.yml`: `terraform-docs --config .terraform-docs.yml .`. Check with `terraform-docs --config .terraform-docs.yml --output-check .`: without a path the command prints its help and exits 0.

## Configuration (`.infra.yml`, optional)

```yaml
default_tool: terragrunt
modules_path: terraform/_modules
validation:
  tflint: true
  trivy: true
  checkov: false
environments:
  production:
    require_approval: true
    backend: consul
  staging:
    require_approval: false
    backend: local
```
