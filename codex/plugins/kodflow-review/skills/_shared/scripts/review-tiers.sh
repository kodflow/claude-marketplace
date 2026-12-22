#!/usr/bin/env bash
# review-tiers.sh - run the linters, scanners, build and tests that fit the
# diff, in $TREE, and write down what each one really answered.
#
# Usage: review-tiers.sh --env RUN [--no-exec | --exec-approved]
#   --no-exec         no build, no test, no linter that runs the project's code
#   --exec-approved   the user agreed to run third-party code
# With THIRD_PARTY=1 in run.env, nothing of the project runs without
# --exec-approved: those rows are `absent`, with the reason.
#
# Writes one $DET/<tool>.out per tool and, once all have ended, $DET/_table.tsv
# with one row per tool. No table means that the run was cut short.
#   tool <TAB> status <TAB> exit <TAB> lines of output <TAB> reason
#   ran      exit 0
#   failed   another exit; 124 is the time limit
#   absent   not installed, or not run: the reason says which. Never a pass
#   na       nothing for it in this project
# and one row `tree`, `same`, or `changed` when a file moved after the setup, in the diff
# or not (review-moved.sh): the other rows then do not speak for the reviewed commit.
# A run that executes starts from nothing. One that does not keeps the rows and the
# output of what an earlier run executed: a red test does not become absent.
# The .out name is the tool column with every other character than a letter or a
# digit replaced by `_`. Only a file that the table names counts.
#
# Time limits, in seconds: REVIEW_TOOL_TIMEOUT (180), REVIEW_TEST_TIMEOUT (600)
# for build and tests.
#
# Exit: 0 table written | 2 usage
# shellcheck disable=SC2030,SC2031,SC2317  # PATH is local on purpose; each_root calls by name
set -uo pipefail
PROG="$(basename "$0")"
usage() { printf '%s: %s\nusage: %s --env RUN [--no-exec | --exec-approved]\n' "$PROG" "$1" "$PROG" >&2; exit 2; }
RUN="" NOEXEC="" APPROVED=0
while [ $# -gt 0 ]; do
  case "$1" in
    --env) [ $# -ge 2 ] || usage "--env needs a value"; RUN=$2; shift 2 ;;
    --no-exec) NOEXEC="not run: --no-exec"; shift ;;
    --exec-approved) APPROVED=1; shift ;;
    -h|--help) sed -n '2,/^set -uo/p' "$0" | sed -e '/^set -uo/d' -e '/^# shellcheck/d' -e 's/^# \{0,1\}//'; exit 0 ;;
    *) usage "unknown argument: $1" ;;
  esac
done
[ -f "$RUN" ] || usage "run.env not found: ${RUN:-(none given)}"
if [ -n "$NOEXEC" ] && [ "$APPROVED" -eq 1 ]; then usage "--no-exec and --exec-approved exclude each other"; fi
TREE="" DET="" SCRATCH="" BASE="" HEAD="" THIRD_PARTY=0
# shellcheck disable=SC1090
. "$RUN"
[ -d "$TREE" ] || usage "the reviewed tree is gone: ${TREE:-(none)}. Run review-setup.sh again"
[ -f "$SCRATCH/files.tsv" ] || usage "no files.tsv in ${SCRATCH:-(no SCRATCH)}"
[ -d "$DET" ] || usage "no folder for the output: ${DET:-(no DET)}"
if [ "$THIRD_PARTY" = 1 ] && [ "$APPROVED" -eq 0 ] && [ -z "$NOEXEC" ]; then
  NOEXEC="not run: third-party code"
fi

TABLE="$DET/_table.part" EARLIER="$DET/_table.earlier"
if [ -n "$NOEXEC" ]; then
  cat "$EARLIER" "$TABLE" "$DET/_table.tsv" 2>/dev/null > "$DET/_table.new"
  mv -f "$DET/_table.new" "$EARLIER"
