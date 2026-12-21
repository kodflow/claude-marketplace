# Go Linting Gateway

> Invoked from SKILL.md when Go is detected with ktn-linter available.

## Prerequisites

1. Verify `go.mod` exists in the folder of the marker (the root, or each folder the detection lists; name in the report any folder left out)
2. Resolve the linter. `ktn-linter` first; `project-linter`, its old name, only
   when no `ktn-linter` exists (an old install), and then with its old `lint`
   subcommand:

```bash
KTN="" RUN=run
if [ -x ./builds/ktn-linter ]; then KTN=./builds/ktn-linter
elif [ -d ./cmd/ktn-linter ] && mkdir -p ./builds && go build -o ./builds/ktn-linter ./cmd/ktn-linter; then KTN=./builds/ktn-linter
elif command -v ktn-linter >/dev/null 2>&1; then KTN=ktn-linter
elif [ -x ./builds/project-linter ]; then KTN=./builds/project-linter RUN=lint
elif command -v project-linter >/dev/null 2>&1; then KTN=project-linter RUN=lint
fi
```

   Every `ktn-linter` command this skill names (`prompt`, `rules`, `structure`, `verdict`) runs the
   executable resolved here, which may be `./builds/ktn-linter`. An old install
   without `structure` goes by the message of the rule.

3. If `KTN` is empty (no binary, no source): fall back to `generic.md` with `golangci-lint`

## Execution

`PKGS` is `./...`, or the packages of the path or changed files typed (`./internal/api/...`). With `--check`, do only step 3's `run` and the report: `prompt` writes files in the project.

1. **Before any change**: build and run the tests (Contract, item 1), unless the result is already known (your brief, or a previous language). Note which checks fail.
2. **Snapshot**: note whether `.claude/plans/linter-feedback.md` and `.claude/contexts/linter-feedback.md` exist.
3. **Plan**: `"$KTN" prompt $PKGS -o <scratch>/ktn-plan.md`. Exit 1 only means there are violations. The file groups them by rule, with a good example and checkboxes, in the tool's phase order (1, 2, 3, then 4, 5, 6, then 8 tests, then 7 comments, then 9 advisories); a phase stays blocked until the one before it is clean. Work it top to bottom and never classify by hand. Unknown rule: `"$KTN" rules <CODE>`.
   The command also writes the two `linter-feedback.md` files above. Ignore their Execution Strategy section: who edits is decided in "Who fixes" of `SKILL.md`.
4. **Fix** the active phase (struct rules: "Structs, files and DTOs" below). After each round, build and run the tests of the touched packages (a new failure: Contract, item 1).
5. **Regenerate** the plan after every phase, and in any case after phases 1, 2, 3 and 8: the tool re-runs there because the fixes move code. Go back to step 4 while the plan holds findings other than contested ones, at most 5 rounds (Contract, item 5).
6. **Phase 8 not enabled** in `.ktn-linter.yaml` (the default runs 1 to 7): the report lists it under "Not enabled"; it never says 0 test findings.
7. **Final proof**: build and run all the tests (a new failure: Contract, item 1), then `"$KTN" "$RUN" --json $PKGS`. Exit 0 = clean; 1 = findings; 42 = the per-user daemon did not grant a slot: take the findings from the MCP `scan` tool with `scope: "full"` (a diff-scoped result proves nothing; `--force` is the exception, never the routine); any other code = incomplete run, not a pass.
8. **Clean up**: delete the two `linter-feedback.md` files if step 2 found none, or /goal and /refine may take them for the current plan.

An old binary without `prompt` (`"$KTN" prompt --help` fails): run `"$KTN" "$RUN" $PKGS`, group the findings by rule, fix the structural, signature and logic rules first, regenerate after each of those groups, and suggest `kodflow-devops:ktn` to update the binary.

## Structs, files and DTOs

- Never invent a struct tag to satisfy a linter: tags describe the wire format.
- KTN-STRUCT-JSONTAG on a wire type: add the codec tag its other fields already use, with the name the field has on the wire today (`json:"Email"` for an untagged `Email`). KTN-STRUCT-PRIVTAG: remove the tag from the private field.
- File layout is judged by KTN-STRUCT-PARTITION and KTN-STRUCT-COHESION, not by counting structs. Run `ktn-linter structure <dir>`, follow its groups, and never split a group.
- A request and its response stay in one file: `user.go` holds the domain type, `user_wire.go` the DTOs, `user_mapper.go` the conversion when it is non-trivial.
- KTN-STRUCT-CTOR on a wire type: json and xml tags are recognised by default. For another codec (yaml, bson, ...), check that `codec_tags` in `.ktn-linter.yaml` names its tag key before writing a constructor.
