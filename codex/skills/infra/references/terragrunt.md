# Terragrunt

Terragrunt 1.x commands. A release from before the CLI redesign has no `run --all`: check `terragrunt --version` and use `run-all` there, `graph-dependencies` for `dag graph`, `--terragrunt-parallelism` for `--parallelism`.

Every `--filter` given to the plan is given unchanged to the apply. `<dir>` is an absolute path, new and empty (`mktemp -d`). `run --all` goes through the user's permission mode.

## Summary of each unit

`--out-dir` writes one plan per unit, `<dir>/<unit>/tfplan.tfplan`, where `<unit>` is the path of the unit from the directory of the run. List them with `find "<dir>" -name tfplan.tfplan`, then for each one run the plan summary of `SKILL.md` on `<dir>/<unit>/tfplan.tfplan` with `--tool terragrunt --dir <unit>`. Exit 1 on one of them stops the apply.

## Output of a plan

A plan prints its values as well as saving them. Send the output of every `run --all … -- plan` below to a private file, `<scratch>` being another new directory from `mktemp -d`, outside `<dir>`:

```bash
terragrunt run --all --out-dir "<dir>" -- plan -no-color > "<scratch>/plan.log" 2>&1; rc=$?; echo "exit=$rc" >> "<scratch>/plan.log"; exit $rc
```

Never read or show this log. After every plan, this names the units whose dependency has no outputs yet, and those planned with `mock_outputs`, each with that dependency. It prints the two paths, absolute or relative, and a count, nothing else:

```bash
LC_ALL=C sed -nE -e '/(but detected no outputs|that has no outputs, (but mock outputs provided|resolving its outputs to an empty object))/!d' -e 's#^((.*([]:*"A-Z][[:space:]]+|")|[[:space:]]*)Config |(.*msg=")?([^"=]*[]:*A-Z] +)?[[:space:]]*)"?(\.{0,2}/[^"=]*\.hcl(\.json)?)"? is a dependency of "?(\.{0,2}/[^"=]*\.hcl(\.json)?)"? (but detected|that has) no outputs.*#\8 reads \6#p' -e t -e 's/.*/?/p' "<scratch>/plan.log" | LC_ALL=C sort | awk '$0 == "?" { n++; next } !seen[$0]++; END { if (n) print "not read: " n }'
```

`not read: <n>`: that many lines speak of missing outputs and their paths could not be read. Which units they name is not known: before any apply, give the user the path of the log and wait for the units they find in it.

Mocks merged with an existing state give no message: `grep -rnE --include='*.hcl' 'mock_outputs_merge_(strategy_with_state|with_state)' .` from the root of the configuration. Any value but `no_merge` or `false`: before any apply, tell the user which units can hold a mocked input that the log does not show.

On a failure, also run the block of `terraform.md`, Apply, step 4, on `plan.log`. A failure that a missing output does not explain, or a `not read` line: give the path of the log to the user, who reads it and deletes it. Otherwise delete `<scratch>`.

## Plan only (--plan --all)

`terragrunt run --all --out-dir <dir> -- plan`, its output in a file (above), then the summary of each unit (above): create, update, replace, destroy, and its changes to outputs.

## Apply (--apply --all)

Terragrunt adds `-auto-approve` to every `run --all apply`: the saved plans are the only review. It also asks its own yes or no question before the run, which gets no answer here: `--non-interactive` answers it, so pass it only after the AskUserQuestion of the step before.

1. Plan: `terragrunt run --all --out-dir <dir> -- plan`, its output in a file (above).
2. Review: the summary of each unit. Name the units whose plan has outdated inputs.
3. Outdated inputs, or a unit whose plan failed because a dependency has no outputs yet: ask nothing for the whole set and apply no plan of `<dir>`. Remove `<dir>`, run steps 1 to 6 on the dependencies alone (`--filter`, a new `<dir>`), then on the units that read them, until every unit is applied. Any other plan failure stops; a unit skipped because such a unit failed is not one.
4. Ask with AskUserQuestion: "Apply these plans to <N> units?" naming the number of units.
5. Apply: `terragrunt run --all --non-interactive --out-dir <dir> -- apply`, with `--parallelism 3` when units must not run all at once. Run it in the background with its log and its exit code, as in `terraform.md`, Apply, steps 3 to 5; the log goes outside `<dir>`.
6. Remove `<dir>` on every way out: applied, refused, a plan or an apply that failed, a unit without a saved plan. Its plan files hold configuration values in clear text.

Rules:
- A saved plan keeps the inputs it was made with. When the plan of a unit changes an output that another unit reads, or was made with `mock_outputs`, apply the dependency first, then plan, review and apply the dependent unit again.
- A unit that still has mocked inputs, or finds no outputs, after its dependencies were applied: stop and name the dependency block to correct. `skip_outputs = true` always returns the mocks.
- A unit without a saved plan stops the apply: plan again, never apply without `--out-dir`.

## Destroy (--destroy --all)

Terragrunt adds `-auto-approve` here too, and asks the same question: the saved destroy plans are the only review.

1. `terragrunt run --all --out-dir <dir> -- plan -destroy`, its output in a file (above).
2. Show what each unit would destroy (the summary of each unit, above), and the stateful resources among them.
3. AskUserQuestion, always, `--auto-approve` included: the number of units and resources.
4. After a yes only: `terragrunt run --all --non-interactive --out-dir <dir> -- apply`, in the background as above.
5. Remove `<dir>`, as in the apply.

## Dependency graph

`terragrunt dag graph`: show the dependency tree.
