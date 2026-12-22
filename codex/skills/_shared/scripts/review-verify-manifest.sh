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
#    files: [{path, class, hunks, symbols: [], to_read: []}]}
# `symbols` are the names of what changed. An item of `to_read` is one thing to
# read, with its lines at HEAD:
#   name@first-last  a changed function, or a changed type beside one; two of the
#                    same name are two items
#   @first-last      a hunk: of a config or iac file, of a code file when no
#                    function is found in it, or when it also changes code that
#                    stands in no definition (comments, imports and lone brackets
#                    are not asked for)
#
# --print-claude-md prints the CLAUDE.md files that doc-sync asks for, one a
# line, and exits 0. A name that holds a line break is printed as a JSON string.
#
# --print-sources FILE prints, of the new files in FILE, those that are source, build or
# infrastructure files by their name or extension. The others (a report, a log, a cache,
# a build folder, an unknown extension) are what tools write. A zero byte ends each path, there and here.
#
# manifest.json, written by review-manifest.sh:
#   facts      the output of --print-facts
#   tiers      [{tool, status, exit, findings}], one per row of _table.tsv
#   reviewed   [{file, symbol, line, checked}]
#   claude_md  [{path, status, line | finding}]
#   uninspected  what nobody finished reading
#
# Checks:
#   facts      diff_hash, hunks_total and each file (class, hunks, symbols,
#              to_read) equal what git gives now.
#   coverage   each item of `to_read` has a `reviewed` entry of its own; a code,
#              config or iac file without a hunk has at least one. An entry
#              counts when it gives the name of the item, or none for a hunk, a
#              line that stands in it, and a `checked` sentence that does not
#              stand on more than three items.
#   tiers      _table.tsv is there when the diff has a code, config or iac
#              file; each of its rows is in the manifest with the same status,
#              exit and count, each tool that ran left its .out file, and
#              one declared absent left none. The row `tree` says `changed` when
#              a file moved after the setup, in the diff or not: the tools read
#              something else, and nothing of it counts.
#   doc-sync   each CLAUDE.md that exists at HEAD on the touched directories
#              and their parents is listed: `current` with a whole line of the
#              file, `needs-update` with a finding, or `updated` when the diff
#              changes it, and only then. <dir>/.claude/CLAUDE.md counts for <dir>. One in a
#              third-party folder is not asked for, nor one without a word. An
#              entry for a file that does not exist fails, and so does a file
#              that git cannot give. That a file was named with a real line does
#              not prove that it is up to date.
#   tree       no file moved since the setup (review-moved.sh, with the run.env beside
#              the manifest).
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

REPO="" BASE="" HEAD="" MANIFEST="" DET="" PATHSPEC="" PRINT="" MOVED=""
while [ $# -gt 0 ]; do
  case "$1" in
    --repo|--base|--head|--manifest|--det|--pathspec|--print-sources)
      [ $# -ge 2 ] || die "$1 needs a value"
      case "$1" in
        --repo) REPO=$2 ;; --base) BASE=$2 ;; --head) HEAD=$2 ;;
        --manifest) MANIFEST=$2 ;; --det) DET=$2 ;; --pathspec) PATHSPEC=$2 ;;
        --print-sources) PRINT=sources; MANIFEST=$2 ;;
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
  RUN="$(dirname "$MANIFEST")/run.env"
  if [ -f "$RUN" ]; then
    # shellcheck disable=SC1090,SC1091
    [ -n "$PATHSPEC" ] || PATHSPEC="$(. "$RUN" && printf '%s' "${PATHSPEC:-}")"
    # A tree made for the review is removed once it is over: nothing is left to compare.
    # shellcheck disable=SC1090,SC1091
    if (TREE="" CLEANUP=""; . "$RUN"; [ -z "$CLEANUP" ] || [ -d "$TREE" ]); then
      MOVED="$(bash "$(dirname "$0")/review-moved.sh" --env "$RUN" | tr -d '\r')" || MOVED="${MOVED:-not compared}"
    fi
  fi
