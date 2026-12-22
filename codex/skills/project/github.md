# /project — Phases 1-3: naming, resolution, bootstrap

MCP-first: prefer the GitHub tool (or the GitLab tool) for API calls, fall back
to `gh` (or `glab`) when a tool is unavailable. Git operations on the working
copy always use `git` itself.

---

## Which forge

`--forge github|gitlab` forces it. Otherwise a URL in the request names it.
Otherwise the host of the user's other repositories under `CODE_HOME`
(`git remote get-url origin`, host only): one host, propose it; several, ask.
Otherwise GitHub. The commands below are GitHub's (`gh`); the GitLab ones:

| Step | GitHub | GitLab (`<host>` is the instance's host) |
|------|--------|--------|
| exists | `gh api repos/<owner>/<name> --silent` | `glab api "projects/<url-encoded path>" --hostname <host>` |
| create | `gh repo create <owner>/<name> --private` | `GITLAB_HOST=<host> glab repo create <group>/<name> --private --skipGitInit --defaultBranch main` |
| clone | `gh repo clone` | `git clone <URL in the protocol of the user's other checkouts> "<absolute workspace>"` |
| owners | `gh api user` (`.login`), `gh api user/orgs` | `glab api user --hostname <host>` (`.username`, the personal namespace), `glab api "groups?min_access_level=30" --paginate --hostname <host>` (`.full_path`) |

Keep subgroups in the GitLab path. Where a block below writes `github.com`, read
the instance's host. In both columns, a 404 on *exists* means free
or not visible to you; any other failure (network, 401, 403) means unknown: stop
and say so, never go on to CREATE.

---

## Phase 1 — Name

The repository name is asked, never inferred silently.

1. If the request gives a name (its first word that is neither a flag nor the
   value of `--owner`, `--forge` or `--constraint`), use it.
2. Otherwise call a multiple-choice question to the user **once**:
   - header `Project`, question "What is this project called?"
   - options: any name already implied by the conversation, the current
     directory's basename, and a descriptive suggestion — the user can always
     type their own.

Then slugify to a valid GitHub name and show the result before using it:

| Rule | Effect |
|------|--------|
| allowed characters | `A-Z a-z 0-9 . _ -` — everything else becomes `-` |
| collapse | runs of `-` collapse to one |
| trim | no leading/trailing `-` or `.` |
| length | ≤ 100 characters |
| reserved | `.` and `..` are rejected outright |

If the slug differs from what the user typed, say so in one line and continue.

## Phase 1b — Owner and visibility

```bash
gh api user --jq .login                       # personal account
gh api user/orgs --jq '.[].login'             # organisations
```

- `--owner <org>` given → look for `<owner>/<name>` first (last block of this
  phase). It exists: use that owner, in the list or not, since a CLONE only reads.
  A 404: the owner must be in the list, personal account included, because only
  those can receive a new repository; otherwise stop and show the list.
- One candidate only → use it, state which.
- Several → a multiple-choice question to the user with each login as an option.

Visibility defaults to **private**. `--public` is the only way to get a public
repository; never infer it.

Verify the owner can actually receive a repo before creating:

```bash
gh api "repos/<owner>/<name>" --silent                # 0 = exists, 404 = free, any other error = unknown
```

Read the error: only a 404 means free. A network failure, a 401 or a 403 stops
the run; it never goes on to CREATE.

---

## Phase 2 — Resolution

Exactly one case applies. Determine it before running anything that writes.

```
              ┌─ IN_REPO=1 and REPO_ROOT is the target ──────────→ ADOPT
              │
  resolve ────┼─ CODE_HOME/<name> exists ──┬─ remote matches ────→ ADOPT
              │                            └─ remote differs ────→ CONFLICT
              │
              ├─ remote <owner>/<name> exists on GitHub ─────────→ CLONE
              │
              └─ nothing exists anywhere ────────────────────────→ CREATE
```

Neither a `cd` nor a shell variable survives to the next Bash call. Write the
absolute workspace path literally in every command: `git -C` with an empty path
silently acts on the current folder. Join the steps of one block with `&&` so a
failure stops the rest.

### ADOPT

```bash
git -C "<absolute workspace>" fetch --all --prune
git -C "<absolute workspace>" symbolic-ref --quiet --short refs/remotes/origin/HEAD | sed 's|^origin/||'   # default branch
```

- `REPO_DIRTY` > 0 → report the uncommitted files and **stay on the current
  branch**. Do not stash, do not checkout.
- clean and not on the default branch → offer to switch; do not switch unasked.
- clean and on the default branch → `git -C "<absolute workspace>" pull --ff-only`.

A missing `origin/HEAD` is common on fresh clones; repair it rather than guessing:

```bash
git -C "<absolute workspace>" remote set-head origin --auto
```

### CLONE

```bash
git clone "https://github.com/<owner>/<name>.git" "<CODE_HOME>/<name>" &&
git -C "<CODE_HOME>/<name>" remote set-head origin --auto &&
git -C "<CODE_HOME>/<name>" checkout "$(git -C "<CODE_HOME>/<name>" symbolic-ref --quiet --short refs/remotes/origin/HEAD | sed 's|^origin/||')"
```

Clone the repository's own default branch. It is usually `main`, but a repo whose
default is `master` or `develop` must be checked out on *its* default — forcing
`main` produces a branch that does not exist.

### CREATE

Run Phases 4 and 5 first, up to the confirmed entries (`C-001` onwards): the CREATE
question of `SKILL.md`, § Who writes, shows them, and the initial commit below
holds them. Nothing else commits them.

`--private`, unless the user passed `--public` (Phase 1b). The `symbolic-ref` line
is only for a repository that is still empty.

```bash
ROOT_OK=1 gh repo create "<owner>/<name>" --<private|public> --description "<one line>" &&
gh repo clone "<owner>/<name>" "<CODE_HOME>/<name>" &&
git -C "<CODE_HOME>/<name>" symbolic-ref HEAD refs/heads/main
```

Do not pass `--clone` to `gh repo create`: it clones into the folder the session
started from, not into `CODE_HOME`. Do not change the user's global git
configuration.

Then Phase 3, by the main thread: every file written through the Bash tool by its absolute path,
`docs.sh` run as `(cd "<CODE_HOME>/<name>" && bash ...)`, since the commit below
needs `docs/manifest.json`. Every Bash call that holds a `git` command of this
case starts with `ROOT_OK=1`, as its very first word; after `&&` it has no
effect. Then a single initial commit, in one call, that stops
unless every push address of `origin` is this repository. Never `git add -A` here.

```bash
ROOT_OK=1 urls="$(git -C "<CODE_HOME>/<name>" remote get-url --push --all origin)" &&
if printf '%s\n' "$urls" | grep -qvixF \
    -e "https://github.com/<owner>/<name>" \
    -e "https://github.com/<owner>/<name>.git" \
    -e "git@github.com:<owner>/<name>.git" \
    -e "ssh://git@github.com/<owner>/<name>.git"
  [ $? -ne 1 ]   # 1: grep found no other address
then
  echo "origin does not push to <owner>/<name> only:" >&2
  printf '%s\n' "$urls" | sed -E -e 's#://[^/]*@#://#' -e 's#^[^:/@]+(:[^/@]*)?@([^/:@]+:)#\2#' >&2
  false
fi &&
git -C "<CODE_HOME>/<name>" add CLAUDE.md .gitignore docs/manifest.json &&
git -C "<CODE_HOME>/<name>" commit -m "chore: initialise project workspace" &&
git -C "<CODE_HOME>/<name>" push -u origin main
```

An SSH alias or an Enterprise host of the user's own configuration stops here too,
and so does a GitHub address that carries a user part. Show the addresses as the
block prints them, without their user part, and ask whether they are the right
repository. When every printed address looks right, say that a hidden user part is
the only difference. Only on a yes, run the last three
commands in one call that starts with `ROOT_OK=1`.

Commit messages follow Conventional Commits and carry no AI attribution.

### CONFLICT

`CODE_HOME/<name>` exists and is not the target repository. **Stop.** Report:

- the path, and what it actually is (a different remote / not a git repo / empty)
- the three ways out: a different name, a different directory, or adopting what
  is already there

Never delete, move or re-initialise it.

---

## Phase 3 — Bootstrap

Create only what is missing. `test -e` before every write; an existing file is
left exactly as it is. Who writes: `SKILL.md`, § Who writes.

```
<workspace>/
├── CLAUDE.md
├── .gitignore
└── .claude/{contexts,plans,goals}/
```

`.gitignore` additions — append, never replace:

```gitignore
# Claude Code — session-local, never committed
.claude/goals/
.claude/*.local.md

# Secrets
.env
.env.*
!.env.example
```

`CLAUDE.md` is created with the ledger skeleton from `constraints.md` — header,
an empty **Constraints** section, and nothing else. It is filled in Phase 4; on
CREATE the entries are already confirmed, so write them with the file.

On ADOPT, an existing `CLAUDE.md` is **kept**. Phase 4 appends to it; it is never
regenerated, because it may hold constraints from sessions you cannot see.

---

## Failure modes

| Symptom | Cause | Do this |
|---------|-------|---------|
| `gh: command not found` | `gh` absent | fall back to the GitHub tool; if that is also unavailable, run with `--no-github` and tell the user |
| `HTTP 401` / `gh auth status` fails | not authenticated | ask the user to run `! gh auth login`; do not attempt to authenticate for them |
| `HTTP 403` on create | no permission in that org | list the orgs that do work, ask which to use |
| `HTTP 422 name already exists` | race with an existing repo | re-resolve — it is a CLONE, not a CREATE |
| clone succeeds, `git checkout main` fails | default branch is not `main` | read `origin/HEAD`; never assume the branch name |
| `REPO_REMOTE_HAS_CREDENTIAL=1` | an http(s) remote with a user part, or `user:password@` in any scheme, often a token pasted into `.git/config`; a login name alone such as `git@` over ssh gives `0` | do not print the URL; ask whether the user part is a token, and if so tell the user to rotate it and use a credential helper |
