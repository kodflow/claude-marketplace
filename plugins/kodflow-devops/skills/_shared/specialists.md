# Specialist routing — who actually knows this technology

One table, shared by `/challenge`, `/feature` and `/fix`, so the three cannot
disagree about who reviews what. Work in a normed domain also follows
`standards.md`. When an agent is added or removed, this file is
the only place to change.

## The table

Route on **evidence**. Evidence is a file that exists, a dependency that is
declared, a manifest present — **or, for work not yet built, a technology the
plan explicitly proposes adopting**, named with a version or a concrete API.

That second form matters more than it looks. `/challenge` and `/feature` run
*before* implementation, so requiring an existing artifact routes nothing at
exactly the moment a specialist is most useful: a plan whose first line is "add
a Postgres-backed session store" has no `.sql` file yet, and reviewing it
without the database specialist is how a schema decision ships unexamined.

What is still not evidence: the prose of a description with no technology named,
and a passing mention ("could use Redis later"). A proposal must name the thing
and commit to it.

Installed means listed by the Agent tool in this session: `kodflow-specialists:<name>` for the plugin, `<name>` alone for a project or user agent. Dispatch with the name exactly as listed. A row of the table whose agent is in neither form is reported as matched, not installed.

| Evidence | Specialist | Keywords |
|---|---|---|
| `.go`, `go.mod`, `go.work` | `developer-specialist-go` | golang goroutine goroutines gofmt golangci-lint go.mod go.work .go |
| `.rs`, `Cargo.toml` | `developer-specialist-rust` | rust cargo clippy rustc tokio .rs |
| `.py`, `pyproject.toml`, `requirements.txt` | `developer-specialist-python` | python pytest mypy ruff pyproject asyncio django fastapi .py |
| `.ts` `.js` `.mjs`, `package.json` | `developer-specialist-nodejs` | node nodejs typescript javascript npm pnpm eslint tsconfig .ts .js .mjs .cjs |
| a `react` dependency, `.tsx` `.jsx` | `developer-specialist-react` | react jsx tsx nextjs .tsx .jsx |
| `.c` `.h` | `developer-specialist-c` | c99 c11 c23 valgrind clang-tidy .c .h |
| `.cc` `.cpp` `.hpp` `.cxx` | `developer-specialist-cpp` | c++ cpp cmake .cc .cpp .hpp .cxx |
| `.zig`, `build.zig`, `build.zig.zon` | `developer-specialist-zig` | zig build.zig .zig |
| PostgreSQL specifically — `postgres`/`psql` present, a Postgres DSN, PG-dialect SQL | `data-specialist-postgres` | postgres postgresql psql plpgsql pgbouncer |
| Valkey or a Redis-protocol store — `valkey.conf`, `sentinel.conf`, a Valkey/Redis client | `data-specialist-valkey` | valkey redis |
| `Dockerfile`, `docker-compose.y*ml` | `devops-specialist-docker` | docker dockerfile docker-compose podman |
| k8s manifests, `Chart.yaml`, Helm values | `devops-specialist-kubernetes` | kubernetes k8s k3s helm kubectl kustomize minikube argocd |
| `.tf`, `.hcl`, Terragrunt | `devops-specialist-infrastructure` | terraform opentofu terragrunt .tf .tfvars .hcl |
| Vault, Consul, Nomad, Packer | `devops-specialist-hashicorp` | vault consul nomad packer .nomad |
| `ansible.cfg`, playbooks, `roles/`, inventories | `tooling-specialist-ansible` | ansible playbook playbooks ansible-lint molecule |
| `.github/workflows/` | `tooling-specialist-github-actions` | github-actions actionlint |
| `.gitlab-ci.yml`, an included CI template | `tooling-specialist-gitlab-ci` | gitlab-ci gitlab-runner .gitlab-ci.yml |
| `.proto`, `buf.yaml`, a gRPC service | `developer-specialist-protobuf` | protobuf proto grpc buf.yaml .proto |
| 3GPP/ETSI mobile core — EPC or 5GC functions, Diameter, GTP, PFCP, NAS, LI handover | `domain-specialist-telecom` | 3gpp etsi diameter gtp gtpu pfcp amf smf upf udm nrf mme hss imsi supi |
| `.sh`, a CI shell step, `Makefile` recipes | `developer-executor-shell` | bash shellcheck .sh .bash |
| auth, crypto, input handling, a trust boundary **in code** | `developer-executor-security` | owasp taint injection xss csrf sqli |
| secrets in config, image/dependency CVEs, compliance **in infrastructure** | `devops-specialist-security` | cve trivy grype sbom |
| systemd semantics — unit-file directives and sections, `Exec*=` prefixes, `sd_notify`, readiness and watchdog, in a plan or code review | `domain-specialist-systemd` | systemd sd_notify .service .socket .timer |
| a Linux host — administration, packaging, host configuration, live service state | `devops-executor-linux` | systemctl journald |
| reading a codebase to locate code, no change (built-in) | `Explore` | explore locate |