fi

# -I: the current directory may be the reviewed tree, whose json.py must not load.
exec python3 -I - "$REPO" "$BASE" "$HEAD" "${PATHSPEC:-.}" "$PRINT" "$MANIFEST" "$DET" "$MOVED" <<'PY'
import hashlib, json, os, posixpath, re, subprocess, sys

repo, base, head, pathspec, wanted, manifest_path, det, moved = sys.argv[1:9]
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
GATED = ("code", "config", "iac")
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


# A new file is a source only when its name says so: tools write any other extension.
SOURCE = set("""go rs c h cc cpp cxx hpp hh hxx m mm java kt kts swift scala groovy gradle js jsx mjs cjs ts tsx mts cts
vue svelte php cs fs vb css scss sass less dart zig py pyi pyx ipynb rb pl pm lua hs elm ml mli clj cljs ex exs erl hrl jl r
nim cr d v sv vhd vhdl adb ads asm s sol sh bash zsh fish ksh bats ps1 psm1 bat cmd awk sql proto asn1 asn thrift graphql
tf tfvars hcl nomad rego cue nix yaml yml toml ini env properties conf cfg mk mak cmake am ac in bzl bazel csproj fsproj
vbproj sln props targets gemspec cabal service timer socket j2 tpl tmpl dockerfile""".split())
SOURCE_NAME = re.compile(
    r"(?:gnu)?makefile|(?:docker|container|jenkins|vagrant|rake|gem|pod|proc|just|tilt|earth|brew)file(?:\..*)?|justfile|"
    r"build|workspace|configure|go\.(?:mod|work)|cmakelists\.txt|(?:requirements|constraints)[^/]*\.txt|"
    r"(?:pom|build|ivy|web|androidmanifest)\.xml|"
    r"(?:package|composer|deno|angular|nx|turbo|lerna|biome|renovate|vercel|global|nuget|cdk|manifest|project|"
    r"[tj]sconfig[^/]*|appsettings[^/]*|\.[\w-]+rc|[^/]+\.config)\.json|\.[\w-]+rc")
# Folders that only reports and caches have; a report of coverage holds scripts and styles.
WRITTEN = re.compile(r"(?:^|/)(?:(?:htmlcov|lcov-report|\.nyc_output|test-results|playwright-report|allure-(?:results|report)|"
                     r"__pycache__|\.[\w-]*cache)/|coverage/.*\.(?:js|css)$)")
# Folders where a build puts what it makes, whatever its extension. A project may keep its
# sources under the same name: see is_built.
BUILT = re.compile(r"(?:^|/)(dist|build|out|target|\.next)(?=/)")
# The manifests whose tool writes in such a folder beside them.
BUILDER = {"dist": ("package.json", "pyproject.toml", "setup.py"),
           "build": ("package.json", "pyproject.toml", "setup.py", "build.gradle", "build.gradle.kts", "CMakeLists.txt"),
           "out": ("package.json",),
           "target": ("Cargo.toml", "pom.xml", "build.sbt"),
           ".next": ("package.json",)}
followed = None
# Tools write pages and data too: a file of these two kinds is theirs when its name, or
# that of a folder above it, says report.
REPORT = re.compile(r"(?:^|[^a-z])(?:coverage|reports?|results?|junit|lcov|htmlcov)(?:[^a-z]|$)")


def is_built(path):
    """In a build folder of which git follows no file at HEAD, or that stands at the top
    of the tree beside the manifest of a tool that writes there."""
    global followed
    for m in BUILT.finditer(path):
        if followed is None:
            followed = [text(p) for p in git("ls-tree", "-r", "-z", "--name-only", "--full-tree", head).split(b"\0") if p]
        folder = path[:m.end()] + "/"
        if (not any(p.startswith(folder) for p in followed)
                or folder.count("/") == 1 and any(p in followed for p in BUILDER[m.group(1)])):
            return True
    return False


