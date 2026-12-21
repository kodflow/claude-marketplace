# /ktn — Phase 0: project gating

ktn-linter is a Go linter. Running the stack in a non-Go repository is pure
cost, so this gate gets the first word and can stop the skill outright.

## Phase 0 — Project gating (Go detection, MANDATORY first step)

> ktn-linter only lints Go code. Running `/ktn` on a non-Go project would
> install a binary, install hooks, and register a daemon that will never be
> used. Before doing anything irreversible (binary download, `ktn-linter hook
> install`, `ktn-linter mcp install`, `ktn-linter daemon ensure`) the skill
> MUST confirm a Go project is present — or get explicit user opt-in to
> proceed anyway.

### Step 0.1 — Scan

Run the cheapest possible probe (no recursion into `vendor/`, `node_modules/`,
`.git/`). Each Bash call starts with empty variables: the block resolves the
project itself and prints `go_signals` and `root`.

```bash
# The project: the git root. When git does not answer (no repository, or one
# owned by another user), the nearest folder that holds a .git, else this one.
if ! WORKSPACE=$(git rev-parse --show-toplevel 2>/dev/null); then
    WORKSPACE=$(pwd -P)
    while [ ! -e "$WORKSPACE/.git" ] && [ "$WORKSPACE" != "/" ]; do WORKSPACE=$(dirname "$WORKSPACE"); done
    [ -e "$WORKSPACE/.git" ] || WORKSPACE=$(pwd -P)
fi
go_signals=0

# 1. go.mod / go.work at or above the current folder, up to the project.
d=$(pwd -P)
while :; do
    if [ -f "$d/go.mod" ] || [ -f "$d/go.work" ]; then
        go_signals=1; break
    fi
    { [ "$d" = "$WORKSPACE" ] || [ -e "$d/.git" ] || [ "$d" = "/" ]; } && break
    d=$(dirname "$d")
done

# 2. Otherwise go.mod, go.work or *.go below the project. Git answers at any
#    depth: the tracked files still on disk, then those not added yet. When it
#    names none, find looks four levels down: outside a repository, or in the
#    submodules, nested clones and ignored folders that git does not list.
go_files() {
    git -C "$WORKSPACE" ls-files -z "$@" -- go.mod '*/go.mod' go.work '*/go.work' '*.go' \
        ':(exclude,glob)**/vendor/**' ':(exclude,glob)**/node_modules/**' 2>/dev/null |
        while IFS= read -r -d '' f; do
            if [ -f "$WORKSPACE/$f" ]; then echo "$f"; break; fi
        done
}
if [ "$go_signals" -eq 0 ]; then
    hit=$(go_files)
    [ -n "$hit" ] || hit=$(go_files --others --exclude-standard)
    [ -n "$hit" ] || hit=$(find "$WORKSPACE" -mindepth 1 -maxdepth 4 \
            \( -name vendor -o -name node_modules -o -name .git -o -name dist -o -name build \) -prune -o \
            -type f \( -name go.mod -o -name go.work -o -name '*.go' \) -print 2>/dev/null | head -1)
    [ -n "$hit" ] && go_signals=1
fi

# 3. Last-ditch: ancillary Go markers (legacy or Bazel-only repos).
if [ "$go_signals" -eq 0 ]; then
    for marker in Gopkg.toml .golangci.yml .golangci.yaml BUILD.bazel WORKSPACE.bazel; do
        [ -e "$WORKSPACE/$marker" ] || continue
        case "$marker" in
            BUILD.bazel|WORKSPACE.bazel)
                # These exist in many non-Go repos: confirm Go rules in them.
                grep -qE 'go_(library|binary|test|module)' "$WORKSPACE/$marker" 2>/dev/null || continue ;;
        esac
        go_signals=1; break
    done
fi

echo "go_signals=$go_signals root=$WORKSPACE"
```

The `Glob` and `Grep` tools are an equivalent path. Phase 1 of `SKILL.md` says
where the phase file lives.

### Step 0.2 — Branch

| `go_signals` | Action |
|--------------|--------|
| `1` | Print one line `[ktn] go-project=yes` and **continue to Phase 1 silently**. |
| `0` | **PAUSE**. Call a multiple-choice question to the user with the prompt below and block until the user picks an option. |

### Step 0.3 — The question (only when `go_signals == 0`)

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
| `No, cancel` (or dismissal / free-text rejecting) | Print the abort banner below and **STOP**. Do not enter Phase 1. |
| `Yes, proceed anyway` | Print `[ktn] go-project=no, user-confirmed=yes` and continue to Phase 1. |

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

`--check` never asks. With `go_signals=0` it skips the question and the abort
banner, runs the machine-level checks (binary, hooks, daemon, licence) and
reports `phases` and `mcp` as "not applicable": a read-only audit must stay
usable anywhere (CI, scripted audits).
