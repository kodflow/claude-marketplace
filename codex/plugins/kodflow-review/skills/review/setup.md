# /review — Phases 0-2: setup

Runs first and **binds the review-wide variables every later phase depends on**:
`$REPO`, `$BASE`, `$HEAD`, `$CHANGED_FILES`, `$SCRATCH`, and the routing profile.
Nothing downstream is valid until these are set here, once.

Read the `.claude/issues/*.md` whose `branch:` is the current branch: its scope is the scope.

`$HEAD` is the `WORKTREE` sentinel for a dirty-tree review and a real sha for a
PR or branch — Phases 3.5, 3.7 and 8 all read it, so it must be bound exactly
once, here.

## Phase 0–2 — Setup (delegated)

Run the single-call bootstrap **with an explicit project dir** (cwd may not be a repo;
`CLAUDE_PROJECT_DIR` may be empty):

```bash
PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
# A brand-new file is invisible to `git diff`, so the change under review would reach no
# reviewer at all. Intent-to-add indexes no content and leaves the commit to the user, and
# it runs before anything diffs, so Phase 8 and the verifier still see one index state.
git -C "$PROJECT_DIR" add -N . 2>/dev/null || true
CTX="$(bash "${CODEX_HOME:-$HOME/.codex}/plugins/cache/kodflow/kodflow-review/0.0.0-rc4546fda003a"/skills/_shared/scripts/review-context.sh "$PROJECT_DIR")"
printf '%s\n' "$CTX"

# --- C9: assign the review-wide variables ONCE, here, before any later phase ---
# Derive BASE/HEAD/CHANGED_FILES from the review-context.sh JSON (fall back to git).
BASE="$(printf '%s' "$CTX" | jq -r '.git.base // .git.default_branch // empty')"
HEAD="$(printf '%s' "$CTX" | jq -r '.git.head // empty')"
CHANGED_FILES="$(printf '%s' "$CTX" | jq -r '.diff.files[]?.path // .diff.files[]? // empty')"
TS="$(date -u +%Y%m%dT%H%M%SZ)"
# Everything this run writes for itself lands here, never under $PROJECT_DIR: a file
# dropped in the worktree shows up as `??` in the very `git status` the review reads and
# folds itself into the diff, so the run ends up reviewing its own paperwork.
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/review-${TS}.XXXXXX")"

# Resolve BASE if the JSON did not carry it (PR base, else merge-base vs default branch).
[ -z "$BASE" ] && BASE="$(git -C "$PROJECT_DIR" merge-base HEAD "origin/$(git -C "$PROJECT_DIR" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's@^origin/@@' || echo main)" 2>/dev/null || true)"
# Local dirty-tree review: normalize an unresolved HEAD to the WORKTREE sentinel ONCE here.
# review-canary.sh rejects an empty --head and review/graph.md Step 0 must resolve HEAD, so
# binding it now keeps Phases 0.8, 3.5, 3.7 and 8 on the same contract (BASE...working-tree).
HEAD="${HEAD:-WORKTREE}"
[ -z "$CHANGED_FILES" ] && CHANGED_FILES="$(git -C "$PROJECT_DIR" diff --name-only "${BASE:-HEAD}" 2>/dev/null || true)"

# C13: shallow clone / unresolvable BASE => graceful INCONCLUSIVE, never die.
if [ -z "$BASE" ]; then
  echo "review: BASE unresolvable (shallow clone or detached?) -> verdict INCONCLUSIVE"
  # do NOT exit hard inside a sub-shell pipeline; the synthesis phase records INCONCLUSIVE.
fi
```

Use its JSON (`git{platform,org,repo,branch,default_branch,base,head}`, `diff{files,stats}`,
`repo_profile{lint_configs,languages}`, `pr{exists,number}`) for ALL routing. Do not
re-run individual git commands. If the JSON shows an empty diff or non-repo dir, STOP and
report "no reviewable diff in <dir>" — do not fabricate findings.

`$BASE`, `$HEAD`, `$CHANGED_FILES`, `$TS`, `$SCRATCH` are now bound and consumed unchanged
by Phases 3.5, 3.7, 8 (manifest + verifier). Later phases MUST NOT redefine them.

Full setup instructions: **read `dispatch.md`** (Phases 0, 0.5,
1, 1.5). Feedback/questions: **read `triage.md`**.

### Phase 0.5 — Repo Profile (write the routing input; C7)

The router in Phase 6 reads a JSON profile from disk, so it MUST exist before then.
Persist the `repo_profile` block from `review-context.sh` to a stable path. The shape
matches `review-context.sh`: a top-level `.languages` array (plus `lint_configs`,
architecture/ownership when cached).

```bash
# Materialize the routing profile (C7). Top-level .languages is required by route-agent.sh.
printf '%s' "$CTX" | jq '.repo_profile // {languages: []}' \
  > "$SCRATCH/repo-profile.json"
# Guarantee the contract even if repo_profile was absent/empty.
jq -e '.languages | type == "array"' "$SCRATCH/repo-profile.json" >/dev/null 2>&1 \
  || printf '{"languages":[]}\n' > "$SCRATCH/repo-profile.json"
```