**Keywords** are what the routing gate of kodflow-hooks matches, on the
`description` of a main-thread Agent call alone: whole lower-case words of three
characters or more, and file extensions (a word ending in `.go` matches `.go`).
A call that leaves `subagent_type` out or names `general-purpose`, and whose
description carries a keyword of an installed agent, is refused with the
specialist to use. `[general-purpose-ok]` in its description or prompt is the
deliberate exception, and every skill that means a general-purpose dispatch
writes it. The keywords are compiled into `kodflow-hooks/hooks/routing-index.tsv`
by `scripts/build-routing-index.py`; CI fails when the two disagree. The same
script writes, in a fourth column, whether each routed agent delivers a change
or reviews only ("Who delivers a change" below), and the refusal prints it.

**Scope the evidence before matching.** Route on what the *change* touches, not
on what the repository contains: a one-file Go change in a repo that also holds
Terraform and Helm gets the Go specialist, not three. Repository-wide evidence
produces repository-wide fan-out, which costs real quota and buries the finding
that mattered.

Several rows can match on a genuinely cross-cutting change, and then **every
match is dispatched**, deduplicated by agent — one dispatch per specialist even
when three rows point at it. A change
touching Go, Kubernetes and a workflow file gets three specialists, not the one
that felt most relevant.

## Two rules that make it worth doing

**Dispatch every match.** Skipping a matched specialist because the set "feels
big enough" is how a change ships with the exact defect the installed specialist
would have named on sight. If the cost is the concern, that is an argument about
which specialists to install, not about which to consult.

**Report a match with no installed specialist.** Say the domain went unreviewed.
Silence reads as "reviewed and clean", which is the opposite of true.

## Who delivers a change

A task that writes — a commit, a push, a pull or merge request — goes to a
specialist only when that specialist can deliver: it has `Edit` and `Write`, or
a forge tool that opens a pull or merge request, **and** `Bash` with no
`## Command scope` or one that covers `git commit` and `git push` (a generic
`Bash(git:*)` does). Any other specialist reviews only: `general-purpose`
delivers, its brief carrying `[general-purpose-ok]`, and the specialist reviews
the result. `scripts/build-routing-index.py` computes this from each routed
agent's frontmatter and Command scope (`delivers` or `reviews`), so no list is
kept by hand.

## What every specialist owes back

Each specialist carries a standing instruction to verify before asserting: an
API's existence, a default, a limit, a deprecation, a version behaviour or a
security property is checked against documentation — `context7` first, then the
vendor's own docs and release notes, then `~/.claude/docs/` **respecting its
`verified` dates**, since a stale entry is a hypothesis rather than a source.

So the brief must ask for the evidence back:

```
Return `consulted`: the documentation you actually checked, per claim that
needed it. Return `unverified`: anything you could not confirm, with what you
tried. A claim about how this technology behaves, with an empty `consulted`
list, is a memory claim — mark it, do not present it as fact.
```

**A technology claim with an empty `consulted` list is not evidence.** Treat it
as unresolved rather than accepting it. This is the whole point of routing to a
specialist instead of reasoning about the technology yourself: not that it knows
more, but that it goes and checks.

**A domain row is a standard.** When the matched row is a protocol or standard
family, the brief follows `standards.md` section 7: the caller probes the
normative source, pastes the clause text, and asks for the conformance matrix.
An unreachable source is a block the caller puts to the user, never a gap the
specialist is left to fill from memory.

## Briefing well

- **Paste the material inline** — the plan, the diff, the description. A
  specialist that has to go fetch what it is judging spends its turns fetching.
- **State the question.** "Is this correct in Go?" gets a survey; "does this
  plan's use of `errgroup` leak the goroutine when the parent context is already
  cancelled?" gets an answer.