else
  rm -f "$EARLIER" "$DET"/*.out
fi
rm -f "$DET/_table.tsv"
: > "$TABLE"
RUN_TIMEOUT="${REVIEW_TOOL_TIMEOUT:-180}"
TEST_TIMEOUT="${REVIEW_TEST_TIMEOUT:-600}"
# macOS ships no timeout(1); coreutils installs it as gtimeout.
TIMEOUT_BIN="$(command -v timeout || command -v gtimeout || true)"
# The tools leave nothing in the reviewed tree.
export PYTHONDONTWRITEBYTECODE=1 CI=1 NO_COLOR=1
# They send nothing about this run either.
export SEMGREP_SEND_METRICS=off SEMGREP_ENABLE_VERSION_CHECK=0 TRIVY_DISABLE_TELEMETRY=true TRIVY_SKIP_VERSION_CHECK=true
if [ -f "$TREE/Cargo.toml" ] && ! git -C "$TREE" check-ignore -q target 2>/dev/null; then
  export CARGO_TARGET_DIR="$SCRATCH/cargo-target"
fi

slug() { printf '%s' "${1//[^a-zA-Z0-9]/_}"; }
row() { printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5" >> "$TABLE"; }
na() { row "$1" na "" 0 "$2"; }
# absent LABEL REASON: unless an earlier run executed it, whose row then stays.
absent() {
  local was="" out
  out="$DET/$(slug "$1").out"
  [ ! -f "$EARLIER" ] || was="$(LABEL="$1" awk -F'\t' '$1 == ENVIRON["LABEL"] && ($2 == "ran" || $2 == "failed") { r = $0 } END { print r }' "$EARLIER")"
  if [ -n "$was" ] && [ -f "$out" ]; then printf '%s\n' "$was" >> "$TABLE"; return 0; fi
  rm -f "$out"                       # cut short before its row: no result
  row "$1" absent "" 0 "$2"
}
# taken SLUG: another row of this run already has that .out file.
taken() { cut -f1 "$TABLE" | sed 's/[^a-zA-Z0-9]/_/g' | grep -Fqx -- "$1"; }

WHERE=.            # folder of the tree a tool runs in
LOCAL_BIN=""       # a tool the project installs itself, looked up last
place() { [ "$WHERE" = . ] || printf ' [%s]' "$WHERE"; }
# labelled LABEL: with its folder, and ` +` when another row has its .out file. The same
# for a tool that is skipped: its earlier row is looked up by that name.
labelled() {
  local label
  label="$1$(place)"
  while taken "$(slug "$label")"; do label="$label +"; done
  printf '%s' "$label"
}
# bounded LIMIT LABEL COMMAND...
bounded() {
  local to=$1 label=$2 out rc=0 lines reason=""
  shift 2
  label="$(labelled "$label")"
  if ! (PATH="$PATH$LOCAL_BIN"; command -v "$1" >/dev/null 2>&1); then
    absent "$label" "not installed"
    return 0
  fi
  out="$DET/$(slug "$label").out"
  if [ -n "$TIMEOUT_BIN" ]; then
    (PATH="$PATH$LOCAL_BIN"; cd "$TREE/$WHERE" && "$TIMEOUT_BIN" -k 10 "$to" "$@") </dev/null > "$out" 2>&1 || rc=$?
    if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then
      reason="stopped after ${to}s"
      printf '\nTIMEOUT after %ss\n' "$to" >> "$out"
    fi
  else
    (PATH="$PATH$LOCAL_BIN"; cd "$TREE/$WHERE" && "$@") </dev/null > "$out" 2>&1 || rc=$?
    reason="no time limit on this host"
    printf '\nUNBOUNDED: no timeout or gtimeout on this host\n' >> "$out"
  fi
  lines="$(wc -l < "$out")"; lines=${lines//[^0-9]/}
  if [ "$rc" -eq 0 ]; then row "$label" ran 0 "$lines" "$reason"; else row "$label" failed "$rc" "$lines" "$reason"; fi
}
# scan LABEL COMMAND...: reads files only.
scan() { bounded "$RUN_TIMEOUT" "$@"; }
# project_in LIMIT LABEL COMMAND...: loads configuration or code of the project.
project_in() {
  if [ -n "$NOEXEC" ]; then absent "$(labelled "$2")" "$NOEXEC"; return 0; fi
  LOCAL_BIN=":$TREE/node_modules/.bin"
  bounded "$@"
  LOCAL_BIN=""
}
project() { project_in "$RUN_TIMEOUT" "$@"; }
suite() { project_in "$TEST_TIMEOUT" "$@"; }      # build and tests

changed_has() { cut -f1 "$SCRATCH/files.tsv" | grep -Eq "$1"; }
# collect REGEX: the changed files a tool can open, in CHANGED, and COUNT for the label.
collect() {
  local f class rest
  CHANGED=()
  while IFS="$(printf '\t')" read -r f class rest; do
    case "$class" in generated|vendored|binary) continue ;; esac
    if printf '%s\n' "$f" | grep -Eq "$1" && [ -f "$TREE/$f" ]; then CHANGED+=("./$f"); fi
  done < "$SCRATCH/files.tsv"
  COUNT="${#CHANGED[@]} files"
  [ "${#CHANGED[@]}" -gt 0 ]
}
# each_root REGEX MARKER FUNCTION: run it in the folder of the nearest MARKER
# above each changed file, or at the top when there is none.
each_root() {
  local dirs
  dirs="$(cut -f1 "$SCRATCH/files.tsv" | grep -E "$1" | while IFS= read -r f; do
    d=$f
    while [ "$d" != . ]; do
      d="$(dirname "$d")"
      if [ -f "$TREE/$d/$2" ]; then printf '%s\n' "$d"; break; fi
    done
  done | sort -u)"
  while IFS= read -r WHERE; do "$3"; done <<EOF
${dirs:-.}
EOF
  WHERE=.
}
# moved [--made]: what in the tree is no longer the reviewed commit.
moved() { bash "$(dirname "$0")/review-moved.sh" --env "$RUN" "$@" | tr '\t' ' ' | tr -d '\r'; }
# tree_row: once, as soon as a file moved, else at the end. The rows kept from an
# earlier run keep what was said of their tree.
MOVED=""
tree_row() {
  if [ "$1" = end ]; then moved --made >/dev/null; fi
  [ -z "$MOVED" ] || return 0
  MOVED="$(moved)" || MOVED="${MOVED:-not compared}"
  if [ -z "$MOVED" ] && [ -f "$EARLIER" ]; then
    MOVED="$(awk -F'\t' '$1 == "tree" && $2 == "changed" { r = $5 } END { print r }' "$EARLIER")"
  fi
  if [ -n "$MOVED" ]; then row tree changed "" 0 "$MOVED"; elif [ "$1" = end ]; then row tree same "" 0 ""; fi
}
tree_row start
state() { git -C "$TREE" status --porcelain 2>/dev/null; git -C "$TREE" diff 2>/dev/null | cksum; }
BEFORE="$(state)"

# ---- the project's own lint target, beside the linters of each language -------
MAKEFILE=""
for m in GNUmakefile makefile Makefile; do
  if [ -f "$TREE/$m" ]; then MAKEFILE="$TREE/$m"; break; fi
done
target() { [ -n "$MAKEFILE" ] && grep -Eq "^$1[[:space:]]*:([^=]|\$)" "$MAKEFILE"; }
# Options and commands that rewrite files. A reader such as `grep -w` is taken
# for one too: a linter left out is said, a tree changed under the review is not.
FIXES='(^|[[:space:]])(--?fix(-[a-z]+)?|--unsafe-fixes|--write|--in-place|--auto-?correct(-all)?|-l?w)([[:space:]=]|$)|(^|[[:space:]])(go fmt|go mod tidy|go generate|sed -i|perl -p?i|pre-commit run)'
FORMATS='(^|[[:space:]/])(cargo fmt|black|isort|ruff format|terraform fmt|buf format|clang-format -i)([[:space:]]|$)'
fixes_in() {
  printf '%s\n' "$1" | grep -Eo -- "$FIXES"
  printf '%s\n' "$1" | grep -E -- "$FORMATS" | grep -Ev -- '--check|--diff|-d ' | grep -Eo -- "$FORMATS"
}
# recipe_of FILE TARGET: what `make TARGET` would run, read as text: neither make nor
# anything of the project is started. The first line is empty, or the reason why text
# cannot tell, with exit 3; the lines that could be read follow in both cases.
recipe_of() {
  ${TIMEOUT_BIN:+"$TIMEOUT_BIN" "$RUN_TIMEOUT"} python3 -I - "$1" "$2" <<'PY'
import glob, os, re, sys
class Unknown(Exception):
    pass
TOP = os.path.dirname(sys.argv[1])
BAD = "$(eval)"                 # a value that text does not give
PATHS = {"MAKE": "make", "CURDIR": TOP, "RM": "rm -f", "SHELL": "/bin/sh", "MAKEFILE_LIST": os.path.basename(sys.argv[1])}
# What a function takes from outside the text: names or numbers, anything at all, a word
# that is there or not.
NAMES, ANY, MAYBE = "\1", "\2", "\3"
ARGS = {"subst": 3, "patsubst": 3, "filter": 2, "filter-out": 2, "word": 2, "wordlist": 3, "addsuffix": 2, "addprefix": 2,
        "join": 2, "if": 3, "foreach": 3, "or": 0, "and": 0, "call": 0}
ONE = ("strip sort words firstword lastword dir notdir suffix basename abspath realpath wildcard shell "
       "error info warning").split()
NOT_READ = "eval value origin flavor file guile let intcmp".split()
# The commands that $(shell) may run for a result of names or numbers, then those that may
# follow them in a pipe. Nothing here prints a word of its own, or the content of a file.
LISTS = re.compile(
    r"(?:cd \S+ && )?(?:pwd(?: -\w)?|nproc|uname(?: -\w+)*|date(?: -u)? [\"']?\+[\"']?%[\w%:./T-]*[\"']?|"
    r"go env GO(?:PATH|BIN|ROOT|OS|ARCH|VERSION|EXE|MODCACHE)|"
    r"go list(?!.* -f(?! ?['\"]?\{\{\.(?:Dir|ImportPath|Path)\}\}['\"]?(?: |$)))(?: .*)?|"
    r"git (?:ls-files|describe|merge-base|diff(?=.* --name-only))(?: .*)?|"
    r"git rev-parse(?: --(?:short(?:=\d+)?|show-toplevel|abbrev-ref))*(?: HEAD)?|"
    r"find(?!.* -(?:exec|ok|printf|fprint|fls|delete))(?: .*)?|ls(?: -[1d]+)?(?: [^-\s]\S*)*|"
    r"(?:basename|dirname)(?: (?!\S*/-)[^-\s]\S*)+)$")
