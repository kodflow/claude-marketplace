# Manifest: what was read, and how it is checked (Phase 8, full level)

`review-manifest.sh` writes `$SCRATCH/manifest.json` from four sources; nobody types it:

| Source | Written by | Gives |
|---|---|---|
| `facts.json` | the setup, from git | the hash of the diff, the files, their class, their hunks, their changed symbols and what is to be read in each (`to_read`) |
| `dispatched*.json` | you, before the reviewers start (`dispatch.md`, The call) | who was sent, and on which files |
| `det/_table.tsv` and the `.out` files | `review-tiers.sh` | one row per tool |
| `reports/<name>.json` | each reviewer, and you for what you cover yourself | what was read, what was found, the state of the CLAUDE.md files |

## A report

```json
{
  "status": "complete",
  "findings": [{"id": "SEC-1", "severity": "HIGH", "file": "src/a.go", "line": 41, "title": "..."}],
  "reviewed": [{"file": "src/a.go", "symbol": "Parse@31-52", "line": 38, "checked": "an empty header returns the error before the index is read"}],
  "claude_md": [{"path": "CLAUDE.md", "status": "current", "line": "make test runs the unit tests"}]
}
```

- `status`: `complete` only when every file of the brief was read. Anything else is an
  incomplete pass.
- `findings`: the fields listed in `dispatch.md` (The brief).
- `replaces`: optional, the name of the report of an unfinished pass that this one
  completes. What both read counts. The status of the old one stops counting when a
  `complete` report replaces it and every item of its files has been read, by it or by
  those that replace it.
- `reviewed`: one entry per item of `to_read` in `facts.json`, and at least one for a code,
  configuration or infrastructure file without any. An item is `name@first-last`, a
  changed function with its lines (two methods of the same name are two items), or
  `@first-last`, a hunk: of a configuration file, or of code that no known function
  holds (comments and imports apart). `symbol` as it is spelled there, or the bare name; `line`, one of its lines;
  `checked`, one sentence on what was verified there. Written by whoever read the code.
- `claude_md`: optional. One entry per CLAUDE.md that exists on the touched folders and
  their parents (`passes.md`, Phase 5.7): `current` with `line`, one whole line of
  the file, copied as it stands, list marker included; or `needs-update` with the id of
  the finding. The script itself adds `updated` for one that the diff changes, and
  `needs-update` for one that a finding names. You do this check yourself and write it in
  `reports/claude-md.json`, a report with `status` and `claude_md` alone.

## The manifest

| Key | Content |
|---|---|
| `facts` | `facts.json`, unchanged |
| `tiers` | `[{tool, status, exit, findings, reason}]`, one per row of the table; `findings` is the number of lines of output |
| `reviewed` | the entries of all the reports |
| `claude_md` | one entry per file, `needs-update` before `current` |
| `uninspected` | a reviewer that was sent and has no complete report, and that none replaces in full, or whose complete report names nothing read; `dispatched.json` when it is not there; a report other than `main` and `claude-md` that it does not name |

Exit 1 prints what is missing. Send it to a reviewer as a list of places to read, with
the reason an entry was refused; its report gains what it then read. Do not write an
entry for code that nobody opened: the check would pass and the review would be false.

## The verifier

`review-verify-manifest.sh` computes everything again from git and `$DET`:

| Check | Fails when |
|---|---|
| facts | the hash, the hunks, a class, a list of symbols or of what is to be read is not what git gives |
| coverage | an item of `to_read` has no entry; an entry has a symbol that did not change, a line outside its item, or no sentence; the same sentence stands on more than three symbols |
| tiers | the table is missing or empty while the diff has code; a row is missing, or its status, exit or count differs; the output of a tool is not there, or is there for a tool declared absent; the row `tree` says `changed`: a file moved after the setup |
| tree | a file moved since the setup, checked again at each call while the tree is there |
| doc-sync | an existing CLAUDE.md on a touched path is not listed, or lacks its proof; an entry names a file that does not exist, or is `updated` outside the diff; git cannot give the text of a file |
| approval | `uninspected` is not empty |

| Exit | Means | Verdict |
|---|---|---|
| 0 | `COVERAGE LISTED` | an approval is possible; the other gates still apply |
| 1 | a check failed | INCONCLUSIVE, with the name of the check |
| 2 | valid, but something was not inspected | INCONCLUSIVE, with what is left |
| 3 | wrong call, or a commit that is not there | no verdict: correct the call |

The doc-sync check proves that each file was named with a line that exists, not that the
file is up to date.

An absent tool does not fail the verifier. A failed one does not either: its findings
decide.

## Classes of files

The script gives the class; the first rule that matches wins.

| Class | Files | What is read |
|---|---|---|
| `binary`, `rename` (no other change), `lockfile` (a submodule too), `generated`, `vendored` | by content, name or folder | that the class is right; the dependency scan for a lock file |
| `iac` | Terraform, wire schemas (`.proto`, `.asn1`), Dockerfile, Kubernetes, Helm, Ansible, workflows | every hunk, with the list below |
| `config` | JSON, YAML, TOML, INI and the like | every hunk, with the list below |
| `docs` | Markdown, text, `docs/` | that it is true to the code |
| `code` | everything else | every changed function, and every hunk that is in none |

## What to look for in a hunk that is not a function

```yaml
per_kind_checklist:
  iac:        "secret material in plaintext; privilege/scope creep (IAM *:*, 0.0.0.0/0);
               public exposure; missing encryption-at-rest; default drift; state/backend safety;
               resource limits; provider version pinning."
  k8s:        "privileged/hostPath/hostNetwork; missing resource limits/requests; :latest tags;
               missing securityContext/runAsNonRoot; secrets as env vs mounted; RBAC over-grant;
               missing liveness/readiness."
  sql:        "destructive/irreversible migration; lock-heavy op on large table; additive-vs-breaking;
               missing down migration; injection in dynamic SQL; index implied by new predicate;
               NOT NULL without default on populated table."
  protobuf/asn1: "field-number reuse/renumber (wire break); type change on existing field;
               required<->optional drift; enum value reuse; package/option change;
               ETSI/3GPP wire-format conformance where relevant."
  dockerfile: "unpinned base image (:latest / no digest); running as root; secret in ARG/ENV;
               ADD remote URL; missing USER; cache-busting layer order; no HEALTHCHECK where expected."
  ci:         "untrusted input in run: (script injection); secrets echoed; overbroad permissions:;
               unpinned action (use SHA, not @v); pull_request_target risk; missing concurrency guard."
  config|yaml:"schema validity; secret material; default drift changing behavior; breaking key
               rename/removal consumers rely on; environment leakage; type coercion footguns."
```
