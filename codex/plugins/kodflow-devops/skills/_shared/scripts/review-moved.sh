#!/usr/bin/env bash
# review-moved.sh - say what in $TREE is no longer what the reviewed commit holds.
# The whole tree counts: the build and the tests read more than the files of the diff.
#
# Usage: review-moved.sh --env RUN [--start | --made]
#   --start  end of the setup: write in $SCRATCH/left-out what already differs, outside
#            the files of the diff (a file left out of the snapshot, one that cannot be
#            read). It is not said later
#   --made   end of the tools: add to it the new files that git does not follow. The
#            build and the tests made them
#
# git compares, as `git status` does, with an index of $HEAD of its own: line endings,
# links and filters are judged by the settings of the repository. The user's index does
# not change. Never said: what git ignores, and the notes of the review (.claude/plans,
# logs, worktrees, review-learnings.md) unless the diff holds the file.
#
# Prints one line: nothing when the tree is the same, else what moved.
# Exit: 0 compared | 2 usage | 3 not compared
set -uo pipefail
PROG="$(basename "$0")"
usage() { printf '%s: %s\nusage: %s --env RUN [--start | --made]\n' "$PROG" "$1" "$PROG" >&2; exit 2; }
RUN="" MODE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --env) [ $# -ge 2 ] || usage "--env needs a value"; RUN=$2; shift 2 ;;
    --start|--made) MODE=${1#--}; shift ;;
    -h|--help) sed -n '2,/^set -uo/p' "$0" | sed -e '/^set -uo/d' -e 's/^# \{0,1\}//'; exit 0 ;;
    *) usage "unknown argument: $1" ;;
  esac
done
[ -f "$RUN" ] || usage "run.env not found: ${RUN:-(none given)}"
TREE="" SCRATCH="" HEAD=""
# shellcheck disable=SC1090
. "$RUN"
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
python3 -I - "$TREE" "$HEAD" "$SCRATCH" "$MODE" <<'PY'
import json, os, re, shutil, subprocess, sys
tree, head, scratch, mode = sys.argv[1:]
if not os.path.isdir(tree):
    print("the reviewed tree is gone")
    sys.exit(3)
index = os.path.join(scratch, "index.%d" % os.getpid())
env = dict(os.environ, GIT_INDEX_FILE=index)


def git(*args, data=None, own=True):
    return subprocess.run(["git", "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false", "-C", tree] + list(args),
                          input=data, env=env if own else None, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)


def paths(*args):
    r = git(*args)
    if r.returncode:
        raise OSError(args[0])
    return set(p for p in r.stdout.split(b"\0") if p)


def shown(p):
    return re.sub(r"[\x00-\x1f\x7f]", "?", p.decode("utf-8", "replace"))


def compare():
    # The dates of the user's index spare a read of every file; its flags do not count
    # for the files of the diff, whose entries are written again.
    mine = git("rev-parse", "--git-path", "index", own=False).stdout.decode("utf-8", "surrogateescape").rstrip("\n")
    mine = os.path.join(tree, mine)
    if os.path.isfile(mine):
        shutil.copy2(mine, index)
    if git("read-tree", "--reset", head).returncode:
        if os.path.exists(index):
            os.remove(index)
        if git("read-tree", head).returncode:
            raise OSError("read-tree")
    with open(os.path.join(scratch, "facts.json"), encoding="utf-8") as fh:
        diff = set(f["path"] for f in json.load(fh)["files"])
    fresh, absent = b"", set()
    for e in git("ls-tree", "-r", "-z", "--full-tree", head).stdout.split(b"\0"):
        meta, _, p = e.partition(b"\t")
        if p and p.decode("utf-8", "replace") in diff:
            if os.path.lexists(os.path.join(os.fsencode(tree), p)):
                fresh += b" ".join(meta.split()[::2]) + b"\t" + p + b"\0"
            else:
                absent.add(p)
    git("update-index", "-z", "--index-info", data=fresh)
    git("update-index", "-q", "--refresh")
    # A submodule counts when it stands at another commit, unless the settings say not to look.
    moved = paths("diff-files", "--name-only", "-z") & paths("diff-files", "--name-only", "-z", "--ignore-submodules=dirty")
    new = paths("ls-files", "--others", "--exclude-standard", "-z")
    sparse = set(e[2:] for e in paths("ls-files", "-t", "-z") if e[:2] == b"S ") & absent
    return diff, moved, new, sparse


NOTES = re.compile(br"\.claude/(plans/|logs/|worktrees/|review-learnings\.md$)")
known = os.path.join(scratch, "left-out")
try:
    diff, moved, new, sparse = compare()
    left = set()
    if mode != "start" and os.path.exists(known):
        with open(known, "rb") as fh:
            left = set(fh.read().split(b"\0"))
    if mode:
        extra = (moved | new) if mode == "start" else new
        left |= set(p for p in extra if p.decode("utf-8", "replace") not in diff)
        with open(known, "wb") as fh:
            fh.write(b"\0".join(sorted(p for p in left if p)))
except (OSError, ValueError, subprocess.SubprocessError) as e:
    print("not compared: %s" % e)
    sys.exit(3)
finally:
    for p in (index, index + ".lock"):
        if os.path.exists(p):
            os.remove(p)

out = [p for p in sorted(moved | new)
       if p.decode("utf-8", "replace") in diff or not (p in left or NOTES.match(p))]
said = []
if sparse:
    said.append("not in this sparse checkout, run git sparse-checkout disable: "
                + ", ".join(shown(p) for p in sorted(sparse)[:5]))
if out:
    said.append(", ".join(shown(p) for p in out[:5]) + (" and %d more" % (len(out) - 5) if len(out) > 5 else ""))
print("; ".join(said))
PY