# Their options that write a file, run a program, or print a word of their own.
WRITES = re.compile(r" --?(?:outp|line-|form|toolexec|mod[= ]mod\b)| -[\w-]*[{\1]")
QUOTED = r"(?:'[^']*'|\"[^\"]*\"|[^\s'\"-]\S*)"
PIPED = re.compile(
    r"(?:sort|uniq|wc)(?: -[A-Za-np-z\d]+)*$|(?:head|tail)(?: -n ?\d+| -\d+)?$|grep(?: -[vEFwixq]+)*(?: -e)? " + QUOTED + r"$|"
    r"tr (?:-d )?[^-]+$|cut(?: -[df] ?" + QUOTED + r"){1,2}$|xargs(?: -n ?1)? (?:dirname|basename)$|"
    r"awk '\{ ?print \$\w+ ?\}'$|sed (?:-E )?(?:-e )?(['\"])s([^\w\s-])[^-]*\2[^-]*\2g?\1$")
SAYS = re.compile(r"(echo(?: -n)?|which|command -v|type -p)((?: [^$`\\*?\[\];&|<>(){}~]*)?)$")
values, simple, rules, calls, absent, files, loose = {}, set(), {}, [0], [], [], []

def close(s, i):
    """The index after the reference that opens at s[i]."""
    pair, depth = {"(": ")", "{": "}"}[s[i]], 0
    for j in range(i, len(s)):
        depth += (s[j] == s[i]) - (s[j] == pair)
        if not depth:
            return j + 1
    raise Unknown("a reference that does not end")

def split(s, sep):
    """s at each `sep` that is outside a reference."""
    out, i, start = [], 0, 0
    while i < len(s):
        if s[i] == "$" and s[i + 1:i + 2] in ("(", "{"):
            i = close(s, i + 1)
            continue
        if s[i] in sep:
            out.append(s[start:i])
            start = i + 1
        i += 1
    return out + [s[start:]]

