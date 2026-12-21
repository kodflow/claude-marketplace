---
name: audit
description: 'Check this Claude Code installation: every skill, agent, hook, script and MCP
  server is present, well-formed and reachable, and the knowledge base is fresh. Scores seven
  dimensions and names the files at fault. Use when a kodflow skill, agent or hook misbehaves,
  after updating the kodflow plugins, or when forge access fails. For installation, settings
  or usage problems use /doctor.'
metadata:
  short-description: 'Check this Claude Code installation: every skill, agent, hook, script
    and MCP se'
  generated-from: plugins/*/skills/audit
  argument-hint: '[--fix] [--dimension agents|skills|hooks|mcp|settings|security|knowledge]'
---
> Paths below are rooted at `${CODEX_HOME:-$HOME/.codex}/plugins/cache/kodflow/kodflow-devops/0.0.0-rfbd308c6776b`, where Codex installs this plugin. If that directory is missing, the plugin root is the directory two levels above this SKILL.md.


# /audit — installation health

the arguments

Checks the harness, not the project. Every check below is a **file that must
exist** or a **reference that must resolve** — never a subjective judgement, so
two runs on the same machine give the same score.

`--fix` repairs only the mechanically unambiguous faults (a missing directory, a
stale index, a non-executable hook). Everything else is reported, never guessed
at.

---

## Run every check, then print the dashboard

### 1. Agents — frontmatter validity and reachability

```bash
jq -r '.plugins[]?[]?.installPath // empty' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/installed_plugins.json" 2>/dev/null | sort -u |
  while IFS= read -r p; do find "$p/agents" -name '*.md' 2>/dev/null; done
find "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/agents" .claude/agents -name '*.md' 2>/dev/null
```

Agents come from the `agents/` folder of each installed plugin (`installed_plugins.json` names the version in use; the cache also keeps older ones, which are not checked), the user's `agents/` folder and the project's `.claude/agents/`. A plugin agent is named `<plugin>:<name>`.

Per file, verify:

- frontmatter parses as YAML and starts on line 1
- `name` and `description` are present; `name` is lowercase-with-hyphens and has no `:`
- `tools` is a comma-separated string, not a YAML list
- `model` ∈ {`sonnet`, `opus`, `haiku`, `fable`, `inherit`, a full `claude-*` id} or absent
- **no invalid key** — anything outside: `name description tools disallowedTools model
  permissionMode maxTurns skills mcpServers hooks memory background effort isolation
  color initialPrompt experimental`
- every `subagent_type` / agent name mentioned in the body resolves to an installed agent

Score: `100 − 10×(invalid frontmatter) − 15×(dangling agent reference)`.

`teamRole`, `teamSafe`, `context: fork` and `allowed-tools` are **not** agent
fields. Their presence is an invalid-key fault: they are silently ignored at
load time, so an agent carrying them is not doing what its file claims.

### 2. Skills — module links resolve

```bash
ls -d ~/.codex/skills/*/ | wc -l
find ~/.claude/skills -name SKILL.md | while read -r f; do
  printf '%s %s\n' "$(wc -l < "$f")" "$f"
