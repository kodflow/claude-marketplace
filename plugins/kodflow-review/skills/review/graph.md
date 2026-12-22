# Callers and coupled files (Phases 3.5 and 3.7)

A change that is right where it stands can break a caller two files away, or leave
behind the test, the document or the migration that always moves with it. This file
finds both, under fixed limits.

Each Bash block starts with `. <run.env>`: `$TREE` is the tree to read,
`$BASE` and `$HEAD` are commits, `$DET` takes the outputs.

---

## Phase 3.5 — Callers of what changed

Code, configuration and infrastructure files count: a flag or a configuration key is a
symbol too. Generated, vendored, binary, lock and purely renamed files do not.

### Step 1 — Symbols

They are in `$SCRATCH/facts.json`, per file:

```bash
. <run.env>
jq -r '.files[] | .path as $p | .symbols[]? | [$p, .] | @tsv' "$SCRATCH/facts.json"
```

Add by hand what no extraction sees: a renamed or removed name, a changed default, a
key read through a variable.

### Step 2 — Callers and dependents, in the whole repository

```bash
. <run.env>
git -C "$TREE" -c core.quotePath=false grep -n -w -F -e "<symbol>" "$HEAD" -- \
  ':(exclude,glob)**/vendor/**' ':(exclude,glob)**/node_modules/**' ':(exclude,glob)**/third_party/**' ':(exclude,glob)**/.venv/**'
```

It reads the reviewed commit, uncommitted and new files included. Do not replace it with
`rg` or the Grep tool: they skip a committed file that an ignore rule matches.

With `ast-grep` installed, `ast-grep run -p '<symbol>($$$)' --lang <language> "$TREE"`
gives the calls alone, without the ignored files. Type `ast-grep` in full: on Linux `sg`
is another program, which waits for a password.

A text search does not tell two symbols of the same name apart, and it matches comments
and strings. Say so, keep the severity and lower the confidence: such a caller goes to
Needs Verification until you have opened it.

### Step 3 — Limits and record

- At most 40 symbols: exported and public first, then the busiest paths, then the keys.
  Give the number left out.
- At most 25 callers and dependents a symbol, then `+N more`.
- In a full review, open what these limits left out. A changed contract or a caller that nobody
  opened makes the contract check incomplete: name it, and the verdict is INCONCLUSIVE.

For each symbol: where it is defined, what changed (signature, body, type, removed,
added, renamed), its callers, its dependents (imports, type uses, implementations), the
number left out, and the contract it breaks, if any.

### Step 4 — Contract-break check (the part that produces findings)

A change is locally correct yet repo-breaking when it alters the contract its callers
depend on. For **every signature/type/removed/renamed change**, diff the OLD vs NEW
declaration and check each caller against five contract axes:

```yaml
contract_axes:
  arg_count:      "param added/removed/reordered; new REQUIRED param without default."
  arg_types:      "param/return type narrowed or widened; nullability of a param changed."
  nullability:    "return may now be null/None/nil/Err where callers assume non-null;
                   or a param that was optional is now required."
  error_semantics:"function now returns/raises an error it didn't (or stops returning one);
                   error TYPE changed; panics/unwraps newly reachable from a caller."
  ordering:       "call-order / sequencing contract changed (init-before-use, must-close,
                   idempotency, returned-slice/iteration order callers rely on)."
  side_effects:   "new or removed mutation, I/O, lock acquisition, global-state write that
                   a caller's correctness depends on."

escalation:
  rule: |
    A locally-correct change that breaks ANY caller's contract is a real defect.
    For each broken caller emit a finding:
      severity: CRITICAL  # caller crashes / data-loss / breaks on a common path,
                          #   or breaks a PUBLIC/exported API or wire contract
                CRITICAL or HIGH otherwise (HIGH = breaks only under specific conditions)
      category: API/contract            # cross-tag per Severity model
      confidence: <decoupled>           # AST-confirmed call site -> high; rg-only -> demote
      evidence:
        broken_caller: <file:line>      # MANDATORY — the caller that now fails
        old_decl: <file:line of prior signature>
        new_decl: <file:line of new signature>
      counterexample: |                 # API/contract counterexample = the failing call site
        "<caller file:line> calls <sym>(<old args>); new sig requires <new args>
         -> compile error / runtime <NPE|wrong-arity|unhandled-err> at that line."
  decoupling: |
    Severity is set by IMPACT, never by confidence. If the fallback rg cannot PROVE the
    call binds to THIS symbol (name collision, dynamic dispatch), keep the severity and
    DEMOTE to 'Needs Verification' with the simulation trace — NEVER drop it. Any
    CRITICAL/HIGH that lands in Needs-Verification still gates the verdict (caps score <=3).
  not_a_break:
    - "All call sites updated in the SAME diff (verify each appears in changed_files)."
    - "A documented compat shim/overload preserves the old contract (cite its file:line)."
    - "Symbol is private/unexported AND every caller is inside the diff."
  exclusion_audit: "Marking a caller 'not broken' REQUIRES citing the updated call site or
                    shim line. An unjustified 'not broken' is itself a finding (anti-theater)."
```

---

## Phase 3.7 — Coupled files

Files that usually move together hold an unwritten contract. One that moved without its
partner is a probable missed edit.

```bash
. <run.env>
cut -f1 "$SCRATCH/files.tsv" | while IFS= read -r f; do
  printf '## %s\n' "$f"
  git -C "$REPO" log -200 --format=%H "$BASE" -- ":(top,literal)$f" \
    | git -C "$REPO" -c core.quotePath=false diff-tree --stdin -r --no-commit-id --name-only \
    | grep -vxF -- "$f" | sort | uniq -c | sort -rn | head -10
done > "$DET/coupling.txt"
```

A shallow clone has too little history for this: say that it was not done.

### The "absent change pattern" (what to flag)

```yaml
absent_change_pattern:
  definition: "A file historically co-changes with a touched file (co-occurrence count
               high) but is NOT in this diff -> probable missed edit."
  high_signal_partners:               # the misses that matter most
    - "lib/impl changed  ->  its TEST file untouched           (probable missing test)"
    - "public behavior changed  ->  its DOC/README/CHANGELOG untouched   (doc drift)"
    - "schema/model changed  ->  no MIGRATION file added        (broken deploy)"
    - "one of a sibling pair changed  ->  the sibling impl untouched (e.g. *_linux.go w/o
       *_windows.go; encode without decode; client without server stub)."
  evidence_required: "the co-occurrence COUNT from git log (e.g. 'changed together 14/17
                      times') is the evidence — quantitative, not vibes."
  severity:
    HIGH:   "missing migration for a schema change; missing decode for a changed encode
             (correctness/deploy break)."
    MEDIUM: "missing test or doc update for a behavior change."
    confidence: "scales with co-occurrence ratio; low ratio (<50%) -> Needs Verification."
  false_positives:                    # demote, don't drop
    - "Partner already current (no behavior change needed) -> cite why; auditable exclusion."
    - "Historical coupling was incidental (e.g. a one-time mass rename) -> note + demote."
    - "Coupling below a min support (co-changed < 3 times total) -> ignore as noise."
```

```yaml
coupling_record:
  - changed_file: <path>
    coupled_but_untouched:
      - partner: <path>
        cooccurrence: "<k>/<n> commits"
        kind: "test | doc | migration | sibling-impl | config"
        finding_id: <id or null>      # null = verified-current (with cited reason)
```