def expand(s, auto, depth=0):
    """s with its variables and the functions that text gives; NAMES, ANY or MAYBE for the others."""
    calls[0] += 1
    if depth > 40 or calls[0] > 20000 or len(s) > 200000:
        raise Unknown("too many references")
    out, i, size = [], 0, 0
    while i < len(s):
        if s[i] != "$" or i + 1 == len(s):
            j = s.find("$", i + 1)
            j = len(s) if j < 0 else j
            text, i = s[i:j], j
        elif s[i + 1] == "$":
            text, i = "$", i + 2
        elif s[i + 1] in "({":
            j = close(s, i + 1)
            text, i = refer(s[i + 2:j - 1], auto, depth + 1), j
        else:
            text, i = refer(s[i + 1], auto, depth + 1), i + 2
        out.append(text)
        size += len(text)
        if size > 200000:
            raise Unknown("too many references")
    return "".join(out)

def outside(s):
    return any(c in s for c in (NAMES, ANY, MAYBE))

def joined(words):
    """The words in one text, counted as they come."""
    out, size = [], 0
    for w in words:
        out.append(w)
        size += len(w) + 1
        if size > 200000:
            raise Unknown("too many references")
    return " ".join(out)

def patsubst(a, b, s):
    if not a or "\\" in a + b:
        raise Unknown("a pattern")
    pre, star, post = a.partition("%")

    def one(w):
        if star and len(w) >= len(pre + post) and w.startswith(pre) and w.endswith(post):
            return b.replace("%", w[len(pre):len(w) - len(post)], 1)
        return b if not star and w == a else w
    return joined(one(w) for w in s.split())

def dot(w):
    """Where the suffix of w starts for make: its last dot, even when the name starts with it."""
    i = w.rfind(".")
    return i if i > w.rfind("/") else len(w)

def lists(s):
    """Whether s is a command of LISTS, with its quotes and without."""
    bare = re.sub(r"['\"\\]", "", s)
    return LISTS.match(s) and LISTS.match(bare) and not WRITES.search(bare)

def dashed():
    """A file whose name could be read as an option."""
    return any(n.startswith("-") for n in os.listdir(TOP))

def shell(s):
    """The result of $(shell s), which is not run."""
    s = " ".join(re.sub(r"\d?>\s*(?:/dev/null|&1)", " ", s.replace(MAYBE, "")).split())
    bare = re.sub(r"^cd \S+ && ", "", s)
    if ANY in s or re.search(r"`|\$(?!\w+ ?\})|[;<>\n]|&", bare):
        return ANY
    out = []
    for one in re.split(r" ?\|\| ?", s):
        m = SAYS.match(one)
        steps = re.findall(r"(?:'[^']*'|\"[^\"]*\"|[^|'\"])+", one)
        if m:
            word = m.group(2).strip().replace("'", "").replace('"', "")
            out.append(word if m.group(1).startswith("echo") else MAYBE + word)
        elif one in ("true", ":"):
            pass
        elif lists(steps[0].strip()) and all(PIPED.match(p.strip()) for p in steps[1:]) and not dashed():
            out.append(NAMES)
        else:
            return ANY
    return " ".join(out)

def function(name, args, auto, depth):
    """The result of a function whose arguments are not expanded yet."""
    if name in NOT_READ:
        raise Unknown("a conditional or computed value" if name == "eval" else "$(%s)" % name)
    top = 1 if name in ONE else ARGS[name]
    if top and len(args) > top:
        args = args[:top - 1] + [",".join(args[top - 1:])]
    need = {"if": 2}.get(name, top or 1)
    if len(args) < need:
        raise Unknown("$(%s)" % name)
    if name == "foreach":
        var, over = expand(args[0], auto, depth).strip(), expand(args[1], auto, depth)
        if outside(var) or ANY in over or MAYBE in over:
            return ANY
        return joined(expand(args[2], dict(auto, **{var: w}), depth) for w in over.split())
    a = [expand(x, auto, depth) for x in args]
    if name == "call":
        name = a[0].strip()
        if name in ONE or name in ARGS or name in NOT_READ:
            return function(name, [x.replace("$", "$$") for x in a[1:]], auto, depth)
        given = dict((str(n), "") for n in range(10))
        given.update((str(n), x) for n, x in enumerate(a))
        return refer(name, dict(auto, **given), depth)
    if name in ("if", "or", "and"):
        if re.search(r"--check|--diff|-d ", " ".join(a)):
            raise Unknown("an option chosen by $(%s)" % name)
        if name == "if":
            return ANY if outside(a[0]) else a[1] if a[0].strip() else "".join(a[2:])
        for x in a:
            if outside(x):
                return ANY
            if bool(x.strip()) == (name == "or"):
                return x.strip()
        return "" if name == "or" else a[-1].strip()
    if name in ("error", "info", "warning"):
        return ""
    if name == "shell":
        return shell(a[0])
    if any(ANY in x for x in a):
        return ANY
    if name == "wildcard":
        return ANY if dashed() or re.search(r"(^|\s)-", a[0]) else NAMES
    if name in ("abspath", "realpath"):
        return NAMES if outside(a[0]) or name == "realpath" else " ".join(
            os.path.normpath(os.path.join(TOP, w)) for w in a[0].split())
    data = a[-1].split()
    if outside("".join(a)) and name not in ("strip", "dir", "notdir", "addprefix"):
        # The names go through, whatever is chosen or cut in them, unless a dash comes in.
        return ANY if MAYBE in "".join(a) or "-" in "".join(a[:-1]) or any(w[0] == "-" for w in data) else NAMES
    if name == "subst":
        if a[0] and a[2].count(a[0]) * len(a[1]) > 200000:
            raise Unknown("too many references")
        return a[2].replace(a[0], a[1]) if a[0] else a[2] + a[1]
    if name == "patsubst":
        return patsubst(a[0].strip(), a[1].strip(), a[2])
    if name in ("filter", "filter-out"):
        kept = set(w for w in data for p in a[0].split() if patsubst(p, "", w) != w or p == w)
        return " ".join(w for w in data if (w in kept) == (name == "filter"))
    if name in ("word", "wordlist"):
        try:
            first, last = int(a[0]), int(a[-2])
        except ValueError:
            raise Unknown("$(%s)" % name)
        return " ".join(data[max(first - 1, 0):last])
    if name == "join":
        left = a[0].split()
        return " ".join((left[n:n + 1] or [""])[0] + (data[n:n + 1] or [""])[0] for n in range(max(len(left), len(data))))
    return {"strip": lambda: " ".join(data), "sort": lambda: " ".join(sorted(set(data))), "words": lambda: str(len(data)),
            "firstword": lambda: "".join(data[:1]), "lastword": lambda: "".join(data[-1:]),
            "dir": lambda: " ".join((w.rpartition("/")[0] + "/") if "/" in w else NAMES + "/" if NAMES in w else "./" for w in data),
            "notdir": lambda: " ".join(w.rpartition("/")[2] for w in data),
            "suffix": lambda: " ".join(w[dot(w):] for w in data if w[dot(w):]),
            "basename": lambda: " ".join(w[:dot(w)] for w in data),
            "addsuffix": lambda: joined(w + a[0] for w in data),
            "addprefix": lambda: joined(a[0] + w for w in data)}[name]()

