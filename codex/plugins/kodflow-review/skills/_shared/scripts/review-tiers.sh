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
# bounded LIMIT LABEL COMMAND...
bounded() {
  local to=$1 label=$2 out rc=0 lines reason=""
  shift 2
  label="$label$(place)"
  while taken "$(slug "$label")"; do label="$label +"; done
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
  if [ -n "$NOEXEC" ]; then absent "$2$(place)" "$NOEXEC"; return 0; fi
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
# moved: the reviewed files whose content is no longer that of the reviewed commit.
moved() {
  python3 -I - "$TREE" "$HEAD" "$SCRATCH/facts.json" <<'PY'
import json, os, subprocess, sys
tree, head, facts = sys.argv[1:]
def git(*a, data=None):
    return subprocess.run(["git", "-C", tree] + list(a), input=data, stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL).stdout
with open(facts, encoding="utf-8") as fh:
    paths = [f["path"] for f in json.load(fh)["files"]]
want = {}
for e in git("ls-tree", "-r", "-z", "--full-tree", head).split(b"\0"):
    if e:
        meta, p = e.split(b"\t", 1)
        want[p.decode("utf-8", "replace")] = meta.decode().split()
out, regular = [], []
for p in paths:
    f, mode = os.path.join(tree, p), want.get(p, [""])[0]
    if mode == "160000" or "\n" in p:
        continue
    if not mode or mode == "120000":
        same = (not os.path.lexists(f) if not mode else
                os.path.islink(f) and os.fsencode(os.readlink(f)) == git("cat-file", "blob", want[p][2]))
        if not same:
            out.append(p)
    elif os.path.isfile(f):
        regular.append(p)
    else:
        out.append(p)
now = git("hash-object", "--stdin-paths", data="".join(p + "\n" for p in regular).encode()).decode().split()
out += [p for p, h in zip(regular, now) if h != want[p][2]]
print(", ".join(out[:5]) + (" and %d more" % (len(out) - 5) if len(out) > 5 else ""))
PY
}
MOVED="$(moved)"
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
if ! target lint; then
  na "make lint" "no lint target"
elif [ -n "$NOEXEC" ]; then
  absent "make lint" "$NOEXEC"
elif ! command -v make >/dev/null 2>&1; then
  absent "make lint" "not installed"
else
  RECIPE="$(cd "$TREE" && make -n lint 2>/dev/null </dev/null)"
  if printf '%s\n' "$RECIPE" | grep -Eq '(npm|pnpm|yarn)( run)? lint' && [ -f "$TREE/package.json" ]; then
    RECIPE="$RECIPE
$(jq -r '.scripts.lint // ""' "$TREE/package.json" 2>/dev/null)"
  fi
  HIT="$(fixes_in "$RECIPE" | head -1 | tr -s '[:space:]' ' ')"
  HIT=${HIT# }
  if [ -n "$HIT" ]; then
    absent "make lint" "not run: its recipe changes files (${HIT% })"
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
mv -f "$TABLE" "$DET/_table.tsv"
TABLE="$DET/_table.tsv"
[ -z "$MOVED" ] ||
  printf 'WARNING: the tree changed since the setup (%s): run review-setup.sh again\n' "$MOVED"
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
