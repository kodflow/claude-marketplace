#!/usr/bin/env bash
# review-verify-manifest.sh - recompute what a review covered, and refuse an
# approval when the manifest does not match git and the captured tool output.
#
# Usage:
#   review-verify-manifest.sh --repo DIR --base SHA --head SHA --manifest FILE --det DIR
#   review-verify-manifest.sh --repo DIR --base SHA --head SHA --print-facts
#   review-verify-manifest.sh --repo DIR --base SHA --head SHA --print-claude-md
#
# --pathspec PATH limits the diff to one path. Without it, a run.env beside the
# manifest gives the path the review was opened with.
#
# --print-facts prints the work list of the reviewers and exits 0:
#   {diff_hash, hunks_total, base, head,
#    files: [{path, class, hunks, symbols: []}]}
#
# --print-claude-md prints the CLAUDE.md files that doc-sync asks for, one a
# line, and exits 0. A name that holds a line break is printed as a JSON string.
#
# manifest.json, written by review-manifest.sh:
#   facts      the output of --print-facts
#   tiers      [{tool, status, exit, findings}], one per row of _table.tsv
#   reviewed   [{file, symbol, line, checked}]
#   claude_md  [{path, status, line | finding}]
#   uninspected  what nobody finished reading
#
# Checks:
#   facts      diff_hash, hunks_total and each file (class, hunks, symbols)
#              equal what git gives now.
#   coverage   each changed symbol of a code file has a `reviewed` entry; a
#              code, config or iac file without symbols has at least one. An
#              entry counts when its symbol is in the list, its line falls in a
#              changed hunk or in the function around it, and its `checked`
#              sentence does not stand on more than three symbols.
#   tiers      _table.tsv is there when the diff has a code, config or iac
#              file; each of its rows is in the manifest with the same status,
#              exit and count, each tool that ran left its .out file, and
#              one declared absent left none.
#   doc-sync   each CLAUDE.md that exists at HEAD on the touched directories
#              and their parents is listed: `current` with a whole line of the
#              file, `needs-update` with a finding, or `updated` when the diff
#              changes it, and only then. <dir>/.claude/CLAUDE.md counts for <dir>. One in a
#              third-party folder is not asked for, nor one without a word. An
#              entry for a file that does not exist fails, and so does a file
#              that git cannot give. That a file was named with a real line does
#              not prove that it is up to date.
#   approval   `uninspected` is empty.
#
# Exit: 0 COVERAGE LISTED | 1 a check failed | 2 valid, `uninspected` not empty
#       3 usage or environment
# A 0 says that everything was listed and matches git. It says nothing of the
# quality of the reading.
set -uo pipefail

PROG="$(basename "$0")"
die() { printf '%s: error: %s\n' "$PROG" "$*" >&2; exit 3; }
usage() { sed -n '2,/^set -uo/p' "$0" | sed -e '/^set -uo/d' -e 's/^# \{0,1\}//'; }

REPO="" BASE="" HEAD="" MANIFEST="" DET="" PATHSPEC="" PRINT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --repo|--base|--head|--manifest|--det|--pathspec)
      [ $# -ge 2 ] || die "$1 needs a value"
      case "$1" in
        --repo) REPO=$2 ;; --base) BASE=$2 ;; --head) HEAD=$2 ;;
        --manifest) MANIFEST=$2 ;; --det) DET=$2 ;; --pathspec) PATHSPEC=$2 ;;
      esac
      shift 2 ;;
    --print-facts|--print-claude-md) PRINT=${1#--print-}; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1 (see --help)" ;;
  esac
done
[ -n "$REPO" ] || die "--repo is required"
[ -n "$BASE" ] || die "--base is required"
[ -n "$HEAD" ] || die "--head is required"
for t in git python3; do
  command -v "$t" >/dev/null 2>&1 || die "required tool not found: $t"
done
git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1 || die "not a git repository: $REPO"
REPO="$(git -C "$REPO" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$REPO")"
for r in "$BASE" "$HEAD"; do
  git -C "$REPO" rev-parse --verify --quiet "$r^{commit}" >/dev/null ||
    die "not a commit of this repository (shallow clone?): $r"