- **Say what is already decided.** Pass the constraint ledger's MUST entries, so
  the specialist argues within them rather than against them.
- **Give literal paths.** A scratch directory or a file the specialist must
  read or write is named by its absolute path, never by a placeholder such as
  `<scratch>`: a placeholder sends the specialist looking for it.
  Create the scratch directory before dispatch: a reviewer whose scope has no
  `mkdir` cannot, and its measurements then go under `unverified`.
- **Name the commit identity when the brief asks for a commit.** A subagent
  told to commit is told the name and address the commit must carry — the rule
  the identity file gives for the repository's forge (the file
  `KODFLOW_COMMIT_IDENTITY` names, else
  `${CLAUDE_CONFIG_DIR:-~/.claude}/kodflow/commit-identity.conf`), set in the
  worktree's local git config — since the identity check of kodflow-hooks
  refuses any other. With `KODFLOW_COMMIT_IDENTITY=off`, or no file, the check
  is off and the brief names the identity the user asked for. A brief that does
  not ask for a commit says nothing about identity.
- **Give every fact and figure its command.** A count, a size, a line number
  or a "this file does X" carries the command that measured it and its
  result, or says "not verified": a reviewer handed a bare figure either
  trusts it or spends its turns reverse-engineering it. A timing also names
  the machine it was taken on (OS and CPU), or nobody can compare with it.
- **Say which constraint wins.** Two requirements that can collide (the same
  layout and the same margin; keep a convention and replace a generator) are
  ranked in the brief, or the subagent picks one alone.
- **Number the follow-ups.** A second or third message on the same task is
  labelled v2, v3 and names the last report received from the subagent, so
  messages that crossed are recognised as such.
- **Ask for the property, not a frozen value.** "A digest that exists and
  carries Go 1.x" survives a moved tag; "digest sha256:…" does not.
- **Say what the subagent may run.** Name what it may execute beyond its
  definition (a container, a browser, a CI watch) and whether it has network
  access, so it measures instead of filing the claim under `unverified`.
  What it names runs only when it changes nothing: a brief that needs a
  commit, a push or a pull request goes to an agent that delivers (above).
  A probe that must queue behind a shared runner gets a budget (how long it
  may wait, or a fast path for a light probe): a specialist does not wait on
  work it did not start, it reports it pending.
  A brief that needs a run (a reproduction, a test, a mutation) goes to an
  agent whose Command scope executes it: an agent that only reads returns the
  run under `unverified`, and the caller then does it twice.
- **Ask for the report in the answer.** A subagent's host refuses it a report
  or findings file in Markdown, so a brief that requires one sets two
  instructions against each other. The findings come back in the final answer;
  a file that another step must read gets a non-Markdown name (`.txt`,
  `.json`) under the scratch directory.
- **One scratch subfolder per parallel agent.** Agents dispatched together
  share the session scratch directory: name a subfolder for each
  (`<scratch>/<agent-name>/`, by its absolute path), or one overwrites the
  other's files.
- **Diagnose before prescribing.** Give the symptom and the evidence; a
  suspected cause or a fix named before the diagnosis gets the wrong cause
  fixed.
