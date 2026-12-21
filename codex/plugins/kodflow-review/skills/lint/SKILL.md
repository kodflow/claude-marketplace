---
name: lint
description: 'Multi-language intelligent linting with RLM decomposition. Auto-detects project
  language(s) and dispatches to the appropriate workflow. Go projects with ktn-linter: 148
  rules across 8 phases with Agent Teams. Other languages: lint-fix-iterate loop with language-specific
  tools. Makefile-first: uses `make lint` when available. Use when to run the project''s linters
  and fix what they find. Prefers `make lint` when a Makefile defines it; otherwise detects
  the language and picks the right toolchain.'
metadata:
  short-description: Multi-language intelligent linting with RLM decomposition
  generated-from: plugins/*/skills/lint
  argument-hint: '[path] [--fix] [--strict]'
---
> Paths below are rooted at `${CODEX_HOME:-$HOME/.codex}/plugins/cache/kodflow/kodflow-review/0.0.0-rfb469da3835f`, where Codex installs this plugin. If that directory is missing, the plugin root is the directory two levels above this SKILL.md.


# /lint - Multi-Language Intelligent Linting (RLM Architecture)

the arguments

## CONTEXT7 (RECOMMENDED)

Use the library-documentation tool and `query-docs` to:
- Verify linter rule documentation and framework-specific lint configurations

---

## Contract

1. Build and run the tests with the project's own command: before the first change (formatting included), on the touched packages after each fix round, in full before the final lint. Build fails before any change: stop, no linter result can be trusted. Tests fail before any change: list them as already failing and go on; a fix is judged only by the checks that passed before it. A check that passed before a fix round and fails after it is a new failure, whatever it did at the start: revert that fix, report its finding under "Contested"; if it still fails, stop and say which. Revert a lint fix that changes behaviour. Before deleting a function reported as unused, search for its name across the repository, build tags and generated code included.
2. Never reach zero by suppression: no `//nolint`, `# noqa`, `eslint-disable`, `#[allow]`, rule disabled in config or excluded path, unless the user asks for that one.
3. Safe autofixes only: `rubocop -a`, `ruff check --fix` without `--unsafe-fixes`. Review the diff after any autofix.
4. Fix every other finding. One you can show to be wrong is not "fixed": see False positives.

## False positives

- **ktn-linter** (the executable resolved by `go.md` step 2: `./builds/ktn-linter` when it exists): look for an open issue on `kodflow/ktn-linter` for the same rule and case. Only when there is none, open a complete one (rule ID, minimal reproduction without private code, file:line, expected and actual result, version). Then report the finding under "Contested", with the link to the issue, and continue. For an assisted finding, `ktn-linter verdict <file>.go:<decl>` prints an ADR skeleton that a human must sign: propose it, never sign it. A queue of such issues is cleared with `kodflow-review:ktn-issues`.
- **Other linters:** report the finding under "Contested", with the reason.

---

## Phase 0: Language Detection

**Run `detect-project.sh` to get languages, tools, and build system in ONE call:**

```bash
bash "${CODEX_HOME:-$HOME/.codex}/plugins/cache/kodflow/kodflow-review/0.0.0-rfb469da3835f"/skills/_shared/scripts/detect-project.sh
```

This returns JSON with `languages[]`, `build_system.targets[]`, `tools{}`, `project_type`.
Use this output for ALL routing decisions below.

**Fallback** (if script unavailable): scan the project root for build system markers:

```yaml
detection_order:
  - marker: "go.mod"
    language: "go"
    check_ktn: true  # Also check for ktn-linter (project-linter, the old name, as a fallback)

  - marker: "Cargo.toml"
    language: "rust"

  - marker: "package.json"
    language: "nodejs"
    sub_check: "tsconfig.json → typescript"

  - marker: "pyproject.toml OR setup.py OR setup.cfg OR requirements.txt"
    language: "python"

  - marker: "pom.xml OR build.gradle OR build.gradle.kts"
    language: "java"

  - marker: "*.csproj OR *.sln"
    language: "csharp"

  - marker: "Gemfile"
    language: "ruby"

  - marker: "composer.json"
    language: "php"

  - marker: "mix.exs"
    language: "elixir"

  - marker: "pubspec.yaml"
    language: "dart"

  - marker: "build.sbt"
    language: "scala"

  - marker: "Package.swift"
    language: "swift"

  - marker: "build.gradle.kts with kotlin"
    language: "kotlin"

  - marker: "fpm.toml"
    language: "fortran"

  - marker: "alire.toml"
    language: "ada"

  - marker: "CMakeLists.txt"
    language: "c_cpp"

  # Fallback: scan file extensions in src/ or project root
  - fallback: "extension scan"
    extensions:
      ".lua": "lua"
      ".pl,.pm": "perl"
      ".r,.R": "r"
      ".pas,.dpr": "pascal"
      ".vb": "vbnet"
      ".cob,.cbl": "cobol"
      ".f90,.f95,.f03,.f08": "fortran"
      ".adb,.ads": "ada"
      ".scala": "scala"
      ".kt,.kts": "kotlin"
```

**Result**: A list of detected languages (can be multiple for monorepos).

---

## Phase 1: Routing

### Makefile-first (any language)

```text
IF Makefile exists with "lint" target:
  → Build and run the tests once (Contract, item 1)
  → Run: make lint
  → Fix under the Contract, re-run until only contested findings are left
  → Build and run all the tests (Contract, item 1), then make lint a last time
  → DONE (skip language-specific dispatch)
```

### Go with ktn-linter

```text
IF "go" detected AND (tools.ktn_linter OR ./builds/ktn-linter OR cmd/ktn-linter/ dir exists
                      OR, only when none of those, tools.project_linter — the old name):
  → Read `go.md`
  → Execute full 8-phase ktn-linter workflow
```

### Go without ktn-linter

```text
IF "go" detected AND neither ktn-linter nor project-linter:
  → Read `generic.md`
  → Use golangci-lint fallback
```

### Other languages

```text
FOR each detected language:
  → Read `generic.md`
  → Execute lint-fix-iterate with language-specific tools
```

### Multi-language (Agent Teams)

```text
IF multiple languages detected AND Agent Teams available:
  → Lead: Phase 0, then Step 0 once (build, all tests)
  → One teammate per language (its module, as routed above), its brief holding the
    Contract, False positives and the Step 0 result: it never reruns Step 0
  → Wait for all, build and run all tests again (a new failure: Contract, item 1,
    then lint again the languages where a fix was reverted), combine reports

IF multiple languages detected AND no Agent Teams:
  → Step 0 once, then primary language, then secondary
```

---

## Module Reference

| Action | Module |
|--------|--------|
| Go ktn-linter gateway | Read `go.md` |
| Generic lint-fix-iterate (18+ languages) | Read `generic.md` |
| Go: 148 rules by phase | Read `rules.md` |
| Go: Execution workflow & agent teams | Read `execution.md` |

---

## Final Report

```text
═══════════════════════════════════════════════════════════════
  /lint - COMPLETE
═══════════════════════════════════════════════════════════════

  Languages detected : Go, TypeScript
  Mode               : Agent Teams (1 teammate per language)

  Go (ktn-linter 8-phase):
    Issues fixed     : 47
    Iterations       : 3

  TypeScript (eslint + tsc):
    Issues fixed     : 12

  Build and tests    : pass | FAIL (<which>) | already failing before: <which>
  Contested          : 0
  Final verification : 0 issues across all languages

═══════════════════════════════════════════════════════════════
```

## PR8 — `--watch` mode (Skills Architecture v1.3)

Reacts to file changes via `inotifywait`, streamed by `Monitor` when present, else polled.

```bash
/lint --watch                # watch src/ for relevant changes
/lint --watch --path src/api # narrower scope
```

Monitor invocation:

```
Monitor(
  description: "lint on file change",
  timeout_ms: 3600000,
  command: "inotifywait -m -r -e modify,create --exclude '\\.git/' src/ tests/ 2>&1 | grep --line-buffered -vE 'WATCHES_LIMIT|Setting up watches'"
)
```

For each event, run the language detector + corresponding linter; emit
a `PushNotification` only when a fresh issue appears (no spam on green).
