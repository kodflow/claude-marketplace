#!/usr/bin/env bash
# review-manifest.sh - write manifest.json from what the run produced: the facts
# of the setup, the table of the tools and the reports of the reviewers.
#
# Usage: review-manifest.sh --env RUN
#
# Reads in $SCRATCH: facts.json, det/_table.tsv, dispatched*.json, reports/*.json.
# dispatched*.json: [{name, files: []}], every reviewer sent, written before it
# starts; no `files` is every changed file; `[]` when nobody is sent. A reviewer sent
# and without a complete report is `uninspected`, whatever the others read, and so is one
# whose report names nothing read in its files. main.json and claude-md.json are the
# reports of the session itself. A tree that moved since the setup (review-moved.sh) is
# `uninspected` too: what was read there is not the reviewed commit. A report holds
#   status    "complete", or anything else for a pass that did not finish
#   reviewed  [{file, symbol, line, checked}]
#   findings  [{file, title, ...}]
#   claude_md [{path, status, line | finding}]   optional
#   replaces  "<name>", or a list: reports of passes that did not finish. What
#             they read and found stays, their status no longer counts. Only a
#             complete report replaces another, once what it left out of its
#             files has been read
# A path may be absolute, under REPO or TREE, or start with ./
# A CLAUDE.md that the diff changes is `updated`, one that a finding names is
# `needs-update`; only `current` has to be reported, with the line checked.
#
# Exit: 0 written, nothing missing | 1 written, prints what is missing | 2 usage
set -uo pipefail
PROG="$(basename "$0")"
usage() { printf '%s: %s\nusage: %s --env RUN\n' "$PROG" "$1" "$PROG" >&2; exit 2; }
RUN=""
while [ $# -gt 0 ]; do
  case "$1" in
    --env) [ $# -ge 2 ] || usage "--env needs a value"; RUN=$2; shift 2 ;;
    -h|--help) sed -n '2,/^set -uo/p' "$0" | sed -e '/^set -uo/d' -e 's/^# \{0,1\}//'; exit 0 ;;
    *) usage "unknown argument: $1" ;;
  esac
done
[ -f "$RUN" ] || usage "run.env not found: ${RUN:-(none given)}"
SCRATCH="" DET="" REPO="" TREE="" BASE="" HEAD="" PATHSPEC=""
# shellcheck disable=SC1090
. "$RUN"
[ -f "$SCRATCH/facts.json" ] || usage "no facts.json in $SCRATCH: run review-setup.sh again"

MOVED="$(bash "$(dirname "$0")/review-moved.sh" --env "$RUN" | tr -d '\r')" || MOVED="${MOVED:-not compared}"
python3 -I - "$SCRATCH" "$DET" "$TREE" "$REPO" "$MOVED" <<'PY' || exit 2
import glob, json, os, re, sys

scratch, det = sys.argv[1:3]
roots = set(r.rstrip("/") + "/" for p in sys.argv[3:5] if p for r in (p, os.path.realpath(p)))
with open(os.path.join(scratch, "facts.json"), encoding="utf-8") as fh:
    facts = json.load(fh)


def number(s):
    return int(s) if s.lstrip("-").isdigit() else None


tiers = []
try:
    with open(os.path.join(det, "_table.tsv"), encoding="utf-8", errors="replace") as fh:
        for line in fh:
            c = (line.rstrip("\r\n").split("\t") + [""] * 5)[:5]
            if c[0]:
                tiers.append({"tool": c[0], "status": c[1], "exit": number(c[2]),
                              "findings": number(c[3]), "reason": c[4]})
except OSError:
    pass

def rel(p):
    p = str(p or "")                         # a name may start or end with a space
    for r in sorted(roots, key=len, reverse=True):
        if p.startswith(r):
            return p[len(r):]
    while p.startswith("./"):
        p = p[2:]
    return p


reviewed, claude, uninspected = [], {}, []
changed = set(f["path"] for f in facts["files"])
reports = sorted(glob.glob(os.path.join(glob.escape(scratch), "reports", "*.json")))
if not reports:
    uninspected.append("no report in reports/: nothing was reviewed")
if sys.argv[5]:
    uninspected.append("the tree is not that of the setup (%s): what was read there is not the reviewed commit, "
                       "run review-setup.sh again" % sys.argv[5])


def dicts(v):
    return [e for e in v if isinstance(e, dict)] if isinstance(v, list) else []


read = []
for path in reports:
    name = os.path.basename(path)[:-5]
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            r = json.load(fh)
        if not isinstance(r, dict):
            raise ValueError("not an object")
    except (OSError, ValueError) as e:
        read.append((name, {}, "report %s cannot be read: %s" % (name, e)))
        continue
    read.append((name, r, "" if r.get("status") == "complete"
                 else "report %s: status is %s, not complete" % (name, r.get("status"))))

# ---- who was sent, and what each unfinished pass left out ----
sent, lists = {}, sorted(glob.glob(os.path.join(glob.escape(scratch), "dispatched*.json")))
for path in lists:
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            producers = json.load(fh)
        if not isinstance(producers, list):
            raise ValueError("not a list of reviewers")
        for p in producers:
            sent[str(p["name"])] = [rel(f) for f in p.get("files") or []]
    except (OSError, ValueError, TypeError, KeyError, AttributeError) as e:
        uninspected.append("%s cannot be read: %s" % (os.path.basename(path), e))