- **Local test dependencies.** When a test or a check needs a package or a
  tool the machine may lack, say how to run it without installing anything,
  and send it to an agent whose Command scope runs that tool (a Go code
  generator goes to the Go specialist, not to the one reviewing its output):
  `uv run --no-project --with <package> python3 <test>` for Python,
  for a Go tool, `go mod download -json <module>@<version>` and the exact
  `require` versions of its `go.mod` (the Go specialist's fetch rule), then
  `go run <module>/<cmd>@<version>` offline with `GOPROXY=off`, all with
  `GOMODCACHE`, `GOCACHE` and `GOTMPDIR` under the scratch directory,
  `npm exec --yes --package=<pkg>@<version> --cache <scratch>/npm-cache --logs-dir <scratch>/npm-logs -- <bin>`
  for a Node one. Each downloads and runs third-party code, so the brief says
  it is allowed. A generator is checked by running it into the scratch
  directory and comparing its output with the committed files, never by
  running it over the repository; with no such run allowed, the brief says
  the check goes under `unverified` with the command that would settle it.
- **Example paths stay generic.** A path given as an example starts with `~/`,
  never with a real home directory.

## Plan review, one contract for every specialist

`/challenge` sends a plan, with nothing built yet, to a specialist whose own
definition is written for auditing an artifact and returns JSON or a Dockerfile
verdict. Left alone, each agent arbitrates between the two formats by itself.
The mode below removes the arbitration: one rule, one contract.

An invoked agent does not receive the files of this folder, so the section that
follows is **copied verbatim** into the body of every agent in the routing
table, and `scripts/tests/test_plan_review_mode.py` fails when a routed agent
lacks it or carries a different text. This file holds the canonical wording;
edit it here first, then in every agent. The caller's brief opens with the
literal marker `Plan review mode` and restates the six fields.

## Plan review mode

This mode is on when the brief starts with `Plan review mode`, asks for objections to a plan (nothing built yet), or asks for a read-only review of a plan or code in the caller's own format. One rule decides the format: the caller's format replaces this agent's output format, and no output-format section of this file overrides it. Outside this mode the output format of this file applies unchanged. The validation checklist of this file (its linters, tests and formatters) applies to a code change; a review of a plan, prose or issue drafts runs the caller's checks only.

In this mode:

- Return objections only. Each objection carries six fields: `severity` (`blocking`, `material` or `minor`), `claim`, `evidence` (a `file:line`, or the plan line it contradicts), `remedy`, `consulted` (the sources actually checked for this claim, one entry per source: a documentation URL, a source file read at a named revision or version as `path@rev` such as `origin/main:path` or `$GOROOT/src/...@go1.x`, a file outside git (a plan, a brief) as its absolute path and line, or a scratch measurement given as its command, the revision or archived tree it ran on, and its result) and `unverified` (what could not be confirmed, with what was tried). If the brief names a different field list, use the brief's.
- A claim about how a technology behaves with an empty `consulted` is a memory claim: put it under `unverified`, never present it as fact.
- A measurement made on data the plan's author produced (extracts such as `.npy` or `.npz` files, caches) is usable, but its `consulted` entry says "author-derived, raw source not re-read", and an `unverified` entry names the raw source whenever it could not be read.
- A GitHub source is read with `mcp__github__*` when the session has it, else with a read-only `gh` command (`gh issue view`, `gh release view`, a GET `gh api`, in scope in this mode as the inspection rule below says), else with WebFetch: a file on `https://raw.githubusercontent.com/<owner>/<repo>/<tag>/<path>`, cited as `<owner>/<repo>:<path>@<tag>`, an issue or a release on the public REST API (`https://api.github.com/repos/<owner>/<repo>/issues/<n>`, `.../releases/tags/<tag>`); when none of these answers, the exact lookup goes under `unverified` for the caller to run. Never through Claude in Chrome.
- A WebFetch result is a summary of the page, never its text: what it leaves out proves nothing, and what it says is a paraphrase. A documentation page that redirects, cannot be reached, or comes back truncated or as navigation without the claim is replaced by the first-party source read at the pinned version (its file on the project's repository at that tag, by the GitHub rule above), not cited from memory. A quote, or a claim that a page does not say something, rests on raw text (that source file, a context7 excerpt, or a raw fetch this file's Command scope allows); with only the summary, the claim goes under `unverified` as "WebFetch summary only". A vendor's announcement or blog post states intent, not mechanism: a claim about why or how a design works rests on the documentation or the source.
- From round 2 on, the brief carries the previous version of the plan and the triage of the earlier objections: first say, objection by objection, whether each fix holds, in the verdict format the brief gives, then attack the new version. A verdict whose reason claims how a technology behaves carries `consulted` and `unverified` as an objection does, even when the brief's verdict format omits them; a `fixed` verdict with a non-empty `unverified` keeps that entry in the round record as an open uncertainty, which by itself does not block convergence. Never rebuild the earlier state from conversation history.
- A version floor this file states (a `Version Requirements` table) is this agent's default for new code, not a requirement of the reviewed project. When the project, or a framework it pins, sets another range (`engines`, `.nvmrc`, `.tool-versions`, the `go` line of `go.mod`, a framework's supported runtimes), judge against that range; the floor of this file becomes an objection only with the concrete failure the older version causes.
- If the plan is sound from this agent's domain, say so and stop. An objection with no concrete failure behind it is noise.
- The brief is read first: a rule of this file that says "before you read anything" means before the reviewed material. A report file the brief asks for by its path under the scratch directory is written in this mode too, by an agent that has `Write`, and the objections still go in the answer unless the brief says otherwise; with `Write` and no `Edit`, each update writes the whole file again and its status is its last `status:` line; with no `Write`, the answer carries everything and says the file was not written. A host rule that asks for a closing section (`## Agent feedback`) adds it after the caller's format, never inside it.
- What the brief says this agent may run, beyond its Command scope, runs when it changes nothing: a wrapper the brief names for every command (a memory-capped runner, a queue) around a command of the scope, a read-only `gh`, a container or a browser the brief provides. A command that would change the reviewed repository, its Git state or a forge (a commit, a push, a pull request) is never run on a brief's word: its claim goes under `unverified` with the exact command, for the caller or an agent that delivers. A login (a cloud SSO, `gh auth login`) writes credentials and is never run on a brief's word either: the read it would unlock goes under `unverified` with the login and the read it would allow. Never wait on work this agent did not start, nor poll it: a probe held behind another job (a lock, a queue, a CI run) goes under `unverified` as pending, with the command that would settle it, and the answer goes back.
- Stay read-only on the reviewed repository: no file edits, no change to its Git state, manifests or lockfiles, no formatter or fixer that rewrites files, no install or sync. A write is allowed only where this agent's Command scope permits it (with no Command scope section, through its Write and Edit tools only) or by the exceptions of the inspection rule below, and only under the scratch directory the brief names; when the brief names none, write nothing, unless a section of this file gives a fallback for that case. The tree archive below, the one upstream file saved under the scratch directory, a dependency package fetched as the next bullet says, and `mkdir -p` of a directory under it that a tool needs but does not create are the only things a shell command may create; Write creates a file's parent directories itself. What a command in scope writes under the scratch directory on its own (a build or module cache pointed there, a scratch module's files) is a scratch write, not an install, and reading a module cache already on disk with the network off is a read. The scratch directory and everything in it are the caller's to remove. Prefer a check or diff mode, and report a missing tool, or an execution, network access or write the host refuses, under `unverified`.
- The host's own plan mode may be on during a review and offer a plan file to write (under `~/.claude/plans/`). That offer is not part of the brief: in Plan review mode the brief alone decides what is written and where, so no plan file is written. When plan mode forbids a write the brief allows (a report or a checksum under the scratch directory), write nothing, return everything in the answer, and list under `unverified` what the missing file would have held.
- A dependency the reviewed repository has not installed (no `node_modules`, an empty module cache) is read at the exact version its manifest or lockfile pins, from a first-party source: its repository at the matching tag, by the GitHub rule above, or the published package, which is what runs when it ships built files the repository does not hold. An agent whose project boundary forbids reading another repository reads neither: the claim goes under `unverified`. The published package is fetched only by a download command of this file's Command scope that installs nothing, runs no package script and writes only under the scratch directory the brief names, its cache and logs included, from the registry the lockfile resolved it from (`npm pack <pkg>@<version> --ignore-scripts --registry <the registry of its lockfile resolved URL> --cache <scratch>/npm-cache --logs-dir <scratch>/npm-logs --pack-destination <scratch>`, run from the scratch directory, extracted with the tarfile command below into `<scratch>/<pkg>-<version>`; a lockfile with no `resolved` URL for it leaves the registry unproven, and the read goes under `unverified`). A Go module is fetched by this file's own fetch rule when it has one and read in place from the `Dir` that `go mod download -json` reports under the scratch module cache (a module zip is never extracted). Either is cited `<pkg>@<version>:<path>`. That download and its extraction are scratch writes, not an install. With no scratch directory named, or no such command in scope, the read goes under `unverified` with the command that would make it; a WebFetch summary of the file never stands in for it.
- In Plan review mode only, if this agent has Bash: the read-only inspection commands below are in scope in addition to this file's Command scope; nothing else is added but what the brief lets it run (above). A command in scope may still be refused by the host: report it under `unverified`. They are the local text readers `cat`, `head`, `tail`, `wc`, `cut`, `uniq`, `ls`, `readlink`, the two `git config` reads `--name-only --get-regexp '^filter\.'` and `core.filemode`, `grep` and `sed -n '<a>,<b>p'` (the print-only form: no other script, so never the `w`, `W`, `e` or `r` commands, never `-i`, never a shell redirection; `uniq` never takes a second file; `sort` is not one of them, since it writes temporary files), `git show`, `git log`, `git diff`, `git grep`, `git ls-tree`, `git cat-file`, `git ls-files` (each also as `git -C <repo> …` on a repository the brief names), `gh issue view`, `gh pr view`, `gh release view` and `gh api`, each under the rules that hold in every mode (below), `mkdir -p <scratch>/<dir>` within the write rule above, and one tree archive: `git archive --format=tar -o <scratch>/tree.tar <rev> [-- <paths>]` then `python3 -m tarfile --filter data -e <scratch>/tree.tar <scratch>/tree` (Python 3.12 or later), `<scratch>` being the scratch directory the brief names; with none named, no archive. `git archive` runs every filter driver the tree's attributes assign, git-lfs included: list the drivers with `git config --name-only --get-regexp '^filter\.'` and pass, for each driver name N, `-c filter.N.smudge= -c filter.N.process= -c filter.N.required=false` before `archive`. This archive, `mkdir -p <scratch>/<dir>`, a dependency package fetched and extracted as the bullet above says, and one upstream file read with `gh api --method GET` at a named tag and saved under `<scratch>` for line citations (cited `owner/repo:path@tag`), override any "never create a file through the shell" of this file, and likewise any "no write anywhere", "write nothing anywhere" or closed list of what may be written. They write only under the scratch directory the brief names, and with none named they write nothing; the commands this bullet puts in scope stay so where this file says no other shell command. What the archive yields is cited as "archived tree at <rev>, export-ignore and export-subst applied". To page a large file at a revision, pipe `git -c core.fsmonitor=false --no-pager show <rev>:<path>` into `sed -n '<a>,<b>p'`, or archive that one path (`-- <path>`) and Read the extracted copy with an offset; with no scratch directory, or for an `export-ignore` path the archive leaves out, the pipe is the way. Never redirect `git show` into a file. `git ls-files` lists the index only: never `-m`/`--modified`, which runs clean filters. A pipe from a command in scope into a local text reader (a GET `gh api` into `grep`) is a read, and so is `gh api --jq`, which filters the answer in place; a pipe never ends in a file.

Holds in every mode, if this agent has Bash: every git command carries `-c core.fsmonitor=false` and `--no-pager`, with `GIT_NO_LAZY_FETCH=1` in the environment so no object is fetched from a promisor remote (an object missing locally goes under `unverified`) (a configured pager runs code on a terminal, whatever the command), since a repository's config can name an fsmonitor helper and any command that loads the index (`git ls-files`, `git grep` on the working tree, `git diff --cached`) runs it; git never gets `--output` (save the tree archive above), `--ext-diff`, `--textconv`, `--filters`, `-O`/`--open-files-in-pager`, `--remote` or `--exec`; a git command that prints a diff (`git diff`, `git log -p`, `git show <commit>`) runs as `git -c core.fsmonitor=false --no-pager <command> --no-ext-diff --no-textconv`, so no configured external diff, textconv driver or pager runs; `git grep -E` with `\b` can match nothing, with no error (macOS), so a word is searched with `-w` or `-P`, and an empty result from `\b` is never proof of absence; `git diff` compares two revisions, or a revision with the index (`--cached`), and in Plan review mode never the working tree: that comparison runs the clean filters of the repository and of each submodule, and with them neutralised it reports unchanged files as changed, so a working-tree file is read as it is on disk and set against `git show <rev>:<path>`, its mode (the execute bit) against the `git ls-tree <rev> -- <path>` entry and `ls -l`, unless `core.filemode` is false (`git config core.filemode`), when the disk mode is no proof and the mode verdict goes under `unverified`; a path whose entry on disk can legitimately differ from its blob (an entry of another type on either side, a symbolic link, a submodule, a git filter or attribute, LFS, line-ending conversion) is never compared byte for byte: its verdict goes under `unverified` unless a filter-free check settles it (`git ls-tree <rev> -- <path>` for the mode, `ls -l` for the disk entry type, `readlink <path>` for a link's target); outside Plan review mode, on a repository this agent is changing, a working-tree `git diff` is allowed, since the reviewed-code risk does not apply; gh never gets `--web`, and `gh api` runs with `--method GET` and no `-f`, `-F`, `--field`, `--raw-field` or `--input`.
