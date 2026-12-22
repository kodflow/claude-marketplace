# Terraform, OpenTofu and Terragrunt workflows

Versions checked: Terragrunt 1.2.4, Terraform 1.17.3, 2026-12-21.

Contents: Detection · Init · Plan · Apply · Documentation. Terragrunt: `references/terragrunt.md`. Destroy: `references/destroy.md`. Secrets: `references/secrets.md`. Reading a plan: `references/plan-review.md`.

`<tool>` below is the detected binary. Inside one Terragrunt unit it is `terragrunt run --`.

## Detection

- Terragrunt: a `terragrunt.hcl` in the directory. Use `references/terragrunt.md` for `--all`. Inside one unit, run every command through Terragrunt, which chooses the binary, fetches the module and passes the inputs: `terragrunt run -- plan -input=false -out=<absolute path>/tfplan` (its output goes to a file: Plan, step 3), then `terragrunt run -- apply -input=false <absolute path>/tfplan`. Terragrunt initialises by itself: skip the init steps. Remove that plan file like any other.
- OpenTofu: a `.opentofu-version`, a `*.tofu` file, a CI job that calls `tofu`, or only `tofu` installed. Otherwise Terraform. `*.tf` and `.terraform-version` do not tell them apart (the second belongs to tfenv).
- Backend, modules and their dependencies: read them from the `.tf` and `.hcl` files.

## Init (--init)

`<tool> init -input=false`. It honours `.terraform.lock.hcl` and adds missing entries. `init -upgrade` runs only when the user asks to upgrade providers; then put `git diff -- .terraform.lock.hcl` in the report.

## Plan (--plan)

1. `<tool> init -input=false -lockfile=readonly`, every time: a new module or provider needs it. It fails when the lock file lacks an entry or the backend changed: show the message and ask before any other `init`.
2. Before the plan, run the secret check of `references/secrets.md`.
3. Remove a former `tfplan` first (`rm -f`), so that none is read as the new one, then plan with the output in a private file, with `<scratch>` a new directory from `mktemp -d`: `plan -out` also prints the plan, values included.

```bash
<tool> plan -input=false -no-color -out=tfplan > "<scratch>/plan.log" 2>&1; rc=$?; echo "exit=$rc" >> "<scratch>/plan.log"; exit $rc
```

   Never read or show this log. The command failed: there is no plan. Run the block of Apply, step 4, on `plan.log`, show what it prints, give the path of the log to the user, who reads the errors in it and deletes it, and stop. Otherwise delete `<scratch>`. In a Terragrunt unit `tfplan` is the absolute path of Detection, here and in every step below: the tool runs in another folder.
4. Run the plan summary of `SKILL.md` on `tfplan`. On exit 1, stop: there is no plan to apply.
5. Read the lines against `references/plan-review.md`. Flag the sensitive ones: `aws_iam_*`, `vault_*_secret*`, `*_password*`, `*_token*`.
6. Give the plan file's path and the next command, `/infra --apply`.

The plan file holds sensitive values in clear text: never print it, never paste `show -json`.

## Apply (--apply)

`apply` is outside `allowed-tools`: it goes through the user's permission mode.

1. A `tfplan` must exist and be current. Without one: plan first. Apply without a plan is blocked. Whoever made it, run the plan summary on it now and read it against `references/plan-review.md`, `--auto-approve` included. Exit 1: stop. Exit 0: nothing to apply, stop.
2. Ask with AskUserQuestion: "Apply these changes?" with the summary. `--auto-approve` skips this question, except for an environment whose `require_approval` is true, and for a plan that only deletes: that is a destroy. A saved plan is applied without a prompt, so this question is the only confirmation, and `-auto-approve` has no effect on it.
3. Run in the background (`run_in_background: true`), with `<scratch>` a new directory from `mktemp -d`:

```bash
<tool> apply -input=false -no-color tfplan > "<scratch>/apply.log" 2>&1; rc=$?; echo "exit=$rc" >> "<scratch>/apply.log"; exit $rc
```

4. Never read or show the raw log: the text of an error, its title included, can hold a credential. This prints the addresses (an instance key between brackets as `[...]`: it can hold one too), the places and the exit code only:

```bash
a='[a-z][A-Za-z0-9_-]*(\[[^]]*\])?(\.[A-Za-z_][A-Za-z0-9_-]*(\[[^]]*\])?)+'
p="^([0-9:.]+ [A-Z]+ +(\[[^]]*\] +)?(terraform|tofu): )?(│ )?(Error:|  with (${a}|provider\[[^]]*\])|  on [^ ]+ line [0-9]+|${a}: (Creat|Modif|Destr)[a-z]+( complete)?|Apply complete)|^exit=[0-9]+"
k='s/(\.[A-Za-z_][A-Za-z0-9_-]*)\[[^]]*\]/\1[...]/g'
grep -oE "$p" "<scratch>/apply.log" | sed -E "$k"
```

   With `Monitor`, follow the log with the same three assignments, then `tail -f "<scratch>/apply.log" | grep --line-buffered -oE "$p" | while IFS= read -r l; do printf '%s\n' "$l" | sed -E "$k"; done`. Otherwise run the block when the task ends.
5. On `exit=` other than 0, show what the block prints and give the path of the log to the user, who reads the errors in it and deletes it. Never retry the apply; make a new plan.
6. On success, report the totals of the plan summary and delete `<scratch>`. Delete `tfplan` on every way out.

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