def is_source(f):
    if classify(f) in ("binary", "lockfile", "generated", "vendored") or WRITTEN.search(f.path) or is_built(f.path):
        return False
    name = os.path.basename(f.path).lower()
    ext = name.rsplit(".", 1)[-1] if "." in name else ""
    if SOURCE_NAME.fullmatch(name):
        return True
    if ext in ("html", "json"):
        return not REPORT.search(f.path.lower())
    if ext == "d" and os.path.isfile(os.path.join(repo, f.path[:-2] + ".o")):
        return False                           # the dependencies that a C compiler lists
    return ext in SOURCE


if wanted == "sources":
    with open(manifest_path, "rb") as fh:
        asked = [p for p in fh.read().split(b"\0") if p]
    for p in asked:
        full = os.path.join(os.fsencode(repo), p)
        start = b""
        if os.path.isfile(full) and not os.path.islink(full):
            with open(full, "rb") as fh:
                start = fh.read(8000)
        elif os.path.isdir(full):              # a repository of its own
            continue
        f = File("A", 0, text(p), text(p), "100644", "")
        f.binary, f.source = b"\0" in start, text(start)
        if is_source(f):
            sys.stdout.buffer.write(p + b"\0")
    sys.exit(0)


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
       r"partial|open|data|async|unsafe|override|implicit|private_class_method|pub(?:\([^)]*\))?|"
       r"template\s*<[^>]*>|typedef)\s+)*")
FUNCS = [re.compile(p) for p in (
    r"\bfunc\s+(?:\([^)]*\)\s*)?([A-Za-z_]\w*)\s*[(<\[]",
    MOD + r"def\s+(?:self\.)?([A-Za-z_]\w*)",
    r"\bfunction\s*\*?\s+([A-Za-z_]\w*)\s*[(<]",
    r"^\s*function\s+([A-Za-z_]\w*)\s*(?:\{|$)",
    r"\bfn\s+([A-Za-z_]\w*)\s*[(<]",
    MOD + r"sub\s+([A-Za-z_]\w*)",
    MOD + r"(?:const|let|var)\s+([A-Za-z_$][\w$]*)\s*(?::[^=]+)?=\s*(?:async\s+)?"
          r"(?:function\b|\([^)]*\)[^=]*=>|\w+\s*=>)",
)]
TYPES = [re.compile(p) for p in (
    MOD + r"(?:class|struct|interface|trait|enum(?:\s+class)?|type|namespace|module|protocol|"
          r"record|object)\s+([A-Za-z_]\w*)",
    MOD + r"impl(?:<[^>]*>)?\s+(?:[\w:<>]+\s+for\s+)?([A-Za-z_]\w*)",
)]
# name(...) and its opening brace: a method, a C or a shell function. A statement
# with a block has the same shape.
HEAD = (r"^\s*(?!(?:if|for|foreach|while|switch|match|return|else|elif|when|with|unless|until|go|defer|"
        r"select|case|do|new|throw|yield|await|guard|synchronized|using|lock|catch|try|loop)\b)"
        r"(?:[\w$<>\[\],.:*&?~@]+\s+)*[*&]*(?:\w+::)*~?([A-Za-z_$][\w$]*)\s*\(")
# What follows the name of a type: `struct foo *f(int x) {` is a function, not a type.
TYPE_REST = re.compile(r"\s*(?:<[^()]*>\s*)?(?:$|[({]|:(?!:)|@|(?:extends|implements|permits|with|where|private|"
                       r"protected|internal|public|constructor)\b)")