def refer(ref, auto, depth):
    m = re.match(r"([a-z-]+)(?:\s+(.*))?$", ref, re.S)
    if m and (m.group(1) in ONE or m.group(1) in ARGS or m.group(1) in NOT_READ) and (m.group(2) is not None or m.group(1) == "eval"):
        return function(m.group(1), split(m.group(2) or "", ","), auto, depth)
    if "$" in ref:
        raise Unknown("a computed name")
    m = re.match(r"([^:]+):([^=]*)=(.*)$", ref)
    if m:
        text, a, b = refer(m.group(1), auto, depth), m.group(2), m.group(3)
        if outside(text):
            raise Unknown("$(%s)" % ref)
        return patsubst(a, b, text) if "%" in a else patsubst("%" + a, "%" + b, text)
    if ref in auto:
        return auto[ref]
    if len(ref) == 2 and ref[0] in auto and ref[1] in "DF":
        return " ".join((os.path.dirname(w) or ".") if ref[1] == "D" else os.path.basename(w) for w in auto[ref[0]].split())
    if ref in values:
        return expand(values[ref], auto, depth)
    return PATHS.get(ref, os.environ.get(ref, ""))

def assign(name, op, value, sure):
    if op == "?" and (name in values or name in os.environ):
        return
    if op == "!":
        value = "$(shell %s)" % value
    if op.startswith(":") or (op == "+" and name in simple):
        try:
            value = expand(value, {}).replace("$", "$$")
        except Unknown:
            value = BAD
    if op == "+":
        value = values.get(name, os.environ.get(name, "").replace("$", "$$")) + " " + value
    elif op.startswith(":"):
        simple.add(name)
    else:
        simple.discard(name)
    values[name] = value if sure else BAD

def read(path, nest=0, seen=()):
    if path in seen or len(seen) > 20 or os.path.getsize(path) > 1000000:
        raise Unknown("an include")
    files.append(os.path.relpath(path, TOP))
    with open(path, encoding="utf-8", errors="replace") as fh:
        lines = re.sub(r"\\\r?\n[ \t]*", " ", fh.read()).splitlines()
    now, block = None, None      # the rules that take the next recipe lines; a define
    for line in lines:
        bare = line.strip()
        if block:
            if re.match(r"endef\b", bare):
                assign(block[0], block[1], "\n".join(block[2]), not nest)
                block = None
            else:
                block[2].append(line)
            continue
        if line.startswith("\t") and now is not None:
            for r in now:
                r["own"] = True
                r["run"].append(line if not nest else BAD)
            continue
        bare = re.sub(r"(^|[^\\])#.*", r"\1", bare).strip()
        if not bare:
            continue
        word = bare.split()[0]
        if re.match(r"(ifeq|ifneq|ifdef|ifndef)\b", bare):
            nest += 1
            continue
        if word in ("else", "endif"):
            nest -= word == "endif"
            continue
        if word in ("include", "-include", "sinclude"):
            names = expand(bare[len(word):], {})
            for p in names.split():
                found = [f for f in sorted(glob.glob(os.path.join(TOP, p))) if os.path.isfile(f)]
                if outside(names) or (not found and word == "include" and not nest):
                    raise Unknown("an include")
                if not found:
                    absent.append(p)
                for f in found:
                    read(f, nest, seen + (path,))
            now = None
            continue
        m = re.match(r"(?:override\s+|export\s+)*define\s+(\S+)\s*(\S*?)=?$", bare)
        if m:
            block = (m.group(1), m.group(2), [])
            continue
        if word == "undefine":
            values[bare.split()[-1]] = BAD
            continue
        if word in ("load", "-load"):
            raise Unknown("a loaded module")
        left = split(bare, ":=")[0]
        rest = bare[len(left):]
        m = re.match(r"(:{0,3})=\s*(.*)", rest, re.S)
        if m:
            op = m.group(1) or (left[-1:] if left[-1:] in ("?", "+", "!") else "")
            left = left[:-1] if op in ("?", "+", "!") else left
            left = re.sub(r"^\s*((override|export|private|unexport)\s+)*", "", left).strip()
            if left in (".RECIPEPREFIX", ".SECONDEXPANSION") or "$" in left:
                raise Unknown("a computed name" if "$" in left else left)
            assign(left, op, m.group(2), not nest)
            now = None
            continue
        if not rest:
            if word not in ("export", "unexport", "vpath") and not re.match(r"\$[({](info|warning|error)\s", bare):
                raise Unknown("a computed line")
            continue
        rest = rest.lstrip(":")
        parts = split(rest, ";")
        rule = {"run": [rest[len(parts[0]) + 1:]] if len(parts) > 1 else [], "own": len(parts) > 1, "needs": [], "why": ""}
        fuzzy = False
        try:
            names = expand(left, {}).rstrip("&").split()
        except Unknown:
            names = [ANY]
        # A rule for a target that text does not name in full: the names it could have.
        loose.extend(re.escape(n).replace(re.escape(NAMES), ".*").replace(re.escape(ANY), ".*").replace(re.escape(MAYBE), "")
                     for n in names if outside(n))
        if ".SECONDEXPANSION" in names:
            raise Unknown(".SECONDEXPANSION")
        try:
            needs = expand(parts[0], {})
            fuzzy = outside(needs)
            rule["needs"] = [n for n in needs.split() if n != "|"]
        except Unknown as e:
            rule["why"] = str(e)
        if nest or fuzzy or len(split(parts[0], ":=")) > 1:
            rule["why"] = "a conditional or computed rule"
        now = [rule]
        for n in names:
            rules.setdefault(n, []).append(rule)

