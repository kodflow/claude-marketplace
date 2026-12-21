---
name: ktn
description: 'Health-and-heal for the ktn-linter stack: binary version, its own command hooks
  (hook install, then hook doctor), the MCP entry, the per-user daemon (`daemon status --json`), the licence
  (`license status`) and the phase config. Delegates every write to ktn-linter itself; idempotent; asks for a session
  restart only when the hooks changed.'
when_to_use: Use when a session cannot reach ktn-linter, its hooks misbehave, a fresh container
  starts, or you want a one-command sanity check of the ktn stack.
argument-hint: '[--check] [--phases <spec>] [--scope <diff|full|show>] [--restart] [--uninstall]'
model: inherit
effort: low
allowed-tools:
- Read(**/*)
- Glob(**/*)
- Grep(**/*)
- Write(mcp.json)
- Write(.mcp.json)
- Write(.ktn-linter.yaml)
- Edit(mcp.json)
- Edit(.mcp.json)
- Edit(.ktn-linter.yaml)
- Bash(bash "${CLAUDE_PLUGIN_ROOT}"/skills/ktn/scripts/ktn-check.sh:*)
- Bash(ktn-linter:*)
- Bash(claude mcp get:*)
- Bash(claude mcp add:*)
- Bash(claude mcp remove:*)
- Bash(jq:*)
- Bash(command -v:*)
- Bash(curl:*)
- Bash(tar:*)
- Bash(sha256sum:*)
- Bash(shasum:*)
- Bash(awk:*)
- Bash(readlink:*)
- Bash(uname:*)
- Bash(dirname:*)
- Bash(mktemp:*)
- Bash(cp:*)
- Bash(chmod:*)
- Bash(mv:*)
- Bash(mkdir:*)
- Bash(test:*)
- Bash([:*)
- Bash(git rev-parse:*)
---

# /ktn — ktn-linter stack, checked and healed

$ARGUMENTS

State of the stack, read by `scripts/ktn-check.sh` (read-only; exit 0 healthy, 1 drift, 3 not a Go project; `actions` lists what to run):

!`bash "${CLAUDE_PLUGIN_ROOT}"/skills/ktn/scripts/ktn-check.sh || true`

`/ktn` checks the stack around `ktn-linter` and lets ktn-linter heal itself: it
complements `kodflow-review:lint`, which runs scans. ktn-linter owns its hooks
(`hook install|uninstall|doctor`), its per-user daemon (`daemon
ensure|start|stop|status`) and its licence; `/ktn` calls them and adds nothing
of its own. No agent is needed.

## Guardrails

- **NEVER** write a hook entry into any `settings.json` by hand: `ktn-linter
  hook install` is the one writer of ktn-linter's hooks, `hook uninstall` the
  one remover, `hook doctor` the one judge.
- **NEVER** kill a process by port or by pattern (`kill`, `pkill`) and never
  start `serve` yourself: the per-user daemon is `ktn-linter daemon
  ensure|stop`, the only daemon there is.
- **NEVER** run `license create` or `license update`: enrolment belongs to the
  user. Print the action `license status` gives, as is.
- **NEVER** overwrite an MCP file wholesale; the uninstall `jq` deletes one key
  and keeps every other server.
- **NEVER** delete `.ktn-linter.yaml` while it holds another key than `version`
  and `linter_version`.
- **NEVER** run `/ktn` over a binary that reports `dev`: warn, and skip the
  upgrade (a developer rebuilding locally does not want a release asset over it).
- **NEVER** register the MCP server without the user's yes, and never while the
  licence is not valid: report "MCP: waiting for the licence".
- **NEVER** print the restart prompt unless `hook install` or `hook uninstall`
  wrote the user settings (`(written)`), or the MCP server was just added.
- **NEVER** run scans here: that is `kodflow-review:lint`. `/ktn` owns the lifecycle.
- **`--check`** is read-only: no `Write`, no `Edit`, no `hook install`, no
  `daemon ensure|stop`, no `claude mcp add`. It reports the drift and stops.

## Arguments

| Pattern | Action |
|---------|--------|
| _(none)_ | Full reconcile |
| `--check` | Read-only diagnostic; no process started or stopped |
| `--phases <spec>` | Set the active phases in `.ktn-linter.yaml`, then reconcile |
| `--scope <diff\|full\|show>` | Set `review_scope` in `.ktn-linter.yaml` (`show` writes nothing) |
| `--restart` | `ktn-linter daemon stop`, then `daemon ensure` |
| `--uninstall` | Hooks, MCP entry and daemon removed; binary and phase file kept |
| `--help` | Print this section and the two tables below, then **STOP** |

| `--phases` spec | Meaning |
|---|---|
| `default` | Remove the `phases:` key (back to 1-7) |
| `all` | 1-9 (`1-8` leaves out the health advisories) |
| `1-7`, `1,3,6`, `structural,logic` | Range, subset, aliases |
| `+tests`, `-comment` | Add phase 8 to / remove phase 7 from the current set |
| `show` | Print the resolved set and its source |

| `--scope` | Meaning |
|---|---|
| `diff` | Only issues on code changed against the default branch (default) |
| `full` | Every issue across the project |
| `show` | Print the resolved scope and its source |

The daemon, the MCP scan and the hooks honour `review_scope`; `ktn-linter run`
and `make lint` always run `full`. The daemon refuses a rescan beside a live
per-project daemon (exit 42): do not add `--force` to a project's `make lint`.

## Steps

1. **Go gate.** `go` false in the state above: with `--check`, ask nothing,
   report the machine-level state and mark phases and MCP "not applicable";
   otherwise read `gating.md` and ask. A "no" stops the skill.
2. **Read** the state: `binary`, `license`, `phases`, `hooks`, `daemon`, `mcp`
   and `warnings`. An exit code or a text the script passes through is shown
   as is; no remedy is invented for an unknown one.
3. **`--check`:** print the report (below) with `actions` as the drift, and stop.
4. **`--phases` / `--scope`:** read `phases.md`, apply, then continue.
5. **Heal**, each `actions` entry in this order, then run `ktn-check.sh` again:
   1. `binary`: run its command. When the binary is missing or `upgrade` fails, read `install.md`.
   2. `license`: print its action to the user; run nothing.
   3. `hooks`: `ktn-linter hook install`, then `hook doctor --json` must report `ok`. A defect `hook install` cannot fix (`hooks_path`, `unreadable_file`) is reported with its message, never patched by hand.
   4. `mcp` (`run: ask`): ask first; on yes run `claude mcp add ktn-linter --scope user -- ktn-linter serve` and say the session must restart. When `via_super_claude` is true and the session was not started with `super-claude`, say so instead. Run `ktn-linter mcp install` only when something passes its `mcp.json` with `--mcp-config`.
   5. `daemon`: `ktn-linter daemon ensure`.
6. **`--restart`:** `ktn-linter daemon stop`, then `daemon ensure`.
7. **`--uninstall`:** `ktn-linter hook uninstall`; `claude mcp remove ktn-linter` when `mcp.registered`; delete the `ktn-linter` (and an old `project-linter`) key from `<root>/mcp.json` and `<root>/.mcp.json` with `jq 'del(.servers["ktn-linter"], .mcpServers["ktn-linter"], .servers["project-linter"], .mcpServers["project-linter"])'` into a temporary file, then `mv`; `ktn-linter daemon stop`. When the binary is missing or `hook doctor` exits 40, still do the MCP part and say `ktn-linter hook uninstall` is left to run with a current binary.

## Report

Healthy, nothing written:

```text
✓ ktn-linter healthy — nothing to do.
    binary    {version} ({path})
    hooks     hook doctor ok ({hook_binary})
    mcp       {registered | waiting for the licence | not applicable}
    daemon    {level}
    license   {status}
    phases    {active}  scope={diff|full}  (source={default|yaml})
```

Otherwise one line per concern with what changed (`before → after`, the action,
`wrote=true|false`). In `--check`, a doctor defect, an unhealthy daemon or an
invalid licence is drift, shown with the codes and the `level`, `degraded` and
`detail` the commands give. The remedy is the one those commands give.

Print the restart prompt only under the rule of the Guardrails:

```text
⚠ Restart the Claude Code session to activate the new hooks.
  (settings.json is read at session start — the current session is unhooked.)
```

Phases hot-reload through the daemon watcher and `daemon ensure` acts in place:
no prompt for them.

A second run from a clean state writes nothing: the hooks report `(unchanged)`,
`hook doctor` is `ok`, the daemon exits 0, the licence is `valid`, the version
is the latest tag. A file written twice in a row is a bug in the drift
detection: fix the detection, not the write.

## Boundaries

| Command | Use |
|---|---|
| `/lint-setup [path]` | Typed by the user: no model tokens, asks before each fix, one Go module |
| `/ktn` | Claude can run it itself; also phases, scope, restart, uninstall |
| `kodflow-review:lint` | Scans and fixes |
| `/ktn-view` | Shows the daemon's state and findings in a pane; touches nothing |

Binary missing and the user is present: suggest `/lint-setup`.

## Links

No schedule: ktn-hook's SessionStart hook already briefs each session, and
`ktn-check.sh` is cheap enough to run when something looks wrong.
`gating.md` (the Go question), `phases.md` (phase file and scope), `install.md`
(the binary).