METHOD = re.compile(HEAD + r"(?:[^()]|\([^()]*\))*\)[^;=(){}]*\{")
HEAD = re.compile(HEAD)
REMARK = ("//", "#", "@", "*", "/*", "--")
# Marks by language: `/*)` is a branch of a shell `case`, and three quotes are two
# strings in Go. A mark read in the wrong language hides the code below it.
SLASH = set("""go rs c h cc cpp cxx hpp hh hxx m mm java kt kts swift scala groovy gradle js jsx mjs cjs ts tsx
mts cts vue svelte php cs css scss less dart sql v sv sol d proto zig""".split())
TRIPLE = {'"""': set("py pyi java kt kts swift scala groovy gradle cs dart ex exs jl".split()),
          "'''": set("py pyi groovy gradle dart".split())}
DASHES = set("sql lua hs elm adb ads vhd vhdl".split())
# Where `name(...) {` inside a function can only be a method, never a call with a block.
METHODS_ONLY = set("js jsx mjs cjs ts tsx mts cts vue svelte java cs php dart".split())
STRING = re.compile(r"\"(?:\\.|[^\"\\])*\"|'(?:\\.|[^'\\])*'")
IMPORT = re.compile(r"(?:import\b(?!\s*\(\s*\S)|from\b.*\bimport\b|(?:package|using|use|include)\b(?!\s*[(.=])|#\s*(?:include|import)\b|"
                    r"(?:require|require_once|require_relative)\b[\s(]*[\"'][^\"']*[\"']\s*\)?\s*;?$)")


def extension(path):
    name = os.path.basename(path).lower()
    return name.rsplit(".", 1)[-1] if "." in name else ""


def opens(s, ext):
    """The mark that a line opens and leaves open: a block comment, a text in three quotes."""
    if ext in SLASH and s.startswith("/*") and "*/" not in s:
        return "*/"
    marks, i = [q for q in TRIPLE if ext in TRIPLE[q]], 0
    while marks and i < len(s):
        q = next((q for q in marks if s.startswith(q, i)), None)
        if q:
            end = s.find(q, i + 3)
            if end < 0:
                return q
            i = end + 3
            continue
        if s[i] == "#" and ext in ("py", "pyi") or s.startswith("//", i) and ext in SLASH:
            break
        m = STRING.match(s, i)
        i = m.end() if m else i + 1
    return None


def last_lines(lines):
    """The last line that holds each closing mark: one that never closes opens nothing."""
    return dict((q, max([k for k, l in enumerate(lines) if q in l] or [-1])) for q in ("*/", '"""', "'''"))


def asides(lines, ext):
    """For each line, whether it is no code to read: blank, a comment, an import, a bracket."""
    out, comment, block, last = [], None, False, last_lines(lines)
    for k, line in enumerate(lines):
        s = line.strip()
        if comment:
            out.append(not s.partition(comment)[2].strip())
            comment = None if comment in s else comment
            continue
        if block:                              # the names of an import on several lines
            out.append(True)
            block = not re.search(r"[)}]", s)
            continue
        if ext in SLASH and s.startswith("/*"):
            if "*/" in s:
                out.append(not s.rpartition("*/")[2].strip())
            else:
                out.append(last["*/"] > k)
                comment = "*/" if last["*/"] > k else None
            continue
        # `#` opens a directive or an attribute in C, Rust and C#, `--x` an option in a shell.
        if ext == "php":
            remark = re.match(r"//|\*(?:\s|/|$)|#(?!\[)", s)
        elif ext in SLASH or ext in DASHES:
            remark = re.match(r"//|\*(?:\s|/|$)" if ext in SLASH else r"--", s) or ext == "sql" and s.startswith("--")
        else:
            remark = re.match(r"#(?!!)", s)
        said = not remark and IMPORT.match(s) and not re.search(r";\s*[^\s/]", s)
        out.append(bool(remark or said) or not re.search(r"\w", s))
        block = bool(said and re.search(r"[({][^)}]*$", s))
    return out


def body_of(s, name):
    """What follows a name on its line, without arguments nor type parameters: the braces
    left are those of a body."""
    s, was = name + strip_noise(s).partition(name)[2], None
    while s != was:
        was, s = s, re.sub(r"\([^()]*\)|(?<=\w)<[^<>();]*>", " ", s)
    return s.split("(")[0]