MAKE = re.compile(r"""(?:^|[;&|({!]|\b(?:then|do|else)\s|-c\s*["'])\s*(?:(?:\w+=\S*|env|time|exec|command)\s+)*"""
                  r"""(?:[^\s;&|]*/)?g?make(?=[\s;&|)]|$)([^;&|)"']*)""")
BEFORE = re.compile(r"""\s*["']?(?:(?:\w+=(?:"[^"]*"|'[^']*'|\S*)|env|time|exec|command|nice|nohup|sudo|npx|xargs|-\S+)\s+)*""")

def harmless(line):
    """Whether what comes from outside the text can only be an argument in this line, not
    the command nor an option."""
    if ANY in line:
        return False
    for m in re.finditer(NAMES, line):
        after = line[m.end():]
        part = re.split(r"[;&|({`\n]|\b(?:then|do|else)\s|!\s", line[:m.start()])[-1]
        if re.match(r"\s*(?:eval|source|\.)\s", part) or \
                re.search(r"\b(?:\w*sh|python[\d.]*|perl|ruby|node)\s+(?:-\w+\s+)*-\w*[ce]\s", part):
            return False
        part = part[BEFORE.match(part).end():]
        if not re.search(r"\s", part):         # the command: its folder may come from there
            if not re.match(r"\w+=", part) and not re.match(r"""/[\w./-]*\w["']?(?:\s|$)""", after):
                return False
        elif re.match(r"""["']?-(?![A-Za-z]$)[^=]*$""", re.split(r"\s", part)[-1]):
            return False
    return True

# The files from which make's own rules write a target of the same name.
MADE_FROM = set(".o .c .cc .C .cpp .p .f .F .m .r .s .S .mod .sh .y .l".split())
SUFFIXES = MADE_FROM | set(".out .a .ln .ym .yl .sym .def .h .info .dvi .tex .texinfo .texi .txinfo .w .ch .web .elc .el".split())

def implied(name):
    """Whether a rule for several targets could give a recipe to this one."""
    there = os.path.exists(os.path.join(TOP, name))
    for key, given in rules.items():
        # A pattern without prerequisites leaves a file that exists as it is.
        if not any(r["own"] and (r["needs"] or r["why"] or not there or "%" not in key) for r in given):
            continue
        pre, star, post = key.partition("%")
        if star and any(len(n) > len(pre + post) and n.startswith(pre) and n.endswith(post) for n in (name, os.path.basename(name))):
            return True
        m = re.match(r"(\.[^./%]+)(\.[^./%]+)?$", key)
        known = SUFFIXES | set(n for r in rules.get(".SUFFIXES", []) for n in r["needs"])
        if key == ".DEFAULT" or m and set(g for g in m.groups() if g) <= known and name.endswith(m.group(2) or ""):
            return True
    if name in rules:
        for f in glob.glob(glob.escape(os.path.join(TOP, name)) + ".*"):
            if f[len(os.path.join(TOP, name)):] in MADE_FROM:
                return True
    return False

def phony(name):
    return any(name in r["needs"] for r in rules.get(".PHONY", []) if not r["why"])

def follow(name, done, out):
    if name in done:
        return
    done.add(name)
    if name not in rules and not os.path.exists(os.path.join(TOP, name)):
        raise Unknown("no plain rule for %s" % name)
    if not any(r["own"] for r in rules.get(name, [])) and \
            (any(re.match(n + "$", name) for n in loose) or not phony(name) and implied(name)):
        raise Unknown("no recipe of its own for %s" % name)
    for r in rules.get(name, []):
        if r["why"]:
            raise Unknown(r["why"])
        needs = " ".join(r["needs"])
        for n in r["needs"]:
            follow(n, done, out)
        for raw in r["run"]:
            auto = {"@": name, "<": (r["needs"] + [""])[0], "^": needs, "+": needs, "?": needs, "*": ""}
            subs = 0
            for line in expand(raw, auto).split("\n"):
                line = re.sub(r"^[\s@+-]+", "", line)
                if not line or line.startswith("#"):
                    continue
                plain = harmless(line)
                line = line.replace(MAYBE, "").replace(NAMES, "$?").replace(ANY, "$?")
                out.append(line)
                if not plain:
                    raise Unknown("a function decides of a command or an option")
                for m in MAKE.finditer(line):
                    subs += 1
                    goals = [w for w in m.group(1).split() if w not in ("-s", "-k", "--no-print-directory", "--silent")
                             and not re.match(r"-j(?:\d*|\$\?)$|\d*>", w)]
                    if not goals or re.search(r"(^|[\s;&|(])cd\s", line) or any(not re.match(r"[\w./][\w./-]*$", g) for g in goals):
                        raise Unknown("another make")
                    for g in goals:
                        follow(g, done, out)
            if not subs and re.search(r"\$[({]MAKE[)}]", raw):
                raise Unknown("another make")

