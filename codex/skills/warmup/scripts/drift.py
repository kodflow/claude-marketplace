"""CLAUDE.md files older than the code they cover, worst first. Each file counts against its deepest CLAUDE.md.
Prints: <commits since>\t<modified, uncommitted>\t<untracked code files>\t<CLAUDE.md>"""
import os
import re
import subprocess
import sys

# Ignored CLAUDE.md files under these folders are copies; claude-md.sh holds the same two lists.
SKIP = re.compile(r"(^|/)(\.git|node_modules|vendor|\.worktrees|worktrees|\.venv|venv|dist|build|target|bin"
                  r"|third_party|testdata|zig-out|zig-cache|__pycache__|logs|audits)/")
VENDORED = re.compile(r"(^|/)(vendor|node_modules|third_party|testdata)/")


def git(*args):
    run = subprocess.run(["git", "--no-optional-locks", *args], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    return os.fsdecode(run.stdout).split("\0") if run.returncode == 0 else []


def mtime(path):
    return os.lstat(path).st_mtime if os.path.lexists(path) else float("inf")


def owners(path):
    if path.endswith(".md") or VENDORED.search(path):
        return []
    folder = os.path.dirname(path)
    while folder and folder not in docs:
        folder = os.path.dirname(folder)
    return docs.get(folder, [])


os.chdir("".join(git("rev-parse", "--show-toplevel")).rstrip("\n") or sys.exit("drift.py: not a git work tree"))
if git("rev-parse", "--is-shallow-repository") == ["true\n"]:
    print("SKIPPED (shallow clone, no history): the commits are not counted", file=sys.stderr)
tracked = set(git("ls-files", "-z"))
others = ["ls-files", "-z", "--others", "--exclude-standard"]
ignored = {f for f in git(*others, "--ignored", "--", "*CLAUDE.md", "*AGENTS.md") if not SKIP.search(f)}
found = [f for f in tracked | ignored | set(git(*others)) if os.path.isfile(f) and not VENDORED.search(f)]
# AGENTS.md counts only where the repository has no CLAUDE.md: Claude Code reads it then.
docs, text, commits = {}, {}, {}  # files of each folder, file each one is dated by, times of the commits that changed its code
for doc in ([f for f in found if os.path.basename(f) == "CLAUDE.md"] or [f for f in found if os.path.basename(f) == "AGENTS.md"]):
    docs.setdefault(re.sub(r"(^|/)\.claude$", "", os.path.dirname(doc)), []).append(doc)  # .claude/CLAUDE.md: the folder above
    real = os.path.relpath(os.path.realpath(doc))  # a link is dated by the file of the repository it names
    text[doc], commits[doc] = doc if real.startswith("../") else real, []
written = set()  # reached the commit that last wrote it; the others are dated by modification time
time, names = 0, set()
for token in git("log", "-z", "-c", "--no-renames", "--no-show-signature", "--name-only", "--format=%x01%ct") + ["\x010"]:
    token = token.lstrip("\n")
    if token.startswith("\x01"):
        written |= names & tracked
        for doc in {d for n in names for d in owners(n) if text[d] not in written}:
            commits[doc].append(time)
        time, names = int(token[1:]), set()
    elif token:
        names.add(token)

dirty = {f: [0, 0] for f in commits}
for entry in filter(None, git("status", "--porcelain", "-z", "-uall", "--no-renames")):
    for doc in owners(entry[3:]):
        if text[doc] in written or mtime(entry[3:]) > mtime(text[doc]):
            dirty[doc][entry.startswith("??")] += 1

sys.stdout.reconfigure(errors="surrogateescape")
rows = [(sum(text[f] in written or t > mtime(text[f]) for t in times), *dirty[f], f) for f, times in commits.items()]
for row in sorted((r for r in rows if any(r[:3])), key=lambda r: (-r[0], -r[1], -r[2], r[3])):
    print(*row, sep="\t")
