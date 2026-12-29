#!/usr/bin/env python3
"""The jobs of .github/workflows/checks.yml, and the files they read.

  lanes.py due PATH     the jobs .github/select gives a path, one per line; none
                        when no line names it, and every job is then due
  lanes.py start        mark every file of the checkout unread
  lanes.py check JOB    red when JOB read a file that does not start it

A job reads a file its lines do not name: a change of that file would leave the
job out, and its red would come at the promotion. A job's reads change only with a
file it reads, so running this in the job itself misses nothing.

What was read is told by the access time, which Linux moves when it is older than
the last change (relatime, the default): `start` sets it to 1970.

A small reading of the table's format, which select itself implements:
https://github.com/kodflow/post-commit/blob/main/select/README.md
"""
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TABLE = ROOT / ".github/select"
UNREAD = 1


def table():
    for line in TABLE.read_text(encoding="utf-8").splitlines():
        words = re.sub(r"(^|\s)#.*", "", line).split()
        if words:
            yield words[0], words[1:]


def regex(pattern):
    anchored = "/" in pattern.rstrip("/")
    if pattern.endswith("/"):
        pattern += "**"
    out, rest = "" if anchored else "(?:.*/)?", pattern.lstrip("/")
    for token in re.findall(r"^\*\*/|/\*\*/|/\*\*$|\*|\?|[^*?/]+|/", rest):
        out += {"**/": "(?:.*/)?", "/**/": "/(?:.*/)?", "/**": "/.+", "*": "[^/]*", "?": "[^/]"}.get(token) or re.escape(token)
    return re.compile(out)


def rules():
    return [(job, [regex(p) for p in patterns if p != "*"]) for job, patterns in table()]


def due(path, compiled=None):
    jobs = []
    for job, patterns in compiled or rules():
        if job not in jobs and any(p.fullmatch(path) for p in patterns):
            jobs.append(job)
    return jobs


def tracked():
    out = subprocess.run(["git", "ls-files", "-z"], cwd=ROOT, capture_output=True, check=True).stdout
    return [p for p in os.fsdecode(out).split("\0") if p and not (ROOT / p).is_symlink() and (ROOT / p).is_file()]


def start():
    # git compares ctime too, which the marking moves: it would read every file again.
    subprocess.run(["git", "config", "core.trustctime", "false"], cwd=ROOT, check=True)
    for path in tracked():
        os.utime(ROOT / path, ns=(UNREAD * 10**9, (ROOT / path).stat().st_mtime_ns))
    if (ROOT / "LICENSE").read_bytes() and (ROOT / "LICENSE").stat().st_atime <= UNREAD:
        sys.exit("::error::this file system does not record reads: scripts/lanes.py cannot tell what a job reads")
    os.utime(ROOT / "LICENSE", ns=(UNREAD * 10**9, (ROOT / "LICENSE").stat().st_mtime_ns))


def check(job):
    compiled = rules()
    if job not in {name for name, _ in compiled}:
        sys.exit("::error::%s has no line in .github/select" % job)
    read = [p for p in tracked() if (ROOT / p).stat().st_atime > UNREAD]
    if not read:
        sys.exit("::error::%s read no file: was `lanes.py start` run?" % job)
    # A path no line names starts every job.
    missed = [p for p in read if job not in (due(p, compiled) or [job])]
    for path in missed:
        print("%s reads %s, which starts only: %s" % (job, path, ", ".join(due(path, compiled))))
    print("%s read %d files, %d do not start it" % (job, len(read), len(missed)))
    if missed:
        sys.exit("::error::add them to the lines of %s in .github/select" % job)


if __name__ == "__main__":
    if sys.argv[1:] == ["start"]:
        start()
    elif len(sys.argv) == 3 and sys.argv[1] == "check":
        check(sys.argv[2])
    elif len(sys.argv) == 3 and sys.argv[1] == "due":
        print("\n".join(due(sys.argv[2])))
    else:
        sys.exit(__doc__)