This file is the `--profile` argument consumed verbatim by Phase 6's `route-agent.sh`
call. Do not point the router at a path that this phase did not write.

### Phase 0.6 — File Classification (mandatory; defines the coverage denominator)

Classify every changed file so coverage is honestly definable:

```yaml
file_class:                     # per file in diff.files
  enum: [code, config, iac, generated, vendored, binary, rename, lockfile, docs]
  detection:
    generated: "path matches *_generated.*|*.pb.go|*.pb.*|openapi*/|*.gen.* OR header line contains 'DO NOT EDIT'/'autogenerated'"
    vendored:  "path under vendor/|node_modules/|third_party/|.venv/"
    lockfile:  "package-lock.json|yarn.lock|pnpm-lock.yaml|Cargo.lock|go.sum|poetry.lock|Gemfile.lock|composer.lock"
    binary:    "git diff --numstat shows '-' '-' (non-text)"
    rename:    "git diff status R### with 100% similarity (no content change)"
    iac:       "*.proto|*.asn1|*.asn classified as iac (wire schema) -> micro_per_hunk REQUIRED (C10; matches verifier classify() + manifest.md). .cfg also -> config."
  rule: |
    code            -> macro + micro_per_function REQUIRED.
    config|iac|sql|schema|protobuf|.proto|.asn1|.asn|Dockerfile|yaml -> macro + micro_per_hunk REQUIRED.
       (.proto/.asn1/.asn are wire schemas: micro_per_hunk MUST run the wire-break checklist —
        field renumber, required<->optional, ETSI/3GPP X1/X2/X3 — see Phase 5 micro_per_hunk.)
    generated|vendored|binary|lockfile|rename(pure)|docs -> macro=light, micro_pass: "N/A (<class>)"
       with a one-line justification; lockfiles still get a supply-chain tier check.
       (docs may instead carry a docs-accuracy micro check — see manifest.md coverage_rule.docs.)
       NOTE: only generated|vendored|binary|lockfile|rename(pure)|docs may use N/A — a `code`
       file may NEVER carry micro_pass "N/A" or "deferred" (the verifier rejects it).
```

### Phase 0.7 — Platform Probe (cross-platform, only when in scope)

```bash
rg -l --no-messages \
  -e 'runs-on:\s*\[' -e 'matrix:' -e 'GOOS|GOARCH' \
  -e '#if(def)?\s+_WIN32|__linux__|__APPLE__' \
  -e 'cfg!\(target_os' -e '//go:build' \
  "$PROJECT_DIR/.github/workflows" "$PROJECT_DIR/.gitlab-ci.yml" "$PROJECT_DIR/Makefile" 2>/dev/null
```

```yaml
platform_probe:
  cross_platform: true   # IF matrix/build-tags/cfg!/ifdef found OR CLAUDE.md says so
  targets: [linux/amd64, darwin/arm64, windows/amd64, ...]   # from CI matrix
  rule: |
    cross_platform == false -> SKIP portability dimension (manifest: "portability: N/A — single target").
    else -> per changed file, check EVERY target: path separators, line endings,
      case-sensitive FS, endianness, word size, syscalls, hardcoded paths (/tmp, C:\),
      GNU-vs-BSD flags, locale/tz/encoding, 32/64-bit truncation, struct packing/alignment
      for wire formats, conditional-compilation correctness (build tags/#ifdef/cfg!).
```

### Phase 0.8 — Canary Self-Test (false-negative guard; REAL artifact, C6)

On any non-trivial diff, run the **real** canary script — it seeds a known defect into a
scratch copy of ONE changed code file, runs a micro detection, and writes a JSON artifact
the verifier later READS. Do NOT self-assert "canary: passed":

```bash
# C6: real canary. Picks one changed CODE file; seeds + micro-detects; writes the artifact.
# CLI (must match review-canary.sh exactly): --repo --base --head [--out-dir].
# The artifact path is the LAST stdout line (absolute) — take `| tail -1` exactly as
# review-eval.sh does, so any progress line printed ahead of it cannot poison the path.
# Do NOT jq-parse it and do NOT reconstruct the filename ($TS here != the canary's internal timestamp).
CANARY_ARTIFACT="$(RTK_BYPASS=1 bash "${CODEX_HOME:-$HOME/.codex}/plugins/cache/kodflow/kodflow-review/0.0.0-rc4546fda003a"/skills/_shared/scripts/review-canary.sh \
  --repo "$PROJECT_DIR" --base "$BASE" --head "$HEAD" --out-dir "$SCRATCH" | tail -1)"
# -> writes $SCRATCH/review-canary-<ts>.json : {seeded:true, detected:bool, defect, file}
CANARY_DETECTED="$(jq -r '.detected // false' "$CANARY_ARTIFACT" 2>/dev/null || echo false)"
```

**If `detected != true`, the review engine is mis-calibrated -> the verdict for an empty
findings array becomes INCONCLUSIVE** (do not trust "no findings"). Record the **artifact
path** (not a bare boolean) in the manifest as `canary_artifact`, and set `canary:
passed|failed` from `detected`. The verifier opens the artifact and requires
`detected==true`. Scratch only; never touch the repo.

---
