# Reading a plan

Run the plan summary of `SKILL.md`. It prints actions, addresses, attribute names and output names, never a value. Never run `<tool> show -json` where the output reaches the conversation: it prints sensitive values in clear text, and so does the plan file itself.

| Signal | Why it matters | What to do |
|---|---|---|
| `replace` on a stateful type (database, volume, bucket, key) | Data is destroyed and rebuilt | Stop. Name the attribute that forces it (`forced by:`), propose `create_before_destroy` or a data migration, ask before going on |
| `delete` and `create` of the same type, with no `moved from:` | Likely a rename | Propose a `moved` block and plan again |
| A change nobody wrote | Drift: the real infrastructure moved | Run `<tool> plan -refresh-only`, show it apart, ask which side wins |
| IAM, security group or public exposure | Widens who can reach or do what | Show these changes apart from the rest |
| A provider or module version changes in the same plan | Two reviews in one | Split it: plan the version change alone first |
| `known after apply` on a name or a count | The result cannot be read before the apply | Say it cannot be reviewed |
| `import` or `move` | The infrastructure stays, the state changes | Check that the address and the object are the intended ones |
| `output` | Another project or unit may read it | Name who reads it before the apply |
| More than 20 resources | Too much to read as one | Ask whether to target (`-target`) or split by module |

A `reason: replace_because_tainted` line means a resource was tainted by hand: ask whether that is intended.

Keep the plan file out of git (`git check-ignore -q tfplan`; if it is not ignored, say so and do not stage it) and delete it after the apply.