def strip_noise(s):
    s = re.sub(r"/\*.*?\*/", " ", s)
    for q in ('"', "'", "`"):
        s = re.sub(r"%s(?:\\.|[^%s\\])*%s" % (q, q, q), " ", s)
    for mark in ("//", "#"):
        at = s.find(mark)
        if at != -1:
            s = s[:at]
    return s


class Def:
    def __init__(self, name, func, first, last):
        self.name, self.func, self.first, self.last, self.flat = name, func, first, last, False

    def __str__(self):
        return "%s@%d-%d" % (self.name, self.first, self.last)


def definition(lines, k):
    """(name, is a function, by its shape alone) for line k, None when it defines nothing."""
    s = strip_noise(lines[k])
    for p in FUNCS:
        m = p.search(s)
        if m:
            return m.group(1), True, False
    if HEAD.match(s):
        k += 1                                 # the arguments, then a brace on its own line
        while s.count("(") > s.count(")") and k < len(lines) and len(s) < 2000:
            s += " " + strip_noise(lines[k])
            k += 1
        if k < len(lines) and lines[k].strip().startswith("{"):
            s += " {"
        m = METHOD.match(s)
        if m and m.group(1) not in ("function", "func", "fn", "if", "for", "while", "switch", "catch"):
            t = TYPES[0].search(s)             # `class A(x) : B(x) {` is a type
            if t and TYPE_REST.match(s, t.end()):
                return t.group(1), False, False
            return m.group(1), True, True
    for p in TYPES:
        m = p.search(s)
        if m and m.group(1) not in KEYWORDS:
            return m.group(1), False, False
    return None


def indent(line):
    return len(line.expandtabs()) - len(line.expandtabs().lstrip())


def flat(s):
    """A function written as one expression, without a brace: `f = x => y`, `def f(x) = y`."""
    head, arrow, body = strip_noise(s).rpartition("=>")
    if arrow and re.match(MOD + r"(?:const|let|var)\b", head):
        return "{" not in body
    s = re.sub(r"\([^()]*\)", " ", strip_noise(s))
    return bool(re.match(MOD + r"def\b[^{]*\s=(?:\s[^{]*)?$", s))


def scan(lines, ext):
    """The definitions of a text, in order, each with the lines it holds: up to its
    closing brace, else up to the next line that its indentation leaves out."""
    found, still, quiet, python, last = [], [], None, ext in ("py", "pyi"), last_lines(lines)
    for k, line in enumerate(lines):
        s = line.strip()
        if quiet:                              # a block comment, a text in three quotes
            if quiet in s:                     # and what follows may open another
                quiet = opens(s.partition(quiet)[2], ext)
                quiet = quiet if quiet and last[quiet] > k else None
            continue
        if not s or len(s) > 2000 or s.startswith("*"):
            continue
        mark = opens(s, ext)
        quiet = mark if mark and last[mark] > k else None
        if quiet == "*/":
            continue
        width = indent(line)
        what = definition(lines, k)
        over = [n for n, (w, d) in enumerate(still) if d.flat and w >= width]
        if over and s[0] not in ")]}{":        # an expression ends with its indentation
            for w, d in still[over[0]:]:
                d.last = k
            del still[over[0]:]
        if what and what[2] and ext not in METHODS_ONLY:
            around = [d for w, d in still if w < width]
            if around and around[-1].func:     # a call that takes a block, a loop macro
                what = None
        closes = not python and re.match(r"\}|end\b(?!\s*=)", s) and not s.endswith("{")
        if what or closes or (python and s[0] not in ")]}#"):
            while still and still[-1][0] >= width:
                w, d = still.pop()
                d.last = k + 1 if closes and w == width else k
        if what:
            d = Def(what[0], what[1], k + 1, len(lines))
            found.append(d)
            bare = body_of(s, d.name)
            opened = k + 1 < len(lines) and lines[k + 1].strip().startswith("{")
            if opened:                         # `f(): { a: number }`, its body on the next line
                bare = re.sub(r":\s*\{[^{}]*\}\s*$", "", bare)
            if not python and (bare.count("{") == bare.count("}") > 0
                               or ("{" not in bare and bare.rstrip().endswith(";"))):
                d.last = k + 1
            else:
                d.flat = not python and flat(s) and not opened
                still.append((width, d))
    for d in found:                            # what stands above the next one is not its end
        while d.last > d.first and (not lines[d.last - 1].strip()
                                    or lines[d.last - 1].strip().startswith(REMARK)):
            d.last -= 1
    return found


