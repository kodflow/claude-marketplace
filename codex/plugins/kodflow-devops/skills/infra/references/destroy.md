# Destroy (--destroy)

Terraform or OpenTofu:

1. `<tool> plan -destroy -input=false -out=tfplan.destroy`.
2. Show the summary with `plan-summary.sh tfplan.destroy --tool <tool>`.
3. List the stateful resources it removes: databases, buckets, volumes, keys.
4. AskUserQuestion, always, `--auto-approve` included: name the environment and the number of resources.
5. Apply that saved plan only, outside the skill's `allowed-tools`: `<tool> apply -input=false tfplan.destroy`. A saved plan is applied without a prompt, so the question of step 4 is the only confirmation, and `-auto-approve` adds nothing.
6. Delete `tfplan.destroy`, on every way out.

Terragrunt: `terragrunt.md`.
