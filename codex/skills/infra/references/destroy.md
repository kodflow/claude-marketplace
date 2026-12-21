# Destroy (--destroy)

Terraform or OpenTofu:

1. Initialise as in `terraform.md`, Plan, step 1. Then `<tool> plan -destroy -input=false -out=tfplan.destroy`.
2. Show the plan summary of `SKILL.md` for `tfplan.destroy`.
3. List the stateful resources it removes: databases, buckets, volumes, keys.
4. AskUserQuestion, always, `--auto-approve` included: name the environment and the number of resources.
5. Apply that saved plan only, as in `terraform.md`, Apply, steps 3 to 6, with `tfplan.destroy` in place of `tfplan`: background, log, exit code kept, never retried. A saved plan is applied without a prompt, so the question of step 4 is the only confirmation, and `-auto-approve` adds nothing.
6. Delete `tfplan.destroy`, on every way out.

Terragrunt: `terragrunt.md`.
