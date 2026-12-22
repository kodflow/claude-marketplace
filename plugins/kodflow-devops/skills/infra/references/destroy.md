# Destroy (--destroy)

Terraform or OpenTofu:

1. Initialise as in `terraform.md`, Plan, step 1. Remove a former `tfplan.destroy`, then `<tool> plan -destroy -input=false -no-color -out=tfplan.destroy` (in a Terragrunt unit, an absolute path in every step), its output in a private file as in `terraform.md`, Plan, step 3: never shown, and read on a failure with the block named there only.
2. Show the plan summary of `SKILL.md` for `tfplan.destroy`. The plan failed, or the summary exits 1: stop, ask nothing, apply nothing, go to step 6. No resource to delete: nothing to destroy, the same.
3. List the stateful resources it removes: databases, buckets, volumes, keys.
4. AskUserQuestion, always, `--auto-approve` included: name the environment and the number of resources.
5. Apply that saved plan only, as in `terraform.md`, Apply, steps 3 to 6, with `tfplan.destroy` in place of `tfplan`: background, log, exit code kept, never retried. A saved plan is applied without a prompt, so the question of step 4 is the only confirmation, and `-auto-approve` adds nothing.
6. Delete `tfplan.destroy`, on every way out.

Terragrunt: `terragrunt.md`.
