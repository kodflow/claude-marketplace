# Reading a plan

Run the plan summary of `SKILL.md`. It prints actions, addresses, attribute names (`changes:`, `unknown:`) and output names, never a value. A value that matters is read in the configuration; when it is not written there, say that this change cannot be reviewed. Never run `<tool> show -json` where the output reaches the conversation: it prints sensitive values in clear text, and so does the plan file itself.

| Signal | Why it matters | What to do |
|---|---|---|
| `replace` on a stateful type (database, volume, bucket, key) | Data is destroyed and rebuilt | Stop. Name the attribute that forces it (`forced by:`), propose `create_before_destroy` or a data migration, ask before going on |
| `delete` and `create` of the same type, with no `moved from:` | Likely a rename | Propose a `moved` block and plan again |
| A `drift` line, or a change nobody wrote | The real infrastructure moved | Run `<tool> plan -refresh-only -input=false -no-color -out=tfplan.drift` with its output in a private file, as in `terraform.md`, Plan, step 3. In a Terragrunt unit, `tfplan.drift` is an absolute path in every step. Show its plan summary apart, delete that file, ask which side wins |
| IAM, security group or public exposure | Widens who can reach or do what | Show these changes apart from the rest, with the attributes of `changes:` and what the configuration gives them |
| A provider or module version changes in the same plan | Two reviews in one | Split it: plan the version change alone first |
| `unknown:` holds a name or a count | The result cannot be read before the apply | Say it cannot be reviewed |
| `import` or `move` | The infrastructure stays, the state changes | Check that the address and the object are the intended ones: the summary prints no import id, read it in the `import` block |
| `action` | A provider runs an operation (a function, a restart), not described by the state | Name each one before the apply, with its `config` |
| `output` | Another project or unit may read it | Name who reads it before the apply |
| More than 20 resources | Too much to read as one | Ask whether to target (`-target`) or split by module |

A `reason: replace_because_tainted` line means a resource was tainted by hand: ask whether that is intended.

Keep the plan file out of git (`git check-ignore -q tfplan`; if it is not ignored, say so and do not stage it) and delete it after the apply.
