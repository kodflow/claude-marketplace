#!/usr/bin/env bash
# review-moved.sh - say what in $TREE is no longer what the reviewed commit holds.
# The whole tree counts: the build and the tests read more than the files of the diff.
#
# Usage: review-moved.sh --env RUN [--start | --made]
#   --start  end of the setup: write in $SCRATCH/left-out what already differs, outside
#            the files of the diff (a file left out of the snapshot, one that cannot be
#            read). It is not said later
#   --made   end of the tools: write in $SCRATCH/made the new files that git does not
#            follow and that are no source, build or infrastructure files by their name.
#            The build and the tests made them (a report, a log, a cache); a new source is
#            a change. A file of left-out keeps the hash of the setup; one that the tools
#            made and write again gets a new one
# Each one is written with a hash of its content: an edit of it is said.
#
# git compares, as `git status` does, with an index of $HEAD of its own: line endings,
# links and filters are judged by the settings of the repository, and no flag of the
# user's index (assume-unchanged, skip-worktree) hides a file. That index does not
# change. Never said: what git ignores, and the notes of the review (.claude/plans,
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
python3 -I - "$TREE" "$HEAD" "$SCRATCH" "$MODE" "${BASH:-bash}" "$(dirname "$0")/review-verify-manifest.sh" <<'PY'
import hashlib, json, os, re, shutil, stat, subprocess, sys
tree, head, scratch, mode, bash, verifier = sys.argv[1:]
if not os.path.isdir(tree):
    print("the reviewed tree is gone")
    sys.exit(3)
index = os.path.join(scratch, "index.%d" % os.getpid())
env = dict(os.environ, GIT_INDEX_FILE=index)


def git(*args, data=None, own=True):
    return subprocess.run(["git", "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false",
                           "-c", "core.ignoreStat=false", "-C", tree] + list(args),
                          input=data, env=env if own else None, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)


def paths(*args):
    r = git(*args)
    if r.returncode:
        raise OSError(args[0])
    return set(p for p in r.stdout.split(b"\0") if p)


def shown(p):
    return re.sub(r"[\x00-\x1f\x7f]", "?", p.decode("utf-8", "replace"))


def there(p):
    return os.path.lexists(os.path.join(os.fsencode(tree), p))


def stamp(p):
    """What a file holds, in one word."""
    full = os.path.join(os.fsencode(tree), p)
    try:
        s = os.lstat(full)
        if stat.S_ISLNK(s.st_mode):
            return hashlib.sha256(b"link " + os.fsencode(os.readlink(full))).hexdigest().encode()
        if not stat.S_ISREG(s.st_mode):
            return b"other"                    # a folder with a repository of its own
        h = hashlib.sha256(b"x" if s.st_mode & 0o100 else b"-")
        with open(full, "rb") as fh:
            for part in iter(lambda: fh.read(1 << 20), b""):
                h.update(part)
        return h.hexdigest().encode()
    except FileNotFoundError:
        return b"none"
    except OSError:
        return b"unread"


def sources(files):
    """Those that are source files by their name, by the rules of the verifier."""
    if not files:
        return set()
    listed = os.path.join(scratch, "new.%d" % os.getpid())
    try:
        with open(listed, "wb") as fh:
            fh.write(b"\0".join(sorted(files)))
        r = subprocess.run([bash, verifier, "--repo", tree, "--base", head, "--head", head, "--print-sources", listed],
                           stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    finally:
        os.remove(listed)
    if r.returncode:
        raise OSError("kinds of the new files")
    return set(p for p in r.stdout.split(b"\0") if p)


def compare():
    # The dates of the user's index spare a read of every file. Its flags do not count:
    # the entries of the diff are written again, the others lose theirs.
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
            if there(p):
                fresh += b" ".join(meta.split()[::2]) + b"\t" + p + b"\0"
            else:
                absent.add(p)
    git("update-index", "-z", "--index-info", data=fresh)
    # In a sparse checkout, skip-worktree is what says that a file is left out on purpose.
    partial = git("config", "--type=bool", "core.sparseCheckout").stdout.strip() == b"true"
    flags = [(e[:1], e[2:]) for e in paths("ls-files", "-v", "-z")]
    for flag, seen in (("--no-assume-unchanged", [p for t, p in flags if t.islower()]),
                       ("--no-skip-worktree", [p for t, p in flags if t in b"Ss" and (not partial or there(p))])):
        if seen and git("update-index", flag, "-z", "--stdin", data=b"\0".join(seen) + b"\0").returncode:
            raise OSError("flags of the index")
    git("update-index", "-q", "--refresh")
    # A submodule counts when it stands at another commit, unless the settings say not to look.
    moved = paths("diff-files", "--name-only", "-z") & paths("diff-files", "--name-only", "-z", "--ignore-submodules=dirty")
    new = paths("ls-files", "--others", "--exclude-standard", "-z")
    sparse = set(e[2:] for e in paths("ls-files", "-t", "-z") if e[:2] == b"S ") & absent
    return diff, moved, new, sparse


NOTES = re.compile(br"\.claude/(plans/|logs/|worktrees/|review-learnings\.md$)")
known = os.path.join(scratch, "left-out")
tools = os.path.join(scratch, "made")


def read(path):
    """The files that a list of ours names, each with its hash."""
    if not os.path.exists(path):
        return {}
    with open(path, "rb") as fh:
        return dict((e[1], e[0]) for e in (x.split(b" ", 1) for x in fh.read().split(b"\0")) if len(e) == 2)


def write(path, files):
    with open(path, "wb") as fh:
        fh.write(b"\0".join(files[p] + b" " + p for p in sorted(files)))


try:
    diff, moved, new, sparse = compare()
    now = dict((p, stamp(p)) for p in moved | new
               if p.decode("utf-8", "replace") not in diff and not NOTES.match(p))
    if mode == "start":
        write(known, now)
        write(tools, {})
    left, made = read(known), read(tools)
    if mode == "made":
        written = set(p for p in new if p in now and p not in left and made.get(p) != now[p])
        made.update((p, now[p]) for p in written - sources(written))
        write(tools, made)
    left = {**made, **left}
except (OSError, ValueError, subprocess.SubprocessError) as e:
    print("not compared: %s" % e)
    sys.exit(3)
finally:
    for p in (index, index + ".lock"):
        if os.path.exists(p):
            os.remove(p)

out = [p for p in sorted(moved | new)
       if p.decode("utf-8", "replace") in diff or p in now and left.get(p) != now[p]]
said = []
if sparse:
    said.append("not in this sparse checkout, run git sparse-checkout disable: "
                + ", ".join(shown(p) for p in sorted(sparse)[:5]))
if out:
    said.append(", ".join(shown(p) for p in out[:5]) + (" and %d more" % (len(out) - 5) if len(out) > 5 else ""))
print("; ".join(said))
PY
