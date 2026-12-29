# kodflow Claude marketplace

An opinionated agent configuration for **Claude Code** and **Codex**, installed
from one place instead of copied by hand.

The repository also exposes an [Agent Plugins 1.0](https://agent-plugins.org/)
portable core. One logical catalog generates the Claude marketplace, the Codex
local marketplace, and importable Perplexity ZIP files. Host-only mechanics are
reported explicitly instead of silently disappearing during projection; see
[`docs/marketplace/compatibility.md`](docs/marketplace/compatibility.md).

```bash
git clone https://github.com/kodflow/claude-marketplace
cd claude-marketplace && ./scripts/install.sh
```

Codex uses the checkout's native marketplace when the client supports plugin
installation. Custom roles are installed through Codex's agent directory. Use
`./scripts/install.sh --legacy` to select the versioned flat Codex installation.
For an isolated canary pinned to a Git SHA, see
[`docs/marketplace/install.md`](docs/marketplace/install.md). The five
release profiles and their acceptance checks are documented in
[`docs/marketplace/publish.md`](docs/marketplace/publish.md).

`--check` reports what it would do and writes nothing. Re-running is safe.

**On Windows**, run it from Git Bash. The hooks need `jq` and a `python3` that
actually runs (the `WindowsApps` one is the Microsoft Store stub, and the
installer refuses to go on without a runnable one). A native `jq.exe` writes
CRLF; `install.sh` and the hooks already read it with `--binary` (or cut the
`\r` on a jq older than 1.7), so no wrapper is needed. `super-claude` needs
`zsh`, available as the MSYS2 `zsh` package unpacked into the Git install.
Where Git Bash makes `ln -s` copy instead of link, `kodflow-shell-setup`
writes a two-line launcher into `~/.local/bin` that runs the mirrored script.

## What is in it

| Plugin | Skills |
|--------|--------|
| `kodflow-workflow` | `/kodflow-workflow:project` `/warmup` `/search` `/kodflow-workflow:plan` `/challenge` `/refine` `/feature` `/fix` `/flow` `/kodflow-workflow:recap` `/docs` `/hunt` |
| `kodflow-review` | `/kodflow-review:review` `/kodflow-review:debug` `/adr` `/learn` `/lint` `/ktn-issues` `/improve` |
| `kodflow-devops` | `/infra` `/audit` `/kodflow-devops:update` `/kodflow-devops:usage` `/ktn` |
| `kodflow-shell` | `/shell` — and `super-claude` on your PATH |
| `kodflow-specialists` | 35 language, platform and concern agents |
| `kodflow-hud` (optional) | `/hud` — a Tasks pane beside the status line (a mod, Claude Code 2.1.293+) |
| `kodflow-ktn` (optional) | `/ktn-view` — ktn-linter's daemon and findings in a Go project (a mod, Claude Code 2.1.299+) |
| `kodflow-gamedev` (per project) | `/move` `/anim-review` `/anim-feedback` `/reference` `/meshy` — 14 agents for combat animation that is anatomically and martially right, and Meshy-generated assets checked against the rig; enabled in a game project's own settings, never by `install.sh`, never generated for Codex |

## The three ideas worth the install

**Work leaves a trail.** `/feature` and `/fix` record what you are doing where
the project already tracks work — a note store when the session has one, a
GitLab or GitHub issue otherwise — and cut a branch named after it. Running
either again on the same subject appends a comment and **never rewrites the
original**: the record of the first understanding is what makes the trail worth
keeping.

**Claims are checked, not recalled.** Every specialist verifies an API, a
default, a limit or a deprecation against documentation before asserting it, and
returns what it consulted and what it could not confirm. A claim with an empty
`consulted` list is marked as recall, not accepted as evidence. The local
pattern library carries a `verified` date and a category TTL, so a stale entry
is a hypothesis rather than a source.

**Plans are argued before they are built.** `/challenge` puts a plan through
contradictory lenses plus every specialist whose technology it touches, asks you
the moment it hits something it cannot settle, and emits a directive that a
script validates — length, an unticked task list, a runnable check per
acceptance criterion, no vague verbs, no placeholders. A directive that would
let a run report success at 60% does not ship.

## Pinning a version for a project or a team

`install.sh` follows the tip of `main`, which is right on your own machine and
wrong for a team: a plugin update lands the moment someone opens the project,
possibly mid-sprint. A repository can register the marketplace at a fixed git
ref in its own `.claude/settings.json` — a tag, a branch or a commit sha —
so everyone working on it runs the same revision until that file changes:

```json
{
  "extraKnownMarketplaces": {
    "kodflow": {
      "source": {
        "source": "git",
        "url": "https://github.com/kodflow/claude-marketplace.git",
        "ref": "4eeb32f3b9cacea4696faf549fb4a80b6760eedd"
      }
    }
  },
  "enabledPlugins": {
    "kodflow-workflow@kodflow": true,
    "kodflow-review@kodflow": true
  }
}
```

Pin when a change to the skills would be a change to the work — a release
branch, a shared CI image, an audit whose findings have to be reproducible —
and leave it unpinned everywhere else, where getting the fix the day it lands
is the reason to install from a marketplace at all.

A plugin that only makes sense inside some projects is listed in
`scripts/install-exclude.txt`: `install.sh` never installs it for the user and
`build-codex.py` never generates it. A project turns it on for itself, in the
same file:

```json
{ "enabledPlugins": { "kodflow-gamedev@kodflow": true } }
```

## Both CLIs, one source

`codex/` is **generated** from `plugins/` by `scripts/build-codex.py`, not
maintained in parallel. The skill container is close on both CLIs; the agent
format is not — Codex custom agents are TOML with `developer_instructions`. Tool
names that exist on one side only are rewritten rather than dropped, because an
agent told to use a tool that is not there simply fails.

Re-run `uv run --project scripts --locked python scripts/build-codex.py` after
changing plugin sources. CI verifies the generated files and scans for
private details.

During the portable-core canary, that flat export remains available. Claude
loads `.claude-plugin/marketplace.json`, Codex discovers local packages through
`.agents/plugins/marketplace.json`, and Perplexity imports the generated
`dist/perplexity/*.zip` archives. Every package also keeps its portable root
`plugin.json`. The universal gates are:

```bash
uv sync --project scripts --frozen
uv run --project scripts python scripts/pluginctl.py validate --all --mode publisher-strict
uv run --project scripts python scripts/pluginctl.py build --targets all --check
uv run --project scripts python scripts/pluginctl.py compat --targets all --fail-required-loss
uv run --project scripts python scripts/pluginctl.py roles --check
uv run --project scripts python scripts/pluginctl.py workflows --check
```

## Before you push

CI rejects any generated file that lags behind its source. First regenerate
the copies your change feeds, then stage, then stamp and build:

```bash
python3 scripts/sync_plan_review_mode.py # after editing Plan review mode
python3 scripts/build-routing-index.py   # after editing the Keywords of specialists.md
python3 scripts/build-tier-table.py      # after editing model-policy.md section 2
make sync-shared                         # after editing kodflow-workflow's skills/_shared, or any script above: they write there
uv run --project scripts python scripts/pluginctl.py roles   # after editing a role's instructions.md (or the sync above)
uv run --project scripts python scripts/pluginctl.py workflows   # after editing an io.github.kodflow/workflows/*.yaml: rewrites its projections
bash scripts/hooks-fingerprints.sh       # after editing a guard of kodflow-hooks: before the stamps and the inventory, which hash its file
git add -A
python3 scripts/stamp-versions.py        # file list from the index (stage new files), bytes from the working tree
uv run --project scripts python scripts/pluginctl.py build --targets all
uv run --project scripts --locked python scripts/build-codex.py
python3 scripts/plugin-inventory.py --write docs/marketplace/inventory.json
```

Stage the results, then check them before pushing: `stamp-versions.py`,
`pluginctl.py build --targets all`, `pluginctl.py roles`,
`pluginctl.py workflows`, `sync_plan_review_mode.py`, `build-routing-index.py`,
`build-tier-table.py` and `hooks-fingerprints.sh` take `--check`, the inventory takes
`--check docs/marketplace/inventory.json`, and `build-codex.py` has no check
mode: run it again and expect `git diff --exit-code -- codex/` to pass.

## From a branch to the machines

| Step | What runs | Where |
|---|---|---|
| A pull request to `develop`, when it is marked ready | `quick.yml`: the jobs of `checks.yml` that `.github/select` gives the changed paths, all of them in doubt | Linux |
| A promotion of `develop` to `main`, ordered by the owner | `ci.yml`: every job of `checks.yml`, the hooks and the mods on macOS and Windows, a fresh install, an update from today's `main` | Linux, macOS, Windows |
| The merge of the promotion | nothing: it is the release, `claude plugin marketplace update` reads `main` | |

A push to a ready pull request starts nothing: `gh pr ready --undo N && gh pr ready N`
does. Before a promotion, a change of the hooks or of `install.sh` can be tried on
the three systems with `gh workflow run ci.yml --ref <branch>`.

A new suite needs a job in `checks.yml`, and what it reads needs a line of
`.github/select`: `scripts/tests/test_lanes.py` refuses a suite nothing runs, and
`scripts/lanes.py` a job that read a file which does not start it. The full rule:
[kodflow/post-commit](https://github.com/kodflow/post-commit/blob/main/flow/README.md).

## What a session pays to have this installed

`scripts/check-context-cost.py` prints what all descriptions weigh, then reports
the standing cost of the catalogue:
agents that leave `model` or `effort` unpinned, skills that leave `effort`
unpinned or name a model without forking (a skill's model switches the whole
conversation and re-reads it uncached), descriptions over 350
characters (loaded into every session, used or not), a `SKILL.md` body over
14 000 characters (the rules past the limit are lost after a compaction), memory blocks copied out of the harness, and cross-plugin
references written bare — a backticked `debug` in a kodflow-workflow skill or
agent resolves to whatever `debug` the user has installed locally, so it is
written `kodflow-review:debug`.

An agent is reported when **either** `model` or `effort` is unpinned, so both
have to be pinned explicitly, and pinned means a real value: an empty
`effort:`, a `null` and a `~` are all unpinned. Whichever field is missing
inherits the user's session setting, `xhigh` included, on every spawn.

The same script checks how the skills hand over to each other:

| Check | Reports |
|---|---|
| `skill_call` | a `Skill(skill="x")` or `Skill("x")` that names a skill of this repository without its plugin |
| `typed_name` | `/project`, `/plan`, `/recap`, `/usage`, `/update`, `/review` or `/debug` without its plugin where the user types it, or in a skill's `description` or `when_to_use`: bare, these open Claude Code's own commands |
| `placeholder` | an unescaped `$0` or `$1` in a `SKILL.md` that declares no `arguments`: the host replaces it with a word of the request |
| `chain_order` | a chain that reaches `/challenge` or `/refine` without a plan, or goes through both |
| `dead_include` | a line that starts with `@../x` or `@./x`, after a list or quote mark too: it includes nothing |
| `missing_file` | a script or data file a skill names that exists nowhere, and a file its `SKILL.md` never names |

A finding is a warning until its check is named in `COST_CHECKS_STRICT`
(comma-separated, or `all`), which is what keeps a cleaned-up check clean. CI
runs with every check strict except `skill_size`, `missing_file`,
`plugin_prefix` and `memory_block`. What to pin is in the model policy
(`plugins/kodflow-workflow/skills/_shared/model-policy.md`). An oversized
`SKILL.md` can be exempted in `SKILL_SIZE_ALLOWLIST` in that script, and only
with a dated reason —
`"YYYY-MM-DD: why, and whether a reduction is planned"`; an entry whose file
shrank or disappeared becomes a finding of its own.

## The repository is public, and CI enforces it

`scripts/sanitize.py` fails the build on a credential shape — tokens, keys,
credentials in a URL — while distinguishing a real one from a placeholder or a
detection pattern, so a security skill can ship the regexes it needs. CI also
refuses machine paths and internal hostnames, validates every skill and agent
against the documented frontmatter schema, checks that module links resolve, and
parses every shell script. Run locally, the generators and validators that read
YAML use the locked dependencies under `scripts/`. Run
`uv run --project scripts --locked python scripts/<name>.py` to validate the
inputs or regenerate projections in that environment.

`mcp/mcp.example.json` references credentials as `${VAR}` and contains none. The
installer seeds it **only when no config exists** — it never overwrites a file
holding a working token.

## Licence

MIT.
