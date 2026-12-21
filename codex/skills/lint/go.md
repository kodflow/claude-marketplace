# Go Linting Gateway

> Invoked from lint.md when Go is detected with ktn-linter available.

## Prerequisites

1. Verify `go.mod` exists in project root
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

   Every `ktn-linter` command this skill names (`structure`, `verdict`) runs the
   executable resolved here, which may be `./builds/ktn-linter`. An old install
   without `structure` goes by the message of the rule.

3. If `KTN` is empty (no binary, no source): fall back to `generic.md` with `golangci-lint`

## Execution

Once ktn-linter is confirmed available, execute the full 8-phase workflow:

1. **Build and test (note what already fails), then run ktn-linter**: Refer to `execution.md` Steps 0 and 1
2. **Parse & classify**: Refer to `rules.md` for phase mapping
3. **Struct layout**: Apply "Structs, files and DTOs" below to KTN-STRUCT-* findings
4. **Execute fixes**: Refer to `execution.md` for Agent Teams or sequential mode
5. **Re-run until convergence**: Refer to `execution.md` final verification

## Structs, files and DTOs

- Never invent a struct tag to satisfy a linter: tags describe the wire format.
- KTN-STRUCT-JSONTAG on a wire type: add the codec tag its other fields already use, with the name the field has on the wire today (`json:"Email"` for an untagged `Email`). KTN-STRUCT-PRIVTAG: remove the tag from the private field.
- File layout is judged by KTN-STRUCT-PARTITION and KTN-STRUCT-COHESION, not by counting structs. Run `ktn-linter structure <dir>`, follow its groups, and never split a group.
- A request and its response stay in one file: `user.go` holds the domain type, `user_wire.go` the DTOs, `user_mapper.go` the conversion when it is non-trivial.
- KTN-STRUCT-CTOR on a wire type: json and xml tags are recognised by default. For another codec (yaml, bson, ...), check that `codec_tags` in `.ktn-linter.yaml` names its tag key before writing a constructor.

## Quick Reference

| Phase | Category | Rules | Mode |
|-------|----------|-------|------|
| 1 | STRUCTURAL | 7 | Lead (sequential) |
| 2 | SIGNATURES | 7 | Lead (sequential) |
| 3 | LOGIC | 17 | Lead (sequential) |
| 4 | PERFORMANCE | 11 | Teammate "perf" |
| 5 | MODERN | 20 | Teammate "modern" |
| 6 | STYLE | 13 | Teammate "polish" |
| 7 | DOCS | 8 | Teammate "polish" |
| 8 | TESTS | 8 | Teammate "tester" |

## Module Reference

| Action | Module |
|--------|--------|
| All 148 rules by phase | Read `rules.md` |
| Execution workflow & agent teams | Read `execution.md` |