done
if [ -z "$PRINT" ]; then
  [ -n "$MANIFEST" ] || die "--manifest is required"
  [ -n "$DET" ] || die "--det is required"
  [ -f "$MANIFEST" ] || die "manifest not found: $MANIFEST"
  [ -d "$DET" ] || die "directory of the tool output not found: $DET"
  if [ -z "$PATHSPEC" ] && [ -f "$(dirname "$MANIFEST")/run.env" ]; then
    # shellcheck disable=SC1090,SC1091
    PATHSPEC="$(. "$(dirname "$MANIFEST")/run.env" && printf '%s' "${PATHSPEC:-}")"
  fi
fi

# -I: the current directory may be the reviewed tree, whose json.py must not load.
exec python3 -I - "$REPO" "$BASE" "$HEAD" "${PATHSPEC:-.}" "$PRINT" "$MANIFEST" "$DET" <<'PY'
import hashlib, json, os, posixpath, re, subprocess, sys

repo, base, head, pathspec, wanted, manifest_path, det = sys.argv[1:8]
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace", newline="\n")


def git(*args, data=None):
    r = subprocess.run(["git", "-C", repo] + list(args), input=data,
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if r.returncode != 0:
        sys.stderr.write("review-verify-manifest: git %s: %s\n"
                         % (args[0], r.stderr.decode("utf-8", "replace").strip()))
        sys.exit(3)
    return r.stdout


def text(b):
    return b.decode("utf-8", "replace")


def diff(*args):
    # Every setting of the user that changes the bytes of a patch is pinned here.
    # The path is a real one, brackets included, never a pattern.
    return git("--literal-pathspecs", "-c", "core.quotepath=false", "-c", "core.autocrlf=false",
               "-c", "diff.renames=true", "-c", "diff.noprefix=false",
               "-c", "diff.mnemonicPrefix=false", "-c", "diff.suppressBlankEmpty=false",
               "-c", "diff.interHunkContext=0", "-c", "diff.algorithm=default",
               "-c", "diff.relative=false", "diff", "-O/dev/null", "--no-ext-diff", "--no-textconv", "--no-color", "--submodule=short",
               "--ignore-submodules=none", "--src-prefix=a/", "--dst-prefix=b/", "-U3", *args,
               "%s...%s" % (base, head), "--", pathspec)


# ---- the changed files ------------------------------------------------------
class File:
    def __init__(self, status, sim, old, path, mode, blob):
        self.status, self.sim, self.old, self.path = status, sim, old, path
        self.mode, self.blob = mode, blob
        self.hunks, self.binary, self.source = [], False, None


files = []
raw = diff("--raw", "--no-abbrev", "-z").split(b"\0")
i = 0
while i < len(raw) and raw[i]:
    omode, nmode, oblob, nblob, st = text(raw[i]).lstrip(":").split(" ")
    old = path = text(raw[i + 1])
    i += 2
    if st[0] in "RC":
        path = text(raw[i])
        i += 1
    gone = st[0] == "D"
    files.append(File(st[0], int(st[1:] or 0), old, path,
                      omode if gone else nmode, oblob if gone else nblob))

num = diff("--numstat", "-z").split(b"\0")
i = 0
binary = set()
while i < len(num) and num[i]:
    a, d, p = text(num[i]).split("\t", 2)
    i += 1
    if not p:                                  # a rename: old and new path follow
        p = text(num[i + 1])
        i += 2
    if a == "-" and d == "-":
        binary.add(p)
for f in files:
    f.binary = f.path in binary

patch = diff()
diff_hash = hashlib.sha256(patch).hexdigest()

# The patch gives the files in the order of --raw; a type change makes two sections.
order = []
for f in files:
    order += [f, f] if f.status == "T" else [f]
cur, section, left = None, -1, [0, 0]
for line in patch.split(b"\n"):
    if left[0] > 0 or left[1] > 0:             # inside a hunk: count its lines down
        kind = line[:1]
        if kind == b"\\":
            continue
        if kind in (b" ", b"-"):
            left[0] -= 1
        if kind in (b" ", b"+"):
            left[1] -= 1
        cur.hunks[-1]["lines"].append((text(kind), text(line[1:])))
    elif line.startswith(b"diff --git "):
        section += 1
        cur = order[section] if section < len(order) else None
    elif line.startswith(b"@@") and cur is not None:
        m = re.match(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@(.*)$", text(line))
        o, on, n, nn = (int(x) if x is not None else 1 for x in m.groups()[:4])
        left = [on, nn]
        cur.hunks.append({"old": (o, on), "new": (n, nn), "ctx": m.group(5), "lines": []})

# ---- the content of the changed files, in one call --------------------------
want = [f for f in files if not f.binary and f.mode != "160000"]
if want:
    out = git("cat-file", "--batch", data="".join(f.blob + "\n" for f in want).encode())
    at = 0
    for f in want:
        end = out.index(b"\n", at)
        header = out[at:end].split()
        at = end + 1
        if len(header) == 3:
            f.source = text(out[at:at + int(header[2])])
            at += int(header[2]) + 1

# ---- class ------------------------------------------------------------------
LOCK = {"package-lock.json", "yarn.lock", "pnpm-lock.yaml", "cargo.lock", "go.sum",
        "poetry.lock", "gemfile.lock", "composer.lock"}
MARKS = ("do not edit", "autogenerated", "@generated", "code generated by")


def classify(f):
    name, low = os.path.basename(f.path).lower(), f.path.lower()
    ext = name.rsplit(".", 1)[-1] if "." in name else ""
    if f.binary:
        return "binary"
    if f.status == "R" and f.sim == 100:
        return "rename"
    if name in LOCK or f.mode == "160000":     # a submodule is a pinned dependency
        return "lockfile"
    if (re.search(r"(_generated\.|\.pb\.|_pb2\.py$|\.gen\.)", low)
            or re.search(r"(^|/)openapi", low)
            or any(k in "\n".join((f.source or "").split("\n")[:5]).lower() for k in MARKS)):
        return "generated"
    if re.search(r"(^|/)(vendor|node_modules|third_party|\.venv|Pods|\.cargo)/", f.path):
        return "vendored"
    if ext in ("tf", "tfvars", "hcl", "proto", "asn1", "asn"):
        return "iac"
    if name == "dockerfile" or name.endswith(".dockerfile"):
        return "iac"
    if re.search(r"(^|/)(k8s|helm|charts|ansible|\.github/workflows)/", f.path):
        return "iac"
    if ext in ("json", "yaml", "yml", "toml", "ini", "env", "properties", "conf", "cfg"):
        return "config"
    if ext in ("md", "rst", "txt", "adoc") or re.search(r"(^|/)docs/", f.path):
        return "docs"
    return "code"


# ---- symbols ----------------------------------------------------------------
KEYWORDS = set("""if for while switch return else elif do case default func def function fn sub
class struct interface trait enum impl type typedef namespace module package protocol record
object public private protected static final async await virtual override abstract sealed partial
readonly internal friend inline extern register volatile constexpr noexcept template typename
decltype auto using import from export where with try catch except finally throw throws raise
match when select go defer chan range in is as and or not lambda pub mut ref new delete goto
break continue yield assert sizeof typeof operator unsafe extends implements void const let var
val true false nil null none self this super base int uint float double char bool byte rune
short long signed unsigned string str error any dynamic print println echo""".split())
MOD = (r"^\s*(?:(?:export|default|public|private|protected|internal|static|final|abstract|sealed|"
       r"partial|open|data|async|unsafe|pub(?:\([^)]*\))?|template\s*<[^>]*>|typedef)\s+)*")
DEFS = [re.compile(p) for p in (
    r"\bfunc\s+(?:\([^)]*\)\s*)?([A-Za-z_]\w*)",
    r"\bdef\s+(?:self\.)?([A-Za-z_]\w*)",
    r"\bfunction\s*\*?\s+([A-Za-z_]\w*)",
    r"\bfn\s+([A-Za-z_]\w*)",
    MOD + r"sub\s+([A-Za-z_]\w*)",
    MOD + r"(?:class|struct|interface|trait|enum(?:\s+class)?|type|namespace|module|protocol|"
          r"record|object)\s+([A-Za-z_]\w*)",
    MOD + r"impl(?:<[^>]*>)?\s+(?:[\w:<>]+\s+for\s+)?([A-Za-z_]\w*)",
    MOD + r"(?:const|let|var)\s+([A-Za-z_$][\w$]*)\s*(?::[^=]+)?=\s*(?:async\s+)?"
          r"(?:function\b|\([^)]*\)[^=]*=>|\w+\s*=>)",
    r"^\s*([A-Za-z_]\w*)\s*\(\)\s*(?:\{|$)",
)]
CALL = re.compile(r"([A-Za-z_]\w*)\s*\(")


def strip_noise(s):
    s = re.sub(r"/\*.*?\*/", " ", s)
    for q in ('"', "'", "`"):
        s = re.sub(r"%s(?:\\.|[^%s\\])*%s" % (q, q, q), " ", s)
    for mark in ("//", "#"):
        at = s.find(mark)
        if at != -1:
            s = s[:at]
    return s


def defs(line):
    s = strip_noise(line)
    found = [m.group(1) for p in DEFS for m in [p.search(s)] if m]
    return [n for n in dict.fromkeys(found) if n.lower() not in KEYWORDS]


def context(ctx):
    """The function git names after @@: a definition, or the name before '('."""
    found = defs(ctx)
    if found:
        return found[:1]
    m = CALL.search(strip_noise(ctx))
    return [m.group(1)] if m and len(m.group(1)) > 1 and m.group(1).lower() not in KEYWORDS else []


def symbols(f):
    if f.cls != "code" or f.status == "D":
        return []
    found, fence = {}, False
    for h in f.hunks:
        last = (context(h["ctx"]) or [None])[0]
        for kind, line in h["lines"]:
            s = line.strip()
            if s.startswith("```"):
                fence = not fence
                continue
            if fence or not s:
                continue
            here = defs(line)
            if here:
                last = here[0]
                if kind != " ":
                    found.update(dict.fromkeys(here))
            elif kind != " " and last:
                found[last] = None             # an edit in a body belongs to its function
    return list(found)


for f in files:
    f.cls = classify(f)
    f.symbols = symbols(f)
facts = {"diff_hash": diff_hash, "hunks_total": sum(len(f.hunks) for f in files),
         "base": base, "head": head,
         "files": [{"path": f.path, "class": f.cls, "hunks": len(f.hunks), "symbols": f.symbols}
                   for f in files]}
if wanted == "facts":
    print(json.dumps(facts, indent=1, ensure_ascii=False))
    sys.exit(0)

# ---- the CLAUDE.md files of the touched folders and their parents -----------
# Third-party text is never the project's instructions. The scripts of /warmup
# hold the same list.
THIRD_PARTY = re.compile(r"(^|/)(vendor|node_modules|third_party|testdata)/")


def has_word(s):
    return any(c.isalnum() for c in s)


def files_at_head():
    """{path: (mode, blob)} of the reviewed commit, the paths in bytes."""
    found = {}
    for line in git("ls-tree", "-r", "-z", "--full-tree", head).split(b"\0"):
        if line:
            meta, path = line.split(b"\t", 1)
            mode, kind, blob = meta.split(b" ")
            if kind == b"blob":
                found[path] = (mode, text(blob))
    return found


def text_at_head(path, tree):
    """The text of a file, read through a symbolic link; empty for a link whose
    target is missing or outside the repository, None when git cannot give it."""
    # --batch takes one name a line: a name with a line break is read by its blob.
    for _ in range(40):
        if b"\n" not in path:
            break
        if path not in tree:
            return None
        mode, blob = tree[path]
        body = git("cat-file", "blob", blob)
        if mode != b"120000":
            return text(body)
        path = posixpath.normpath(posixpath.join(posixpath.dirname(path), body))
        if path.startswith((b"/", b"../")):
            return ""
    else:
        return ""
    out = git("cat-file", "--batch", "--follow-symlinks", data=head.encode() + b":" + path + b"\n")
    first, _, rest = out.partition(b"\n")
    if re.match(br"[0-9a-f]+ blob \d+$", first):
        return text(rest[:int(first.split(b" ")[2])])
    if re.match(br"([0-9a-f]+ tree|dangling|symlink|loop|notdir) \d+$", first):
        return ""
    return None


changed = set()
for f in files:
    changed.update((f.path, f.old) if f.status == "R" else (f.path,))


def claude_files():
    """The paths of the commit, and {path: text} of the CLAUDE.md files to check."""
    want = set()
    for p in changed:
        d = os.path.dirname(p)
        while d:
            want.update((d + "/CLAUDE.md", d + "/.claude/CLAUDE.md"))
            d = os.path.dirname(d)
        want.update(("CLAUDE.md", ".claude/CLAUDE.md"))
    tree = files_at_head()
    listed = dict((text(p), p) for p in tree)
    body = dict((p, text_at_head(listed[p], tree))
                for p in want if p in listed and not THIRD_PARTY.search(p))
    # A file without a word has no line to quote; one that git did not give stays.
    return listed, dict((p, s) for p, s in body.items() if s is None or has_word(s))


if wanted == "claude-md":
    body = claude_files()[1]
    for p in sorted(body):
        print(json.dumps(p, ensure_ascii=False) if re.search(r'^"|[\x00-\x1f]', p) else p)
    unread = [p for p in sorted(body) if body[p] is None]
    for p in unread:
        sys.stderr.write("review-verify-manifest: error: git did not give %s\n" % json.dumps(p))
    sys.exit(3 if unread else 0)

# ---- the checks -------------------------------------------------------------
GATED = ("code", "config", "iac")
failed = []


def report(name, problems, good):
    if problems:
        failed.append(name)
        print("[FAIL] %s:" % name)
        for p in problems[:40]:
            print("        %s" % p)
        if len(problems) > 40:
            print("        and %d more" % (len(problems) - 40))
    else:
        print("[PASS] %s: %s" % (name, good))


try:
    with open(manifest_path, encoding="utf-8", errors="replace") as fh:
        man = json.load(fh)
except (OSError, ValueError) as e:
    sys.stderr.write("review-verify-manifest: error: manifest unreadable: %s\n" % e)
    sys.exit(3)
if not isinstance(man, dict):
    sys.stderr.write("review-verify-manifest: error: the manifest is not a JSON object\n")
    sys.exit(3)


def rows(key, where=None):
    v = (man if where is None else where).get(key)
    return [e for e in v if isinstance(e, dict)] if isinstance(v, list) else []


def rel(p):
    p = str(p or "")                           # a name may start or end with a space
    while p.startswith("./"):
        p = p[2:]
    return p


def one_line(v):
    return " ".join(str(v if v is not None else "").split())


def check_facts():
    mine = man.get("facts") if isinstance(man.get("facts"), dict) else {}
    bad = []
    for k in ("diff_hash", "hunks_total"):
        if mine.get(k) != facts[k]:
            bad.append("%s: git says %s, the manifest %s" % (k, facts[k], mine.get(k)))
    said = dict((e.get("path"), e) for e in rows("files", mine))
    for e in facts["files"]:
        got = said.pop(e["path"], None)
        if got is None:
            bad.append("%s: not in the manifest" % e["path"])
            continue
        for k in ("class", "hunks", "symbols"):
            if got.get(k) != e[k]:
                bad.append("%s: %s is %s, the manifest says %s"
                           % (e["path"], k, json.dumps(e[k]), json.dumps(got.get(k))))
    bad += ["%s: not in the diff" % p for p in said]
    report("facts", bad, "diff_hash, hunks and files match git")


def spans(f):
    """Line ranges an entry may cite: the changed hunks, and the functions around them."""
    side = "old" if f.status == "D" else "new"
    out = []
    for h in f.hunks:
        start, n = h[side]
        out.append((max(start, 1), start + max(n, 1)))
    if f.cls == "code" and f.source is not None:
        lines = f.source.split("\n")
        starts = [k for k, l in enumerate(lines, 1) if defs(l)] + [len(lines) + 1]
        for a, b in zip(starts, starts[1:]):
            if any(a <= hi and lo < b for lo, hi in list(out)[:len(f.hunks)]):
                out.append((a, b - 1))
        # A nested definition hides the outer one: accept up to the definition git names.
        for h in f.hunks:
            for name in context(h["ctx"]):
                at = [k for k in starts[:-1] if k <= h[side][0] and name in defs(lines[k - 1])]
                if at:
                    out.append((at[-1], h[side][0]))
    return out


def names(symbol):
    return re.findall(r"[A-Za-z_$][\w$]*", str(symbol or ""))


def check_coverage():
    by_path = dict((f.path, f) for f in files)
    ranges = dict((f.path, spans(f)) for f in files)
    good, refused, sentences = {}, {}, {}
    for e in rows("reviewed"):
        path, checked = rel(e.get("file")), one_line(e.get("checked"))
        f = by_path.get(path)
        if f is None:
            refused.setdefault(path, []).append("not a file of the diff")
            continue
        parts = names(e.get("symbol"))
        symbol = str(e.get("symbol") or "").strip()
        if f.symbols:
            if symbol not in f.symbols:
                symbol = parts[-1] if parts and parts[-1] in f.symbols else None
            if symbol is None:
                refused.setdefault(path, []).append(
                    "%s: not a changed symbol" % (one_line(e.get("symbol"))[:60] or "(empty)"))
                continue
        label = symbol or "(no symbol)"
        try:
            line = int(str(e.get("line")).strip())
        except ValueError:
            line = 0
        # A pure mode change or an empty file has no hunk, so no line to cite.
        if f.hunks and not any(a <= line <= b for a, b in ranges[path]):
            refused.setdefault(path, []).append(
                "%s: line %s is outside the changed hunks and their function"
                % (label, one_line(e.get("line"))[:20] or "missing"))
            continue
        if len(checked.split()) < 3:
            refused.setdefault(path, []).append("%s: `checked` is not a sentence" % label)
            continue
        key = (path, symbol if f.symbols else "%s:%d" % (symbol, line))
        good.setdefault(path, set()).add(symbol)
        # The same sentence with only the name of the symbol replaced is the same sentence.
        same = checked.lower()
        for n in parts + [os.path.basename(path)]:
            same = re.sub(r"(?<!\w)%s(?!\w)" % re.escape(n.lower()), "@", same)
        sentences.setdefault(re.sub(r"\d+", "0", same), {"text": checked, "on": set()})["on"].add(key)

    bad = ["\"%s\": the same sentence on %d symbols" % (s["text"][:90], len(s["on"]))
           for s in sentences.values() if len(s["on"]) > 3]
    total = 0
    for f in files:
        if f.cls not in GATED:
            continue
        have = good.get(f.path, set())
        total += len(f.symbols) or 1
        missing = [s for s in f.symbols if s not in have] if f.symbols else []
        if missing:
            more = " and %d more" % (len(missing) - 20) if len(missing) > 20 else ""
            bad.append("%s: not reviewed: %s%s" % (f.path, ", ".join(missing[:20]), more))
        elif not have:
            bad.append("%s: no entry for this %s file" % (f.path, f.cls))
        else:
            continue
        bad += ["  entry refused: %s" % why for why in refused.get(f.path, [])[:20]]
    report("coverage", bad, "%d changed symbols and files have their entry" % total)


def check_tiers():
    bad, table = [], []
    try:
        with open(os.path.join(det, "_table.tsv"), encoding="utf-8", errors="replace") as fh:
            table = [l.rstrip("\r\n").split("\t") for l in fh if l.strip()]
    except OSError:
        pass
    if not table and any(f.cls in GATED for f in files):
        bad.append("_table.tsv is missing or empty while the diff has code: run review-tiers.sh")
    said = dict((str(t.get("tool")), t) for t in rows("tiers"))
    for row in table:
        tool, status, code, count = (row + ["", "", ""])[:4]
        t = said.pop(tool, None)
        if t is None:
            bad.append("%s: in the table, not in the manifest" % tool)
            continue
        if status == "ran" and code not in ("", "0"):
            status = "failed"
        got = t.get("status")
        if got != status and not (got == "ran" and status == "failed"):
            bad.append("%s: the table says %s, the manifest %s" % (tool, status, got))
        out = os.path.join(det, re.sub(r"[^a-zA-Z0-9]", "_", tool) + ".out")
        if status not in ("ran", "failed"):
            if os.path.exists(out):
                bad.append("%s: declared %s, but %s holds its output" % (tool, status, os.path.basename(out)))
            continue
        for k, v in (("exit", code), ("findings", count)):
            if str(t.get(k)) != v:
                bad.append("%s: %s is %s in the table, %s in the manifest" % (tool, k, v, t.get(k)))
        try:
            with open(out, "rb") as fh:
                lines = fh.read().count(b"\n")
        except OSError:
            bad.append("%s: no captured output (%s)" % (tool, os.path.basename(out)))
            continue
        if str(lines) != count:
            bad.append("%s: %s lines captured, the table says %s" % (tool, lines, count))
    bad += ["%s: in the manifest, not in the table" % t for t in said]
    report("tiers", bad, "%d rows match the captured output" % len(table))


def check_doc_sync():
    listed, body = claude_files()
    have = dict((rel(e.get("path")), e) for e in rows("claude_md"))
    # A file that the change deletes is in the diff, and may be reported.
    bad = ["%s: listed, but there is no such file at the reviewed commit" % p
           for p in sorted(have) if p not in listed and p not in changed]
    bad += ["%s: `updated`, but the diff does not change it" % p for p in sorted(have)
            if have[p].get("status") == "updated" and p in listed and p not in changed]
    for p in sorted(body):
        e = have.get(p)
        status = e.get("status") if e else None
        if e is None:
            bad.append("%s: exists on a touched path, not listed" % p)
        elif body[p] is None:
            bad.append("%s: git did not give its text" % p)
        elif status == "current":
            quoted = str(e.get("line") or "").strip()
            if not quoted:
                bad.append("%s: `current` needs the `line` that was checked" % p)
            elif not has_word(quoted) or quoted not in [l.strip() for l in body[p].splitlines()]:
                bad.append("%s: the quoted `line` is not a whole line of the file" % p)
        elif status == "needs-update":
            if not str(e.get("finding") or "").strip():
                bad.append("%s: `needs-update` needs a `finding`" % p)
        elif status != "updated":
            bad.append("%s: status %s is not current, needs-update or updated" % (p, status))
    report("doc-sync", bad, "%d CLAUDE.md listed" % len(body) if body
           else "not applicable, no CLAUDE.md on the touched paths")


print("review-verify-manifest: %s...%s%s" % (base[:12], head[:12],
                                             "" if pathspec == "." else " -- " + pathspec))
check_facts()
check_coverage()
check_tiers()
check_doc_sync()
left = man.get("uninspected") or []
if left:
    print("[FAIL] approval: not inspected:")
    for u in (left if isinstance(left, list) else [left])[:40]:
        print("        %s" % one_line(u if isinstance(u, str) else json.dumps(u)))
print("")
if failed:
    print("VERIFIER: FAIL (%s)" % ", ".join(failed))
    sys.exit(1)
if left:
    print("VERIFIER: FAIL (approval)")
    sys.exit(2)
print("COVERAGE LISTED")
PY