out, why = [], ""
try:
    read(sys.argv[1])
    for p in files:                          # make writes its own files first when it can
        if any(r["run"] for r in rules.get(p, [])) or (not any(r["own"] for r in rules.get(p, [])) and implied(p)):
            raise Unknown("a rule for %s" % p)
    if any(p in rules for p in absent):      # make would write it, then read it
        raise Unknown("an include")
    follow(sys.argv[2], set(), out)
except (Unknown, RecursionError, OSError) as e:
    why = str(e) if isinstance(e, Unknown) else "unreadable"
sys.stdout.buffer.write("\n".join([" ".join(why.split())] + out + [""]).encode("utf-8", "replace"))
sys.exit(3 if why else 0)
PY
}
# node_scripts PACKAGE_JSON: the text of every script that the recipe on stdin calls, step
# by step, `pre` and `post` ones included. Exit 3 when a call is for another package.json, or
# when text does not say which script it names: an option before it that may take a value.
node_scripts() {
  python3 -I -c '
import fnmatch, json, re, sys
with open(sys.argv[1], encoding="utf-8") as fh:
    scripts = json.load(fh).get("scripts") or {}
ALONE = set("-s -q -d -dd -ddd -y --silent --quiet --verbose --yes --if-present --offline --prefer-offline --color --bun "
            "--ignore-scripts --foreground-scripts run run-script".split())
CALL = re.compile(r"(?:^|[\s;&|(])(npm|pnpm|yarn|bun|npm-run-all2?|run-s|run-p)((?:[ \t]+[^\s;&|()]+)+)")
todo, done, other = [sys.stdin.read()], set(), False
while todo:
    text = todo.pop()
    for m in CALL.finditer(text):
        words = [w.strip("\"" + chr(39)) for w in m.group(2).split()]
        many = m.group(1).startswith(("run-", "npm-run"))
        if not many and (any(re.match(r"(-C|--prefix|--cwd|--dir|--filter|-w|-r|--workspaces?|--recursive)(=|$)|workspaces?$", w) for w in words)
                         or re.search(r"(^|[\s;&|(])cd\s", text[:m.start(1)].split("\n")[-1])):
            other = True
        names = [w for w in words if not w.startswith("-") and w not in ("run", "run-script")]
        before = words[:words.index(names[0])] if names else words
        if not many and any(w not in ALONE and not re.match("--no-[a-z-]+$|--[a-z-]+=", w) for w in before) \
                or any("$" in n for n in (names if many else names[:1])):
            other = True
        for n in names if many else names[:1]:
            n = {"t": "test", "tst": "test"}.get(n, n)
            for s in fnmatch.filter(scripts, n.replace("**", "*")):
                for part in ("pre" + s, s, "post" + s):
                    if part in scripts and part not in done:
                        done.add(part)
                        todo.append(str(scripts[part]))
                        sys.stdout.buffer.write((str(scripts[part]) + "\n").encode("utf-8", "replace"))
sys.exit(3 if other else 0)
' "$1"
}
if ! target lint; then
  na "make lint" "no lint target"
elif [ -n "$NOEXEC" ]; then
  absent "make lint" "$NOEXEC"
elif ! command -v make >/dev/null 2>&1; then
  absent "make lint" "not installed"
else
  UNREAD=""
  RECIPE="$(recipe_of "$MAKEFILE" lint 2>/dev/null)" || { UNREAD="$(printf '%s\n' "$RECIPE" | sed -n 1p)"; UNREAD=${UNREAD:-unreadable}; }
  RECIPE="$(printf '%s\n' "$RECIPE" | sed 1d)"
  if [ -f "$TREE/package.json" ]; then
    CALLED="$(printf '%s\n' "$RECIPE" | node_scripts "$TREE/package.json" 2>/dev/null)" || UNREAD="${UNREAD:-a package script that is not in this package.json, or is not named plainly}"
    RECIPE="$RECIPE
