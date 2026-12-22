# Go Linting Gateway

> Invoked from SKILL.md when Go is detected with ktn-linter available.

## Prerequisites

1. Verify `go.mod` exists in the folder of the marker (the root, or each folder that holds one: "Routing" in `SKILL.md`; name in the report any folder left out)
2. Resolve the linter. `ktn-linter` first; `project-linter`, its old name, only
   when no `ktn-linter` exists (an old install), and then with its old `lint`
   subcommand:

```bash
KTN="" RUN=run
CHECK=""   # CHECK=1 with --check: nothing is built
PROJECT="" # outside git: the project_root of the detection result
ROOT=$(git rev-parse --show-toplevel 2>/dev/null || printf '%s\n' "${PROJECT:-$PWD}"); ROOT=$(cd "$ROOT" && pwd -P)
OUT=""     # a temporary folder outside the project
for d in "${TMPDIR:-/tmp}" /tmp; do
  d=$(cd "$d" 2>/dev/null && pwd -P) || continue
  case "$d/" in "$ROOT"/*) ;; *) OUT=$d; break ;; esac
done
if [ -x ./builds/ktn-linter ]; then KTN=./builds/ktn-linter
elif [ -z "$CHECK" ] && [ -n "$OUT" ] && [ -d ./cmd/ktn-linter ] && BUILDS=$(mktemp -d "$OUT/ktn-XXXXXX") && go build -o "$BUILDS/ktn-linter" ./cmd/ktn-linter; then KTN=$BUILDS/ktn-linter
elif command -v ktn-linter >/dev/null 2>&1; then KTN=ktn-linter
elif [ -x ./builds/project-linter ]; then KTN=./builds/project-linter RUN=lint
elif command -v project-linter >/dev/null 2>&1; then KTN=project-linter RUN=lint
fi
echo "KTN=$KTN RUN=$RUN"
```

   Every `ktn-linter` command this skill names (`prompt`, `rules`, `structure`, `verdict`) runs the
   executable resolved here, which may be `./builds/ktn-linter`. A variable does
   not last from one Bash call to the next: below, write the printed values in
   place of `$KTN` and `$RUN`. A linter built here goes to a temporary folder outside
   the project: delete that folder at the end. With `--check` nothing is built: a
   `cmd/ktn-linter` left without a binary is "Not run" in the report. An old install
   without `structure` goes by the message of the rule.

3. If `KTN` is empty (no binary, and no source or `--check`): fall back to `generic.md` with `golangci-lint`

## Execution

`<packages>` is `./...`, or the packages of the path or changed files typed, each written out as its own argument (`./internal/api/... ./cmd/app/...`), never through a shell variable: zsh passes it as one argument and the result looks clean. With a path or `--changed`, fix only the findings of the files asked for: those of the other files of these packages are reported under "Outside the scope", never edited, and steps 5 and 7 treat them like contested ones. With `--check`, do only the `"$KTN" "$RUN" --json <packages>` of step 7, without its build and tests, then the report: `prompt` writes files in the project.

1. **Before any change**: build and run the tests (Contract, item 1), unless the result is already known (your brief, or a previous language). Note which checks fail.
2. **Snapshot**: step 3 overwrites `.claude/plans/linter-feedback.md` and `.claude/contexts/linter-feedback.md`. Copy those that exist to the scratch folder, under two names.
3. **Plan**: `"$KTN" prompt <packages> -o <scratch>/ktn-plan.md`. Exit 1 means violations, or packages that did not load: when the plan opens with `Package Load Errors`, correct the path or the build first, whatever its total says. Any other non-zero code, or no plan file: ktn-linter cannot run here, say so and use `generic.md` with golangci-lint. The plan gives, for each phase, a count and the rules per package, in the tool's phase order (1, 2, 3, then 4, 5, 6, then 8 tests, then 7 comments, then 9 advisories); a phase stays blocked until the one before it is clean. Work it top to bottom and never classify by hand.
   The file:line of each finding, grouped by rule, is in `.claude/contexts/linter-feedback.md`, written by the same command. The rule and a good example: `"$KTN" rules <CODE>`. In the two `linter-feedback.md` files, ignore the Execution Strategy section: who edits is decided in "Who fixes" of `SKILL.md`.
4. **Fix** the active phase (struct rules: "Structs, files and DTOs" below). After each round, build and run the tests of the touched packages (a new failure: Contract, item 1).
5. **Regenerate** the plan after every phase, and in any case after phases 1, 2, 3 and 8: the tool re-runs there because the fixes move code. Go back to step 4 while the plan holds findings other than contested ones, at most 5 rounds per phase (Contract, item 5). When a phase holds only contested findings, or its 5 rounds are spent, regenerate with `--skip-phases <all such phases>` to open the next one.
6. **Phase 8 not enabled** in `.ktn-linter.yaml` (the default runs 1 to 7): the report lists it under "Not enabled"; it never says 0 test findings.
7. **Final proof**: build and run all the tests (a new failure: Contract, item 1), then `"$KTN" "$RUN" --json <packages>`. Exit 0 = clean; 1 = findings; 42 = the per-user daemon did not grant a slot: take the findings from the MCP `scan` tool with `scope: "full"` (a diff-scoped result proves nothing; `--force` is the exception, never the routine); any other code = incomplete run, not a pass.
8. **Clean up**: put the copies of step 2 back, and delete each `linter-feedback.md` file that did not exist before, or `kodflow-workflow:refine` and `kodflow-workflow:challenge`, called without a name, take it for the newest plan. When the deletion is refused, do not try another way: name the files in the report.

An old binary without `prompt` (`"$KTN" prompt --help` fails): run `"$KTN" "$RUN" <packages>`, group the findings by rule, fix the structural, signature and logic rules first, regenerate after each of those groups, and suggest `kodflow-devops:ktn` to update the binary.

## Structs, files and DTOs

- Never invent a struct tag to satisfy a linter: tags describe the wire format.
- KTN-STRUCT-JSONTAG on a wire type: add the codec tag its other fields already use, with the name the field has on the wire today (`json:"Email"` for an untagged `Email`). KTN-STRUCT-PRIVTAG: remove the tag from the private field.
- File layout is judged by KTN-STRUCT-PARTITION and KTN-STRUCT-COHESION, not by counting structs. Run `ktn-linter structure <dir>`, follow its groups, and never split a group.
- A request and its response stay in one file: `user.go` holds the domain type, `user_wire.go` the DTOs, `user_mapper.go` the conversion when it is non-trivial.
- KTN-STRUCT-CTOR on a wire type: json and xml tags are recognised by default. For another codec (yaml, bson, ...), check that `codec_tags` in `.ktn-linter.yaml` names its tag key before writing a constructor.