def hunk_span(f, h):
    """The lines of a hunk, all of them in the file."""
    if f.status == "D" or not f.lines:
        start, n = h["old"]
        return max(start, 1), max(start + n - 1, 1)
    start, n = h["new"]
    if n:
        return start, start + n - 1
    return max(start, 1), min(start + 1, len(f.lines))   # a removal: the lines around it


def targets(f):
    """The names that changed in a file, and what has to be read, with its lines."""
    if f.cls not in GATED:
        return [], []
    whole = [Def("", False, *hunk_span(f, h)) for h in f.hunks]
    if f.cls != "code" or f.status == "D" or not f.lines:
        return [], whole
    ext = extension(f.path)
    known, aside = scan(f.lines, ext), asides(f.lines, ext) + [True, True]
    inner = [None] * (len(f.lines) + 2)
    for d in known:                            # the innermost comes last
        inner[d.first:d.last + 1] = [d] * (d.last + 1 - d.first)
    out, changed_names = {}, {}
    for h, hunk in zip(f.hunks, whole):
        here, loose = {}, False
        n = h["new"][0] + (0 if h["new"][1] else 1)
        added, k = {}, n
        for kind, _ in h["lines"]:
            if kind == "+" and inner[k] and inner[k].first == k:
                added[inner[k].name] = inner[k]
            k += kind != "-"
        before = [line for kind, line in h["lines"] if kind != "+"]
        gone, past = dict((d.first - 1, d) for d in scan(before, ext)), asides(before, ext)
        last, o = inner[n - 1], 0
        for kind, line in h["lines"]:
            s = line.strip()
            if kind == "-":
                if o in gone:                  # removed, or only its first line changed
                    d = gone[o]
                    last = added.pop(d.name, None) or Def(d.name, d.func, hunk.first, hunk.last)
                elif last and n - 1 == last.last and indent(line) <= indent(f.lines[last.first - 1]):
                    last = None                # right after the end of a definition
                at = last
            else:
                at = last = inner[n]
            if kind != " " and s:
                if at:
                    here[str(at)] = at
                elif not (past[o] if kind == "-" else aside[n - 1]):
                    loose = True
            n += kind != "-"
            o += kind != "+"
        changed_names.update((d.name, None) for d in here.values())
        if loose or not any(d.func for d in here.values()):
            if not loose:
                here = {}
            here[str(hunk)] = hunk
        out.update(here)
    return list(changed_names), sorted(out.values(), key=lambda d: (d.first, -d.last))


for f in files:
    f.cls = classify(f)
    f.lines = (f.source or "").split("\n")
    if not f.lines[-1]:
        f.lines.pop()
    f.symbols, f.targets = targets(f)
    f.to_read = [str(d) for d in f.targets]