$CALLED"
  fi
  HIT="$(fixes_in "$RECIPE" | head -1 | tr -s '[:space:]' ' ')"
  HIT=${HIT# }
  if [ -n "$HIT" ]; then
    absent "make lint" "not run: its recipe changes files (${HIT% })"
  elif [ -n "$UNREAD" ]; then
    absent "make lint" "not run: the text of the Makefile does not say what it does ($UNREAD)"
  else
    suite "make lint" make lint
  fi
fi

# ---- static analysis, per language -------------------------------------------
go_static() {
  project "golangci-lint run ./..." golangci-lint run ./...
  project "go vet ./..." go vet ./...
  project "staticcheck ./..." staticcheck ./...
}
rust_static() { project "cargo clippy" cargo clippy --all-targets -- -D warnings; }
if changed_has '\.go$'; then each_root '\.go$' go.mod go_static; fi
if changed_has '\.rs$'; then each_root '\.rs$' Cargo.toml rust_static; fi
if collect '\.pyi?$'; then
  scan "ruff check ($COUNT)" ruff check --no-cache "${CHANGED[@]}"
  project "mypy ($COUNT)" mypy --cache-dir=/dev/null "${CHANGED[@]}"
fi
if collect '\.(ts|tsx|js|jsx|mjs|cjs)$'; then
  project "eslint ($COUNT)" eslint "${CHANGED[@]}"
  if [ -f "$TREE/tsconfig.json" ]; then project "tsc --noEmit" tsc --noEmit; else na "tsc --noEmit" "no tsconfig.json"; fi
fi
if collect '\.(c|h|cpp|hpp|cc|cxx)$'; then
  project "clang-tidy ($COUNT)" clang-tidy "${CHANGED[@]}"
  scan "cppcheck ($COUNT)" cppcheck --enable=all "${CHANGED[@]}"
fi
if collect '\.(sh|bash)$'; then scan "shellcheck ($COUNT)" shellcheck "${CHANGED[@]}"; fi
if collect '\.rb$'; then project "rubocop ($COUNT)" rubocop --cache false "${CHANGED[@]}"; fi
if changed_has '\.php$'; then project "phpstan analyse" phpstan analyse --no-progress; fi
if changed_has '\.kts?$'; then project "detekt" detekt; fi
if changed_has '\.swift$'; then project "swiftlint" swiftlint; fi

# ---- infrastructure, CI, containers ------------------------------------------
if changed_has '\.(tf|tfvars|hcl)$'; then
  project "tflint" tflint
  scan "trivy config" trivy config --exit-code 1 .
  project "checkov" checkov -d .
fi
if collect '\.ya?ml$'; then
  scan "yamllint ($COUNT)" yamllint "${CHANGED[@]}"
  MANIFESTS=()
  for f in "${CHANGED[@]}"; do
    if grep -qs '^apiVersion:' "$TREE/$f"; then MANIFESTS+=("$f"); fi
  done
  if [ "${#MANIFESTS[@]}" -gt 0 ]; then
    scan "kube-linter (${#MANIFESTS[@]} files)" kube-linter lint "${MANIFESTS[@]}"
    scan "kubeconform (${#MANIFESTS[@]} files)" kubeconform "${MANIFESTS[@]}"
  fi
fi
if collect '(^|/)\.github/workflows/.*\.ya?ml$'; then scan "actionlint ($COUNT)" actionlint "${CHANGED[@]}"; fi
if collect '(^|/)(Dockerfile[^/]*|[^/]*\.[Dd]ockerfile)$'; then scan "hadolint ($COUNT)" hadolint "${CHANGED[@]}"; fi
if changed_has '(playbook|roles/|tasks/).*\.ya?ml$'; then project "ansible-lint" ansible-lint; fi

# ---- data and schemas --------------------------------------------------------
if collect '\.sql$'; then project "sqlfluff lint ($COUNT)" sqlfluff lint "${CHANGED[@]}"; fi
if changed_has '\.proto$'; then project "buf lint" buf lint; fi

# ---- security: the whole tree, a sink may stand outside the diff --------------
# Nothing found here leaves the machine: no metrics, no secret tried at its provider.
scan "semgrep" semgrep scan --config p/default --metrics off --error
scan "gitleaks detect" gitleaks detect --no-banner --redact --log-opts="$BASE..$HEAD"
scan "trufflehog filesystem" trufflehog filesystem . --no-verification --no-update --fail

# ---- dependencies ------------------------------------------------------------
go_vulns() { project "govulncheck ./..." govulncheck ./...; }
if changed_has '(^|/)(package-lock\.json|yarn\.lock|pnpm-lock\.yaml|go\.(mod|sum)|Cargo\.lock|poetry\.lock|requirements[^/]*\.txt)$'; then
  scan "osv-scanner" osv-scanner -r .
  scan "trivy fs" trivy fs --exit-code 1 .
fi
if changed_has '\.go$|(^|/)go\.(mod|sum)$'; then each_root '\.go$|(^|/)go\.(mod|sum)$' go.mod go_vulns; fi

# ---- build and existing tests ------------------------------------------------
go_build() {
  # -o /dev/null: a lone main package would leave its binary in the tree.
  suite "go build ./..." go build -o /dev/null ./...
  suite "go test ./..." go test ./...
}
rust_build() { suite "cargo build" cargo build; suite "cargo test" cargo test; }
if target test; then suite "make test" make test; else na "make test" "no test target"; fi
if changed_has '\.go$'; then each_root '\.go$' go.mod go_build; fi
if changed_has '\.rs$'; then each_root '\.rs$' Cargo.toml rust_build; fi
if changed_has '\.py$'; then suite "pytest -q" pytest -q -p no:cacheprovider; fi

# ---- the table, from the file ------------------------------------------------
tree_row end
mv -f "$TABLE" "$DET/_table.tsv"
TABLE="$DET/_table.tsv"
[ -z "$MOVED" ] ||
  printf 'WARNING: the tree is not that of the setup (%s): run review-setup.sh again\n' "$MOVED"
[ "$BEFORE" = "$(state)" ] ||
  printf 'WARNING: a tool changed files of the reviewed tree (%s): compare git status\n' "$TREE"
[ "$NOEXEC" != "not run: third-party code" ] ||
  printf 'Third-party code: build, tests and project linters were not run. Ask the user, then add --exec-approved.\n'
awk -F'\t' '
  BEGIN { printf "%-34s %-7s %-5s %-6s %s\n", "TOOL", "STATUS", "EXIT", "LINES", "REASON" }
  { n[$2]++; printf "%-34s %-7s %-5s %-6s %s\n", $1, $2, ($3 == "" ? "-" : $3), $4, $5 }
  END { printf "\n%d ran clean, %d failed, %d absent (not verified, never a pass), %d not applicable\n",
          n["ran"], n["failed"], n["absent"], n["na"] }' "$TABLE"
printf 'Output of each tool: %s\n' "$DET"
exit 0