done | sort -rn | head
```

Per skill, verify:

- `SKILL.md` exists and its frontmatter parses
- `description` + `when_to_use` ≤ 1536 characters combined
- `SKILL.md` ≤ 500 lines (over that, supporting files should carry the detail)
- **every backticked `*.md` reference resolves** to a file in the skill directory
- every `Skill(...)` invocation in a skill body names an installed skill
- `~/.claude/commands/` does not exist — commands are legacy; a name present in
  both places silently shadows the command

Score: `100 − 20×(broken module link) − 10×(oversized SKILL.md) − 15×(dangling skill reference)`.

A broken module link is the highest-value check here: the skill still loads and
still claims a phase map, but the phase content is missing, so it degrades into
improvisation without saying so.

### 3. Hooks and scripts

```bash
python3 -I "${CODEX_HOME:-$HOME/.codex}/plugins/cache/kodflow/kodflow-devops/0.0.0-rfbd308c6776b"/skills/audit/scripts/hook_commands.py
```

- each `MISSING` or `NOT-EXECUTABLE` line is one missing hook script; read a
  `NOT-CHECKED` command yourself and never count it as missing; when the line
  names an event, open that event in `settings.json` and report the malformed entry
- every hook command resolves to an executable file
- `kodflow-hooks` is installed (`claude plugin list` names it) and its `hooks/scripts/on-*.sh` pass `bash -n`
- no `hooks` entry in `settings.json` still points at a `~/.claude/scripts/*.sh` the plugin replaced (`git-guard.sh`, `rtk-rewrite.sh`, `log.sh`, `session-init.sh`, …) — that is a duplicate hook running in parallel

Score: `100 − 25×(missing hook script) − 10×(syntax error)`.

### 4. MCP servers

```bash
jq -r '.mcpServers | to_entries[] | "\(.key)\t\(.value.command // .value.url)"' ~/.claude/mcp.json
```

- every `command` resolves on `PATH` or is an existing executable path
- servers listed in `disabledMcpjsonServers` are intentional, not accidental
- a configured-but-unreachable server is a fault: report the binary it wants and
  where the binary actually is, if it exists elsewhere

**Forge access.** GitHub and GitLab are read and driven through their MCP
first, their CLI last, never through Claude in Chrome (kodflow-hooks refuses
it). So the forge path is checked end to end:

```bash
claude mcp list 2>&1 | grep -iE '^(github|gitlab)\b'
if command -v gh >/dev/null 2>&1; then gh auth status 2>&1 | head -3; else echo "gh missing: install it, then gh auth login"; fi
if command -v glab >/dev/null 2>&1; then glab auth status 2>&1 | head -3; else echo "glab missing: install it, then glab auth login --hostname <host>"; fi
```

- a `github` or `gitlab` server absent, failing to connect, or answering 401 to
  one cheap read (the GitHub tool, the GitLab tool with
  `per_page: 1`) is a fault, reported with the steps that fix it: add the
  server from `mcp/mcp.example.json` of kodflow/claude-marketplace, set its
  token (`GITHUB_PERSONAL_ACCESS_TOKEN`, or `GITLAB_PERSONAL_ACCESS_TOKEN` and
  `GITLAB_API_URL` for a self-hosted instance) in the environment the server
  reads, then `/mcp` to reconnect. Name what is missing; never print a token
- `gh` or `glab` absent or not logged in is reported with `gh auth login` /
  `glab auth login --hostname <host>`: they are the last resort for what the
  MCP does not cover (pipelines, jobs, traces)
- a forge the user does not use (no remote on that host under the code home)
  is noted, not scored

Score: `100 − 20×(unresolvable command) − 15×(forge MCP absent or unauthenticated)`.

### 5. Settings

- `settings.json` parses as JSON and matches its `$schema`
- no key with a `permissions` entry naming a tool that no longer exists
- `env` values are strings (a number or boolean here is silently dropped)
- backup files (`settings.json.bak*`) are noted, not deleted

Score: `100 − 30×(parse failure) − 5×(malformed env value)`.

### 6. Security

- the `kodflow-hooks` PreToolUse entry resolves to an executable `on-tool.sh` (the git guard lives there)
- no plaintext credential in a tracked file under `~/.claude/`
- **no git remote anywhere under the code home embeds a token** —
  `git remote -v` output matching `://[^/]*:[^/]*@` is a leaked credential:

  ```bash
  for r in <code-home>/*/; do
    git -C "$r" remote -v 2>/dev/null | grep -qE '://[^/@]+:[^/@]+@' &&
      echo "TOKEN IN REMOTE: $r"
  done
  ```

  Report the repository path only. **Never print the URL** — that would copy the
  credential into the transcript. The fix is to rotate the token and move to a
  credential helper; `--fix` must not attempt it.
- last 20 commits carry no AI attribution (`Co-Authored-By.*Claude`, `Generated by AI`)

Score: `100 − 40×(leaked credential) − 20×(missing git-guard) − 10×(AI attribution in a commit)`.

### 7. Knowledge base freshness

```bash
python3 ~/.claude/docs/reindex.py --check
jq -r '.by_status | to_entries[] | "\(.key)\t\(.value)"' ~/.claude/docs/INDEX.json
```

- `INDEX.json` exists and is newer than the newest **source** document
  (exclude `INDEX.md` and `README.md` — `reindex.py` writes `INDEX.md` last,
  so counting it always reports a false staleness)
- report `fresh` / `stale` / `expired` counts, and name the expired ones
- `expired` documents are the actionable finding — `/search --refresh <topic>`

Score: `100 − (stale% ÷ 2) − expired%`.

---

## Dashboard

```
═══════════════════════════════════════════════════════════════
  /audit — installation health                      2026-09-08
═══════════════════════════════════════════════════════════════

  Dimension        Score   Detail
  ─────────────────────────────────────────────────────────────
  Agents            100    28 agents, frontmatter valid, 0 dangling
  Skills             80    17 skills · 1 SKILL.md over 500 lines
  Hooks             100    21 events → 23 scripts, all executable
  MCP               100    6 servers, all commands resolvable
  Settings          100    parses, schema-clean
  Security           60    1 remote embeds a token
  Knowledge          89    152 docs · 130 fresh, 22 stale, 0 expired
  ─────────────────────────────────────────────────────────────
  OVERALL            91 / 100

  Act on
    1. [security]  <repo> remote embeds a token — rotate it, then
                   `git remote set-url origin <clean-url>` + credential helper
    2. [skills]    ktn/SKILL.md is 1009 lines — move detail to modules
    3. [knowledge] 22 stale docs (security/, devops/) — /search --refresh security

  --fix would repair: nothing here (all three need a decision)
═══════════════════════════════════════════════════════════════
```

Report the files at fault by path. A score with no path is not actionable, and
the whole point of this skill is that the next command is obvious.

---

## Guardrails

| Action | Status |
|--------|--------|
| Print a leaked credential, or any part of it | **FORBIDDEN** — report the path only |
| `--fix` a fault that needs a decision | **FORBIDDEN** — report it |
| Delete an agent, skill or setting | **FORBIDDEN** — audit reads; it does not prune |
| Score a dimension you did not actually check | **FORBIDDEN** — mark it `skipped` |
| Report a score without the failing paths | **FORBIDDEN** |
| Rotate or revoke a credential on the user's behalf | **FORBIDDEN** |
