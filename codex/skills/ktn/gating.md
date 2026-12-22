# /ktn — Phase 0: project gating

ktn-linter is a Go linter. Running the stack in a non-Go repository is pure
cost, so this gate gets the first word and can stop the skill outright.

## Phase 0 — Project gating (Go detection, MANDATORY first step)

> ktn-linter only lints Go code. Running `/ktn` on a non-Go project would
> install a binary, install hooks, and register a daemon that will never be
> used. Before doing anything irreversible (binary download, `ktn-linter hook
> install`, `claude mcp add`, `ktn-linter daemon ensure`) the skill
> MUST confirm a Go project is present — or get explicit user opt-in to
> proceed anyway.

### Step 0.1 — Scan

`ktn-check.sh` does the probe (no recursion into `vendor/`, `node_modules/`,
`.git/`) and prints `go` and `root`: go.mod or go.work at or above the current
folder up to the project, then any `go.mod`, `go.work` or `*.go` below it
(git lists them at any depth; outside a repository `find` looks four levels
down; `vendor/`, `node_modules/`, `build/` and `dist/` are left out), then ancillary
markers (`Gopkg.toml`, `.golangci.yml`, a `BUILD.bazel` with Go rules). Exit 3
means no signal. The `Glob` and `Grep` tools are an equivalent path.

### Step 0.2 — Branch

| `go` | Action |
|--------------|--------|
| `true` | Print one line `[ktn] go-project=yes` and **continue silently**. |
| `false` | **PAUSE**. Call a multiple-choice question to the user with the prompt below and block until the user picks an option. |

### Step 0.3 — The question (only when `go` is false)

Use **a multiple-choice question to the user** with **exactly** this shape — a single-select Yes/No
that surfaces a Submit / Cancel UI:

```json
{
  "questions": [{
    "question": "No Go files detected in this project (no go.mod, no *.go, no BUILD.bazel with Go rules). ktn-linter only lints Go code — running /ktn here will install a binary, run `ktn-linter hook install` on your user settings, and register a daemon that nothing will ever call. Proceed anyway?",
    "header": "No Go found",
    "multiSelect": false,
    "options": [
      {
        "label": "No, cancel",
        "description": "Stop /ktn now. No files written, no daemon started. (Recommended — re-run /ktn from a Go project root.)"
      },
      {
        "label": "Yes, proceed anyway",
        "description": "Continue with the full reconcile. Use this only if you intend to add Go code later or are bootstrapping a fresh template."
      }
    ]
  }]
}
```

Notes on the wording:

- **Default focus is "No, cancel"** (listed first) — the safer option is
  always the default when no Go is detected.
- The question is **one sentence** with explicit consequences spelled out so
  the user can decide without rereading the help.
- `multiSelect: false` → the UI shows radio buttons + Submit / Cancel actions
  (Cancel maps to the user dismissing the question; treat dismissal as
  "No, cancel").
- DO NOT add a third "Other" option — a multiple-choice question to the user injects the free-text
  fallback automatically; we do not want to encourage prose answers here.

### Step 0.4 — Resolve the answer

| User picked | Action |
|-------------|--------|
| `No, cancel` (or dismissal / free-text rejecting) | Print the abort banner below and **STOP**. Do not heal anything. |
| `Yes, proceed anyway` | Print `[ktn] go-project=no, user-confirmed=yes`, run `ktn-check.sh --confirmed` (it adds `phases` and `mcp`, which the first state lacks) and continue with that state. |

Abort banner:

```text
═══════════════════════════════════════════════════════════════
  /ktn — cancelled
═══════════════════════════════════════════════════════════════

  Reason : no Go signals in <root>
  Probes : go.mod  go.work  **/*.go  Gopkg.toml
           .golangci.yml  BUILD.bazel(with go_*)

  No files were written. No daemon was started.
  Re-run /ktn from a directory that contains Go code.
═══════════════════════════════════════════════════════════════
```

### Step 0.5 — `--check` without Go

`--check` never asks. With no Go signal it skips the question and the abort
banner, runs the machine-level checks (binary, hooks, daemon, licence) and
reports `phases` and `mcp` as "not applicable": a read-only audit must stay
usable anywhere (CI, scripted audits).