if not lists:
    uninspected.append("no dispatched.json: the reviewers that were sent are not known (`[]` when nobody was)")
elif not sent:
    uninspected += ["report %s: no reviewer is named in dispatched.json. Name those that were sent; "
                    "the report of the session itself is main.json" % name
                    for name, _, _ in read if name not in ("main", "claude-md")]
have = set(name for name, _, _ in read)
read += [(name, {}, "reviewer %s was sent and left no report" % name) for name in sorted(sent) if name not in have]

work = {}
for f in facts["files"]:
    if f["class"] in ("code", "config", "iac"):
        work[f["path"]] = f["to_read"] or [""]


def given(name):
    """The changed files a reviewer had to read."""
    return [p for p in sent.get(name, []) if p in changed] or sorted(work)


for i, (name, r, why) in enumerate(read):
    if name in sent and not why:
        mine = set(p for p in given(name) if p in work)
        if mine and not any(rel(e.get("file")) in mine for e in dicts(r.get("reviewed"))):
            read[i] = (name, r, "report %s: status complete, nothing read" % name)


def covered(r):
    """The items of the work list that the entries of a report stand in."""
    done = set()
    for e in dicts(r.get("reviewed")):
        path, line = rel(e.get("file")), number(str(e.get("line")))
        bare = (re.findall(r"[A-Za-z_$][\w$]*", str(e.get("symbol") or "").split("@")[0]) or [""])[-1]
        items = work.get(path, [])
        for item in [i for i in items if bare and i.startswith(bare + "@")] or \
                [i for i in items if i[:1] in ("", "@")]:
            m = re.search(r"@(\d+)-(\d+)$", item)
            if not m or int(m.group(1)) <= (line or 0) <= int(m.group(2)):
                done.add((path, item))
    return done


gives = dict((name, r.get("replaces") if isinstance(r.get("replaces"), list) else [r.get("replaces")])
             for name, r, _ in read)


def chain(name, follows):
    """The reports linked to this one by `follows`, step by step, without it."""
    found, todo = [], [name]
    while todo:
        n = todo.pop()
        new = [x for x in read if x[0] != name and x not in found and follows(n, x[0])]
        found += new
        todo += [x[0] for x in new]
    return found


for i, (name, r, why) in enumerate(read):
    after = chain(name, lambda a, b: a in gives[b]) if why else []
    if all(w for _, _, w in after):
        continue                               # none, or none that is complete
    before = chain(name, lambda a, b: b in gives[a])
    done = set().union(covered(r), *(covered(o) for _, o, _ in before + after))
    left = [(p + " " + item).strip() for p in given(name) for item in work.get(p, []) if (p, item) not in done]
    read[i] = (name, r, "%s; still not read: %s%s" % (why, ", ".join(left[:10]),
               " and %d more" % (len(left) - 10) if len(left) > 10 else "") if left else "")

for name, r, why in read:
    if why:
        uninspected.append(why)
    reviewed += [dict({k: e.get(k) for k in ("symbol", "line", "checked")}, file=rel(e.get("file")))
                 for e in dicts(r.get("reviewed"))]
    for e in dicts(r.get("claude_md")):
        # A reader who found it stale wins over one who found it current.
        p = rel(e.get("path"))
        if p and (p not in claude or e.get("status") == "needs-update"):
            claude[p] = dict(e, path=p)
    for e in dicts(r.get("findings")):
        p = rel(e.get("file"))
        if os.path.basename(p) == "CLAUDE.md":
            claude[p] = {"path": p, "status": "needs-update",
                         "finding": str(e.get("id") or e.get("title") or "see report " + name)}
for p in changed:
    if os.path.basename(p) == "CLAUDE.md":
        claude.setdefault(p, {"path": p, "status": "updated"})

out = os.path.join(scratch, "manifest.json")
with open(out + ".tmp", "w", encoding="utf-8", newline="\n") as fh:
    json.dump({"facts": facts, "tiers": tiers, "reviewed": reviewed,
               "claude_md": [claude[p] for p in sorted(claude)], "uninspected": uninspected},
              fh, indent=1, ensure_ascii=False)
    fh.write("\n")
os.replace(out + ".tmp", out)
PY
printf 'Manifest: %s\n' "$SCRATCH/manifest.json"
# What is missing is what the verifier would refuse: one rule, in one place.
MISSING="$(bash "$(dirname "$0")/review-verify-manifest.sh" --repo "$REPO" --base "$BASE" --head "$HEAD" \
  --pathspec "$PATHSPEC" --manifest "$SCRATCH/manifest.json" --det "$DET" 2>&1)" && exit 0
printf 'Missing:\n%s\n' "$(printf '%s\n' "$MISSING" | grep -vE '^(\[PASS\]|VERIFIER:|review-verify-manifest: [0-9a-f]+\.\.\.|$)')"
exit 1