facts = {"diff_hash": diff_hash, "hunks_total": sum(len(f.hunks) for f in files),
         "base": base, "head": head,
         "files": [{"path": f.path, "class": f.cls, "hunks": len(f.hunks), "symbols": f.symbols,
                    "to_read": f.to_read}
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
        for k in ("class", "hunks", "symbols", "to_read"):
            if got.get(k) != e[k]:
                bad.append("%s: %s is %s, the manifest says %s"
                           % (e["path"], k, json.dumps(e[k]), json.dumps(got.get(k))))
    bad += ["%s: not in the diff" % p for p in said]
    report("facts", bad, "diff_hash, hunks and files match git")


def names(symbol):
    return re.findall(r"[A-Za-z_$][\w$]*", str(symbol or ""))


def target(f, symbol, line):
    """The item that an entry covers, or None and why it covers none."""
    exact = [d for d in f.targets if str(d) == symbol]
    parts = names(symbol.split("@")[0])
    named = exact or [d for d in f.targets if d.name and parts and d.name == parts[-1]]
    # A line of a hunk may carry any name: that of what was read there.
    fits = named or [d for d in f.targets if not d.name]
    if not fits:
        return None, "not a changed symbol"
    inside = [d for d in fits if d.first <= line <= d.last]
    return (inside[-1], "") if inside else (
        None, "line %s is outside %s" % (line or "missing", ", ".join(map(str, fits[:5]))))


def check_coverage():
    by_path = dict((f.path, f) for f in files)
    good, refused, sentences = {}, {}, {}
    for e in rows("reviewed"):
        path, checked = rel(e.get("file")), one_line(e.get("checked"))
        f = by_path.get(path)
        if f is None:
            refused.setdefault(path, []).append("not a file of the diff")
            continue
        symbol = one_line(e.get("symbol"))
        label = symbol[:60] or "(no symbol)"
        try:
            line = int(str(e.get("line")).strip())
        except ValueError:
            line = 0
        item = None
        # A pure mode change or an empty file has no hunk, so no line to cite.
        if f.targets:
            item, why = target(f, symbol, line)
            if item is None:
                refused.setdefault(path, []).append("%s: %s" % (label, why))
                continue
        if len(checked.split()) < 3:
            refused.setdefault(path, []).append("%s: `checked` is not a sentence" % label)
            continue
        key = (path, str(item or ""))
        good.setdefault(path, set()).add(str(item or ""))
        # The same sentence with only the name of the symbol replaced is the same sentence.
        same = checked.lower()
        for n in names(symbol.split("@")[0]) + [os.path.basename(path)]:
            same = re.sub(r"(?<!\w)%s(?!\w)" % re.escape(n.lower()), "@", same)
        sentences.setdefault(re.sub(r"\d+", "0", same), {"text": checked, "on": set()})["on"].add(key)

    bad = ["\"%s\": the same sentence on %d symbols" % (s["text"][:90], len(s["on"]))
           for s in sentences.values() if len(s["on"]) > 3]
    total = 0
    for f in files:
        if f.cls not in GATED:
            continue
        have = good.get(f.path, set())
        total += len(f.to_read) or 1
        missing = [s for s in f.to_read if s not in have]
        if missing:
            more = " and %d more" % (len(missing) - 20) if len(missing) > 20 else ""
            bad.append("%s: not reviewed: %s%s" % (f.path, ", ".join(missing[:20]), more))
        elif not have:
            bad.append("%s: no entry for this %s file" % (f.path, f.cls))
        else:
            continue
        bad += ["  entry refused: %s" % why for why in refused.get(f.path, [])[:20]]
    report("coverage", bad, "%d symbols, hunks and files have their entry" % total)


def check_tiers():
    bad, table = [], []
    try:
        with open(os.path.join(det, "_table.tsv"), encoding="utf-8", errors="replace") as fh:
            table = [l.rstrip("\r\n").split("\t") for l in fh if l.strip()]
    except OSError:
        pass
    if not table and any(f.cls in GATED for f in files):
        bad.append("_table.tsv is missing or empty while the diff has code: run review-tiers.sh")
    if any(row[0] == "tree" and row[1:2] == ["changed"] for row in table):
        bad.append("tree: not that of the setup (%s): run review-setup.sh again"
                   % ", ".join((row + [""] * 5)[4] for row in table if row[0] == "tree"))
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
if moved:
    report("tree", ["the tree is not that of the setup (%s): what was read there is not the reviewed commit, "
                    "run review-setup.sh again" % one_line(moved)], "")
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
