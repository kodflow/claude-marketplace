#!/usr/bin/env bash
# review-setup.sh - open a review: find what is reviewed, against what, and
# write down every value the later steps read.
#
# Usage: review-setup.sh --session ID [--repo DIR]     the user's words on stdin
#        review-setup.sh --close RUN                   remove the tree of that review
#
# Target: the first word that is not an option. Options count at any place.
#   none              the branch with its uncommitted and new files
#   --staged          the index against the last commit, alone or with a path
#   12, #12, !12, URL a pull or merge request (--pr N, --mr N)
#   A..B, A...B       a range
#   a branch, tag or commit; a commit that the default branch already holds is
#                     compared with its first parent
#   a path            as for none, limited to that path (--file P)
# --plan opens no diff: nothing is written.
#
# BASE is always a merge base, HEAD always a commit: uncommitted work is read as
# a commit made from a temporary index. The user's index and refs do not change.
#
# Writes in ${TMPDIR:-/tmp}/kodflow-review-<uid>/<session>/<time>:
#   run.env       the values, read with `. <path>`
#   facts.json    diff_hash, hunks_total, files[]: path, class, hunks, symbols[]
#   files.tsv     path, class, hunks
#   profile.json  languages, tools, lint_configs, from the diff only
#   left-out      what differs from HEAD in the tree without being in the diff, with its hash
#   made          the files that the tools wrote in the tree, with their hash (review-moved.sh)
# and the path of run.env in <session>/current. The last line printed is that path.
#
# Exit: 0 ok | 2 usage or environment | 4 nothing to review | 5 target or base not found
set -uo pipefail

PROG="$(basename "$0")"
SCRIPTS="$(cd "$(dirname "$0")" && pwd)"
SESSION="" REPO="" SCRATCH="" SESSION_DIR="" NOTES=""
# stop REASON EXIT: 5 leaves a review open that nothing can approve.
stop() {
  printf 'Review not opened: %s\n' "$1"
  [ -z "$NOTES" ] || printf 'Notes:\n%s' "$NOTES"
  if [ "$2" -eq 5 ] && [ -n "$SESSION_DIR" ]; then
    printf '%s\n' "$SESSION_DIR/none/run.env" > "$SESSION_DIR/current"
  fi
  [ -z "$SCRATCH" ] || rm -rf "${SCRATCH:?}"
  exit "$2"
}
usage() { printf '%s: %s\nusage: %s --session ID [--repo DIR] < words | --close RUN\n' "$PROG" "$1" "$PROG" >&2; exit 2; }

while [ $# -gt 0 ]; do
  case "$1" in
    --session) [ $# -ge 2 ] || usage "--session needs a value"; SESSION=$2; shift 2 ;;
    --repo) [ $# -ge 2 ] || usage "--repo needs a value"; REPO=$2; shift 2 ;;
    --close)
      if [ $# -ne 2 ] || [ ! -f "$2" ]; then usage "--close needs the path of a run.env"; fi
      CLEANUP=""
      # shellcheck disable=SC1090
      . "$2"
      [ -z "$CLEANUP" ] || [ ! -d "$TREE" ] || eval "$CLEANUP"
      exit $? ;;
    -h|--help) sed -n '2,/^set -uo/p' "$0" | sed -e '/^set -uo/d' -e 's/^# \{0,1\}//'; exit 0 ;;
    *) usage "unknown argument: $1" ;;
  esac
done
SESSION="$(printf '%s' "$SESSION" | tr -c 'A-Za-z0-9_-' '_')"
[ -n "$SESSION" ] || usage "--session is required"
for t in git jq python3; do
  command -v "$t" >/dev/null 2>&1 || usage "required tool not found: $t"
done
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
WORDS=""
[ -t 0 ] || WORDS="$(cat)"

# ---- the request ------------------------------------------------------------
# Four lines: kind, value, all the words, staged or not. Nothing of it is ever run.
REQUEST="$(printf '%s' "$WORDS" | python3 -I -c '
import re, shlex, sys
text = sys.stdin.buffer.read().decode("utf-8", "replace")
try:
    words = shlex.split(text)
except ValueError:                       # an apostrophe in a sentence
    words = text.split()
kind, value, rest, i = "", "", [], 0
VALUED = {"--pr": "pr", "--mr": "mr", "--file": "path", "--path": "path", "--target": "word"}
# Every other option of the skill (output.md). An unknown one after the target is a word.
KNOWN = set("--deep --comment --full --merge --triage --describe --no-poc --help --security "
            "--correctness --design --quality --concurrency --perf --portability --privacy".split())
staged = False
while i < len(words):
    w, v = words[i], None
    i += 1
    if w.startswith("--") and "=" in w:
        w, v = w.split("=", 1)
    ours = w in VALUED or w in KNOWN or w in ("--plan", "--tier", "--strictness", "--loop", "--staged", "--cached")
    if not w.startswith("-") or (rest and not ours):
        rest.append(w if v is None else w + "=" + v)
        continue
    nxt = words[i] if i < len(words) else ""
    if w in VALUED or w in ("--plan", "--tier", "--strictness"):
        if v is None:
            v, i = nxt, i + 1
        if w in VALUED:
            kind, value = VALUED[w], v
        elif w == "--plan":
            kind, value = "plan", v
    elif w == "--loop" and v is None and nxt.isdigit():
        i += 1                           # --loop N: a number of passes, not a request
    elif w in ("--staged", "--cached"):
        staged = True
if not kind and rest:
    kind, value = "word", rest[0]
if kind == "word":
    if re.search(r"(^|/)\.claude/plans/", value):
        kind = "plan"
    elif re.match(r"^#?\d+$", value):
        kind, value = "request", value.lstrip("#")
    elif re.match(r"^!\d+$", value):
        kind, value = "mr", value[1:]
    elif re.match(r"^https?://.*/(pull|merge_requests)/\d+", value):
        kind = "url"
sys.stdout.buffer.write("\n".join(" ".join(x.split("\n")) for x in
                        (kind, value, " ".join(rest), "1" if staged else "0")).encode("utf-8", "replace"))
')" || usage "the request cannot be read"
{ IFS= read -r KIND; IFS= read -r WORD; IFS= read -r ALL; IFS= read -r STAGED; } <<EOF
$REQUEST
EOF

if [ "$KIND" = plan ]; then
  printf 'Plan gate: no diff to open.\n'
  exit 0
fi

# ---- the folder of this review ----------------------------------------------
[ -n "$REPO" ] || REPO="$(git rev-parse --show-toplevel 2>/dev/null || printf '%s' "${CLAUDE_PROJECT_DIR:-$PWD}")"
GIVEN="$REPO"
REPO="$(git -C "$GIVEN" rev-parse --show-toplevel 2>/dev/null)" || REPO=""
# Hooks are left out: in a tree checked out for the review they would be the author's.
g() { git -c core.hooksPath=/dev/null -c advice.addEmbeddedRepo=false -C "$REPO" "$@"; }

TMP="${TMPDIR:-/tmp}"; TMP="$(cd "$TMP" 2>/dev/null && pwd -P)" || TMP=/tmp
if [ -n "$REPO" ]; then
  case "$TMP/" in "$(cd "$REPO" && pwd -P)"/*) TMP="$(cd /tmp && pwd -P)" ;; esac
fi
ROOT="$TMP/kodflow-review-$(id -u)"
[ -d "$ROOT" ] || mkdir -m 700 "$ROOT" 2>/dev/null
if [ ! -d "$ROOT" ] || [ -L "$ROOT" ] || [ ! -O "$ROOT" ]; then
  usage "$ROOT is not a folder of this user"
fi
chmod 700 "$ROOT"
SESSION_DIR="$ROOT/$SESSION"
TS="$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$SESSION_DIR" || usage "cannot write in $ROOT"
rm -f "$SESSION_DIR/current" "$SESSION_DIR/refusals"
[ -n "$REPO" ] || stop "not a git repository: $GIVEN" 5
g rev-parse --verify --quiet 'HEAD^{commit}' >/dev/null || stop "the repository has no commit yet" 5
SCRATCH="$SESSION_DIR/$TS"; n=1
until mkdir "$SCRATCH" 2>/dev/null; do
  n=$((n + 1)); [ "$n" -lt 50 ] || usage "cannot write in $SESSION_DIR"
  SCRATCH="$SESSION_DIR/$TS-$n"
done
TS=${SCRATCH##*/}
DET="$SCRATCH/det"
mkdir "$DET" "$SCRATCH/reports"

# Trees that earlier reviews left: the folder is gone, or it is two days old.
g worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p' | while IFS= read -r w; do
  case "$w" in "$ROOT"/*/tree) ;; *) continue ;; esac
  if [ ! -d "$w" ] || [ -n "$(find "$w" -prune -mtime +2 2>/dev/null)" ]; then
    g worktree remove --force "$w" >/dev/null 2>&1
  fi
done

note() { NOTES="$NOTES- $1
"; }

# ---- the remote and the forge -----------------------------------------------
export GIT_TERMINAL_PROMPT=0 GIT_OPTIONAL_LOCKS=0 GIT_LFS_SKIP_SMUDGE=1 GH_PROMPT_DISABLED=1 NO_COLOR=1
LIMIT="$(command -v timeout || command -v gtimeout || true)"
net() { if [ -n "$LIMIT" ]; then "$LIMIT" 60 "$@"; else "$@"; fi </dev/null 2>/dev/null; }
gnet() { net git -c core.hooksPath=/dev/null -C "$REPO" "$@"; }

# parse_url URL: HOST, OWNER (every group of a nested path) and NAME.
parse_url() {
  local u=$1
  HOST="" OWNER="" NAME=""
  while [ "$u" != "${u%/}" ]; do u=${u%/}; done
  u=${u%.git}
  case "$u" in
    file://*) u=${u#file://} ;;
    *://*) u=${u#*://}; HOST=${u%%/*}; u=${u#*/}; HOST=${HOST##*@}; HOST=${HOST%%:*} ;;
    /*|./*|../*|[A-Za-z]:[\\/]*) ;;
    *:*) HOST=${u%%:*}; HOST=${HOST##*@}; u=${u#*:}; u=${u#/} ;;
  esac
  NAME=${u##*/}
  if [ -n "$HOST" ] && [ "$u" != "$NAME" ]; then OWNER=${u%/*}; fi
}
REMOTE=origin
g remote get-url origin >/dev/null 2>&1 || REMOTE="$(g remote | head -1)"
URL=""
[ -z "$REMOTE" ] || URL="$(g remote get-url "$REMOTE" 2>/dev/null)"
parse_url "$URL"
case "$HOST" in
  *github*) PLATFORM=github ;;
  *gitlab*) PLATFORM=gitlab ;;
  *) PLATFORM=unknown
     if [ -n "$HOST" ]; then
       if [ -f "$REPO/.gitlab-ci.yml" ]; then PLATFORM=gitlab
       elif [ -d "$REPO/.github" ]; then PLATFORM=github; fi
     fi ;;
esac

# same_forge HOST URL_HOST: one name, or the ssh name of that forge.
same_forge() {
  local a b
  a="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  b="$(printf '%s' "$2" | tr '[:upper:]' '[:lower:]')"
  a=${a#ssh.}; a=${a#altssh.}; b=${b#ssh.}; b=${b#altssh.}
  [ -n "$a" ] && [ "$a" = "$b" ]
}
# alias_of HOST URL_HOST: HOST is a name of the user's ssh settings, not another forge.
alias_of() {
  local real
  [ -n "$1" ] || return 1
  case "$1" in *.*) ;; *) return 0 ;; esac
  real="$(ssh -G -- "$1" 2>/dev/null </dev/null | awk 'tolower($1) == "hostname" { print $2; exit }')"
  same_forge "$real" "$2"
}
# find_remote URL KEY: in FOUND, the remote of that repository, by host and path; else
# one of the same path behind an ssh alias. OTHER holds the hosts that do not fit.
find_remote() {
  local r u host
  FOUND="" OTHER=""
  parse_url "$1"; host=$HOST
  for r in $(g remote); do
    u="$(g remote get-url "$r")"
    parse_url "$u"
    [ "$OWNER/$NAME" = "$2" ] || continue
    if same_forge "$HOST" "$host"; then FOUND=$r; break; fi
    case "$u" in http://*|https://*|git://*) false ;; *) alias_of "$HOST" "$host" ;; esac &&
      { FOUND=${FOUND:-$r}; continue; }
    OTHER="$OTHER${OTHER:+, }$r on $HOST"
  done
  URL_HOST=$host
  [ -n "$FOUND" ] || return 1
  parse_url "$(g remote get-url "$FOUND")"
}
slug_of() { printf '%s' "$1" | sed -E 's#^https?://[^/]+/##; s#/(-/)?(pull|merge_requests)/[0-9]+.*$##'; }
# remote_of URL: from a fork, the request lives in another remote than origin.
remote_of() {
  local k
  k="$(slug_of "$1")"
  if [ -z "$k" ] || [ "$OWNER/$NAME" = "$k" ]; then return 0; fi
  if find_remote "$1" "$k"; then REMOTE=$FOUND; return 0; fi
  REMOTE="${1%%/"$k"/*}/$k.git"
  parse_url "$REMOTE"
}

PR="" THIRD_PARTY=0 TARGET_BRANCH="" TARGET_TIP=""
ASKED=()            # the repository that the URL of the request names
# forge SELECTOR: the open request of a branch, or request N. Sets PR,
# TARGET_BRANCH, TARGET_TIP and THIRD_PARTY; fails when the forge does not answer.
forge() {
  local json="" me="" author="" state=""
  case "$PLATFORM" in
    github)
      command -v gh >/dev/null 2>&1 || return 1
      json="$(cd "$REPO" && net gh pr view "$1" --json number,url,state,author,baseRefName,mergeCommit ${ASKED[@]+"${ASKED[@]}"})" || return 1
      json="$(printf '%s' "$json" | jq -c '{n:.number, url, state, author:.author.login, base:.baseRefName, tip:(if .mergeCommit then .mergeCommit.oid + "^1" else "" end)}' 2>/dev/null)"
      ;;
    gitlab)
      command -v glab >/dev/null 2>&1 || return 1
      json="$(cd "$REPO" && net glab mr view "$1" --output json ${ASKED[@]+"${ASKED[@]}"})" || return 1
      json="$(printf '%s' "$json" | jq -c '{n:.iid, url:.web_url, state, author:.author.username, base:.target_branch, tip:.diff_refs.base_sha}' 2>/dev/null)"
      ;;
    *) return 1 ;;
  esac
  [ -n "$json" ] && [ "$(printf '%s' "$json" | jq -r '.n // empty')" != "" ] || return 1
  state="$(printf '%s' "$json" | jq -r '.state // ""' | tr '[:upper:]' '[:lower:]')"
  # A branch whose last request is closed has no request.
  case "$1:$state" in *[!0-9]*:open|*[!0-9]*:opened) ;; *[!0-9]*:*) return 1 ;; esac
  PR="$(printf '%s' "$json" | jq -r '.n')"
  TARGET_BRANCH="$(printf '%s' "$json" | jq -r '.base // ""')"
  TARGET_TIP="$(printf '%s' "$json" | jq -r '.tip // ""')"
  remote_of "$(printf '%s' "$json" | jq -r '.url // ""')"
  author="$(printf '%s' "$json" | jq -r '.author // ""')"
  case "$PLATFORM" in
    github) me="$(net gh api user --jq .login)" || me="" ;;
    gitlab) me="$(cd "$REPO" && net glab api user | jq -r '.username // ""' 2>/dev/null)" || me="" ;;
  esac
  if [ -z "$author" ] || [ -z "$me" ] || [ "$author" != "$me" ]; then THIRD_PARTY=1; fi
}

# remote_tip REMOTE REF: its commit, fetched without a ref and without FETCH_HEAD.
WRITE=""
case "$(git fetch -h 2>&1)" in *write-fetch-head*) WRITE=--no-write-fetch-head ;; esac
remote_tip() {
  local sha
  sha="$(gnet ls-remote "$1" "$2" | awk 'NR == 1 { print $1 }')"
  [ -n "$sha" ] || return 1
  # shellcheck disable=SC2086
  g cat-file -e "$sha^{commit}" 2>/dev/null ||
    gnet fetch -q --no-tags --refmap= $WRITE "$1" "$2" >/dev/null || return 1
  g rev-parse --verify --quiet "$sha^{commit}"
}
# branch_tip NAME: the branch on the remote, as last fetched, else fetched now.
branch_tip() {
  [ -n "$REMOTE" ] || return 1
  g rev-parse --verify --quiet "refs/remotes/$REMOTE/$1^{commit}" || remote_tip "$REMOTE" "refs/heads/$1"
}
DEFAULT="" DEFAULT_TIP=""
use() { DEFAULT=$1; DEFAULT_TIP=$2; }
default_tip() {
  local d t
  [ -z "$DEFAULT_TIP" ] || return 0
  if [ -n "$REMOTE" ]; then
    d="$(g symbolic-ref --quiet --short "refs/remotes/$REMOTE/HEAD" 2>/dev/null)"
    d=${d#"$REMOTE"/}
    if [ -n "$d" ] && t="$(branch_tip "$d")"; then use "$d" "$t"; return 0; fi
    d="$(gnet ls-remote --symref "$REMOTE" HEAD | sed -n 's|^ref: refs/heads/\(.*\)[[:space:]]HEAD$|\1|p' | head -1)"
    if [ -n "$d" ] && t="$(branch_tip "$d")"; then use "$d" "$t"; return 0; fi
    for d in main master; do
      if t="$(g rev-parse --verify --quiet "refs/remotes/$REMOTE/$d^{commit}")"; then use "$d" "$t"; return 0; fi
    done
  fi
  # No remote, or one that holds nothing yet: the local branch, or the only one there is.
  for d in main master "$(g config --get init.defaultBranch 2>/dev/null)"; do
    if [ -n "$d" ] && t="$(g rev-parse --verify --quiet "refs/heads/$d^{commit}")"; then
      use "$d" "$t"
      [ -z "$REMOTE" ] || note "$REMOTE gives no default branch: the base is the local $d, which may be behind"
      return 0
    fi
  done
  if [ -z "$REMOTE" ] && [ "$(g for-each-ref --format=x refs/heads | grep -c x)" -le 1 ]; then
    use "$(g branch --show-current)" "$(g rev-parse HEAD)"; return 0
  fi
  return 1
}
# target_tip: TIP, the branch the change goes to: that of its request, else the default one.
TIP=""
target_tip() {
  if [ -n "$TARGET_BRANCH" ]; then
    TIP="$(remote_tip "$REMOTE" "refs/heads/$TARGET_BRANCH" || branch_tip "$TARGET_BRANCH")" && return 0
    note "target branch $TARGET_BRANCH not found: the default branch is the base"
  fi
  default_tip || stop "no default branch found (tried ${REMOTE:-origin}/HEAD, the remote itself, main, master)" 5
  TARGET_BRANCH=$DEFAULT TIP=$DEFAULT_TIP
}
# base_of TIP HEAD: their merge base. A shallow clone is deepened once.
BASE=""
base_of() {
  local refs="" b=""
  BASE="$(g merge-base "$1" "$2" 2>/dev/null | head -1)"
  [ -z "$BASE" ] || return 0
  if [ -n "$REMOTE" ] && [ "$(g rev-parse --is-shallow-repository 2>/dev/null)" = true ]; then
    for b in "$TARGET_BRANCH" "$(g branch --show-current)"; do
      if [ -n "$b" ] && [ -n "$(gnet ls-remote "$REMOTE" "refs/heads/$b")" ]; then refs="$refs refs/heads/$b"; fi
    done
    [ -z "$HEAD_REF" ] || refs="$refs $HEAD_REF"
    # shellcheck disable=SC2086
    gnet fetch -q --no-tags --refmap= $WRITE --deepen=200 "$REMOTE" ${refs:-HEAD} >/dev/null
    BASE="$(g merge-base "$1" "$2" 2>/dev/null | head -1)"
  fi
  [ -n "$BASE" ] || stop "no common commit with ${TARGET_BRANCH:-the base} (shallow clone, or unrelated histories)" 5
}

# ---- the target -------------------------------------------------------------
CURRENT="$(g rev-parse HEAD)"
BRANCH="$(g branch --show-current)"
HEAD="" HEAD_REF="" PATHSPEC="." TARGET="" SNAPSHOT=0

# path_of WORD: the path from the root of the repository, when it names one.
path_of() {
  local p dir
  [ -n "$1" ] || return 1
  for p in "$PWD/$1" "$REPO/$1" "$1"; do
    case "$p" in /*) ;; *) continue ;; esac
    [ -e "$p" ] || [ -L "$p" ] || continue
    if [ -d "$p" ]; then dir=$p; p=""; else dir=$(dirname "$p"); p=$(basename "$p"); fi
    dir="$(cd "$dir" && pwd -P)" || continue
    case "$dir/" in "$(cd "$REPO" && pwd -P)"/*) ;; *) continue ;; esac
    dir="${dir#"$(cd "$REPO" && pwd -P)"}"; dir=${dir#/}
    p="$dir${dir:+${p:+/}}$p"
    printf '%s' "${p:-.}"
    return 0
  done
  # A file that the change deletes is no longer on disk.
  [ -n "$(g ls-tree --name-only HEAD -- "$1" 2>/dev/null)" ] && printf '%s' "$1"
}

# snapshot INDEX PARENT: a commit of that index, on no branch.
snapshot() {
  local tree
  tree="$(GIT_INDEX_FILE="$1" g write-tree 2>/dev/null)" || return 1
  if [ "$tree" = "$(g rev-parse "$2^{tree}")" ]; then printf '%s' "$2"; return 0; fi
  GIT_AUTHOR_NAME=review GIT_AUTHOR_EMAIL=review@localhost \
  GIT_COMMITTER_NAME=review GIT_COMMITTER_EMAIL=review@localhost \
    g commit-tree -p "$2" -m 'review: uncommitted work' "$tree"
}
INDEX="$SCRATCH/index"
copy_index() {
  local i
  i="$(g rev-parse --git-path index)"
  case "$i" in /*|[A-Za-z]:*) ;; *) i="$REPO/$i" ;; esac
  # -p: git compares the date of the index with that of a file edited right after it.
  if [ -f "$i" ]; then cp -p "$i" "$INDEX"; else GIT_INDEX_FILE="$INDEX" g read-tree HEAD; fi
}
working_tree() {
  copy_index || stop "the index cannot be read" 5
  # The review's own notes are no part of the change: they stay as committed.
  GIT_INDEX_FILE="$INDEX" g reset -q HEAD -- .claude/plans .claude/review-learnings.md >/dev/null 2>&1
  # Tracked files first, whatever they are; then the new ones, without the logs and
  # work trees of a session, nor a file too big to be source.
  local rc=0 f big=""
  SKIP=(':(exclude).claude/plans' ':(exclude).claude/review-learnings.md')
  GIT_INDEX_FILE="$INDEX" LC_ALL=C g add -u --ignore-errors -- . "${SKIP[@]}" >/dev/null 2>"$SCRATCH/add.err" || rc=1
  SKIP+=(':(exclude).claude/logs' ':(exclude).claude/worktrees')
  while IFS= read -r -d '' f; do
    SKIP+=(":(exclude,literal)$f"); big="$big $f,"
  done < <(big_files)
  [ -z "$big" ] || note "new files above 5 MB, left out:${big%,}"
  GIT_INDEX_FILE="$INDEX" LC_ALL=C g add -A --ignore-errors -- . "${SKIP[@]}" >/dev/null 2>>"$SCRATCH/add.err" || rc=1
  if [ "$rc" -ne 0 ]; then
    note "some files could not be read: $(grep -E '^(error|fatal)' "$SCRATCH/add.err" | sort -u | head -3 | tr '\n' ' ')"
    if grep -Eq 'insufficient permission|unable to write|unable to create|failed to insert into database|No space left' "$SCRATCH/add.err"; then
      stop "the uncommitted changes cannot be read: git cannot write its objects" 5
    fi
  fi
  HEAD="$(snapshot "$INDEX" "$CURRENT")" || HEAD=""
}
# big_files: the new files above 5 MB, each one ended by a zero byte.
big_files() {
  GIT_INDEX_FILE="$INDEX" g ls-files --others --exclude-standard -z | python3 -I -c '
import os, sys
for p in sys.stdin.buffer.read().split(b"\0"):
    try:
        if p and os.lstat(os.path.join(os.fsencode(sys.argv[1]), p)).st_size > 5 * 1024 * 1024:
            sys.stdout.buffer.write(p + b"\0")
    except OSError:
        pass
' "$REPO"
}
open_request() {                             # open_request pull|merge-requests|any NUMBER
  local k
  case "$2" in ''|*[!0-9]*) stop "not a request number: $2" 5 ;; esac
  [ -n "$REMOTE" ] || stop "request $2: the repository has no remote" 5
  forge "$2" || { THIRD_PARTY=1; PR=$2; note "the forge did not answer: the default branch is the base, the author is unknown"; }
  for k in pull merge-requests; do
    case "$1:$k" in any:*|"$k:$k") ;; *) continue ;; esac
    HEAD_REF="refs/$k/$2/head"
    HEAD="$(remote_tip "$REMOTE" "$HEAD_REF")" && break
    HEAD=""
  done
  if [ -z "$HEAD" ]; then
    gnet ls-remote "$REMOTE" HEAD >/dev/null ||
      stop "$REMOTE did not answer: request $2 cannot be fetched (git fetch $REMOTE $HEAD_REF)" 5
    stop "request $2 not found on $REMOTE" 5
  fi
  TARGET="request $2"
  target_tip
  base_of "$TIP" "$HEAD"
  # Once merged, the target branch holds the change: compare with where it stood.
  if [ "$BASE" = "$HEAD" ] && [ -n "$TARGET_TIP" ]; then
    # shellcheck disable=SC2086
    g cat-file -e "$TARGET_TIP^{commit}" 2>/dev/null ||
      gnet fetch -q --no-tags --refmap= $WRITE "$REMOTE" "$TARGET_TIP" >/dev/null
    if g cat-file -e "$TARGET_TIP^{commit}" 2>/dev/null; then base_of "$TARGET_TIP" "$HEAD"; fi
  fi
}
commit_of() {
  g rev-parse --verify --quiet "$1^{commit}" 2>/dev/null ||
    g rev-parse --verify --quiet "refs/remotes/$REMOTE/$1^{commit}" 2>/dev/null
}

if [ "$KIND" = url ]; then
  k="$(slug_of "$WORD")"
  find_remote "$WORD" "$k" || {
    [ -z "$OTHER" ] || stop "$k of $URL_HOST is not a remote of this repository, which has $OTHER" 5
    stop "$k is not a remote of this repository" 5
  }
  REMOTE=$FOUND
  same_forge "$HOST" "$URL_HOST" || note "$REMOTE, on the ssh alias $HOST, is taken for $URL_HOST"
  ASKED=(-R "${WORD%%/"$k"/*}/$k")
  case "$WORD" in */pull/*) KIND=pr PLATFORM=github ;; *) KIND=mr PLATFORM=gitlab ;; esac
  WORD="$(printf '%s' "$WORD" | sed -E 's#^.*/(pull|merge_requests)/([0-9]+).*$#\2#')"
fi
# path_of_words: the whole text as a path, else its first word.
path_of_words() {
  if [ "$KIND" != path ] && PATHSPEC="$(path_of "$ALL")"; then return 0; fi
  PATHSPEC="$(path_of "$WORD")" || return 1
  if [ "$KIND" != path ] && [ "$ALL" != "$WORD" ]; then
    note "limited to $PATHSPEC, from the first word of the request"
  fi
}
if [ "$STAGED" = 1 ]; then
  case "$KIND" in
    "") ;;
    word|path) path_of_words || stop "--staged takes a path or nothing: $WORD is not one" 5 ;;
    *) stop "--staged reads the index: it does not go with a request" 5 ;;
  esac
  KIND=staged
fi
if [ "$KIND" = word ]; then
  case "$WORD" in
    *..*)
      a=${WORD%%..*}; b=${WORD#*..}; b=${b#.}
      if a="$(commit_of "${a:-HEAD}")" && b="$(commit_of "${b:-HEAD}")"; then
        KIND=range; HEAD=$b; TARGET="range $WORD"
        TARGET_BRANCH="${WORD%%..*}"; base_of "$a" "$b"
      fi ;;
  esac
  if [ "$KIND" = word ] && HEAD="$(commit_of "$WORD")"; then
    KIND=ref; TARGET="$WORD"
  fi
fi
if [ "$KIND" = word ] || [ "$KIND" = path ]; then
  if path_of_words; then
    KIND=path
  elif [ "$KIND" = word ] && [ -n "$REMOTE" ] && HEAD="$(remote_tip "$REMOTE" "refs/heads/$WORD")"; then
    KIND=ref; TARGET="$WORD"; PATHSPEC=.
  else
    stop "target not found: $WORD (not a request, a branch, a range or a path)" 5
  fi
fi

# foreign RANGE: it holds a commit that another address signed, or none did.
# No `grep -q`: it would end git by a signal, and pipefail would then say no.
foreign() {
  local others
  others="$(g log --format='<%ae>' "$1" | grep -Fvx "<$(g config --get user.email || echo -)>")"
  [ -n "$others" ]
}
BASE_NOTE=""
case "$KIND" in
  staged)
    copy_index || stop "the index cannot be read" 5
    HEAD="$(snapshot "$INDEX" "$CURRENT")" || stop "the index cannot be written as a tree (unresolved conflict?)" 5
    BASE="$CURRENT"; TARGET="staged changes" ;;
  pr) open_request pull "$WORD" ;;
  mr) open_request merge-requests "$WORD" ;;
  request)
    case "$PLATFORM" in github) k=pull ;; gitlab) k=merge-requests ;; *) k=any ;; esac
    open_request "$k" "$WORD" ;;
  range) ;;
  ref)
    k="$(g for-each-ref "refs/heads/$WORD" "refs/remotes/$REMOTE/$WORD" "refs/remotes/$WORD")"
    [ "$WORD" != HEAD ] || k=""
    if [ -z "$k" ] || ! forge "${WORD#"$REMOTE"/}"; then TARGET_BRANCH=""; fi
    target_tip; base_of "$TIP" "$HEAD"
    # A commit, not a branch, that is already in the default branch: what it changed.
    if [ -z "$k" ] && [ "$BASE" = "$HEAD" ] && b="$(g rev-parse --verify --quiet "$HEAD^1^{commit}")"; then
      BASE=$b; BASE_NOTE=" (first parent: $TARGET_BRANCH already holds this commit)"
    fi ;;
  *)
    working_tree
    [ -n "$HEAD" ] || stop "the working tree cannot be read as a commit" 5
    TARGET="${BRANCH:-detached HEAD}"
    if [ "$HEAD" != "$CURRENT" ]; then SNAPSHOT=1; TARGET="$TARGET with its uncommitted work"; fi
    default_tip || true
    if [ -n "$BRANCH" ] && [ "$BRANCH" != "$DEFAULT" ]; then forge "$BRANCH" || true; fi
    target_tip; base_of "$TIP" "$HEAD" ;;
esac
# Whose code it is. The build and the tests run the whole tree, so every commit that the
# default branch lacks counts, not the range alone, whoever opened the request.
case "$KIND" in pr|mr|request|range|ref) k=$HEAD ;; *) k=$CURRENT ;; esac
default_tip || note "no default branch found: every commit of the history counts for the author"
if foreign "${DEFAULT_TIP:+$DEFAULT_TIP..}$k" || foreign "$BASE..$k"; then
  THIRD_PARTY=1
  note "the reviewed tree holds commits of another author than user.email, not yet in ${DEFAULT:-a default branch} or in the range"
fi
# The address of a commit is what its author typed, so the commit must also be in a
# local branch, unless the forge names the user as author.
case "$KIND" in range|ref)
  if [ -z "$PR" ] && [ -z "$(g for-each-ref --contains "$HEAD" refs/heads)" ]; then THIRD_PARTY=1; fi ;;
esac
[ "$PATHSPEC" = . ] || TARGET="$TARGET, limited to $PATHSPEC"

# ---- facts, files, profile --------------------------------------------------
bash "$SCRIPTS/review-verify-manifest.sh" --repo "$REPO" --base "$BASE" --head "$HEAD" \
  --pathspec "$PATHSPEC" --print-facts > "$SCRATCH/facts.json" || stop "the diff cannot be read" 5
jq -r '.files[] | [.path, .class, .hunks] | @tsv' "$SCRATCH/facts.json" > "$SCRATCH/files.tsv"
rm -f "$INDEX" "$SCRATCH/add.err"
if [ ! -s "$SCRATCH/files.tsv" ]; then
  stop "nothing to review: $TARGET has no change since ${BASE:0:12}${TARGET_BRANCH:+ ($TARGET_BRANCH)}" 4
fi

# react when a component changed, or when the nearest package.json of a script asks for it.
REACT=false
if cut -f1 "$SCRATCH/files.tsv" | grep -Eq '\.(tsx|jsx)$'; then
  REACT=true
else
  while IFS= read -r p; do
    while :; do
      case "$p" in */*) p=${p%/*}; m="$p/package.json" ;; *) p=""; m=package.json ;; esac
      if g cat-file -e "$HEAD:$m" 2>/dev/null; then
        if g show "$HEAD:$m" | jq -e '[.dependencies, .devDependencies, .peerDependencies]
             | any(type == "object" and has("react"))' >/dev/null 2>&1; then REACT=true; fi
        break
      fi
      [ -n "$p" ] || break
    done
    [ "$REACT" = false ] || break
  done <<EOF
$(cut -f1 "$SCRATCH/files.tsv" | grep -E '\.(ts|js|mjs|cjs|mts|cts)$')
EOF
fi
LINT="$(for f in .golangci.yml .golangci.yaml .golangci.toml .eslintrc.js .eslintrc.json .eslintrc.yml \
  eslint.config.js eslint.config.mjs eslint.config.ts .pylintrc ruff.toml pyproject.toml .rubocop.yml \
  .phpstan.neon phpstan.neon phpstan.neon.dist .clang-tidy .shellcheckrc .yamllint; do
  if g cat-file -e "$HEAD:$f" 2>/dev/null; then printf '%s\n' "$f"; fi
done | jq -R . | jq -sc .)"
jq --argjson react "$REACT" --argjson lint "$LINT" '
  [.files[] | select(.class | IN("generated", "vendored", "binary", "lockfile") | not) | .path] as $p
  | def lang: if test("\\.go$") then "go" elif test("\\.rs$") then "rust" elif test("\\.pyi?$") then "python"
      elif test("\\.(js|jsx|mjs|cjs)$") then "nodejs" elif test("\\.(ts|tsx|mts|cts)$") then "typescript"
      elif test("\\.[ch]$") then "c" elif test("\\.(cpp|hpp|cc|cxx|hh|hxx)$") then "cpp"
      elif test("\\.zig$") then "zig" elif test("\\.proto$") then "protobuf" else empty end;
  {languages: ([$p[] | lang] | unique),
   tools: {react: $react, postgres: any($p[]; test("\\.sql$|(^|/)migrations?/"))},
   lint_configs: $lint}' "$SCRATCH/facts.json" > "$SCRATCH/profile.json"

# ---- the tree to read and to run the tools in -------------------------------
TREE="$REPO" CLEANUP=""
case "$KIND" in
  staged) DIFFERS="$(g diff --name-only; g ls-files --others --exclude-standard)" ;;
  pr|mr|request|range|ref) DIFFERS="$(g status --porcelain)"; [ "$HEAD" = "$CURRENT" ] || DIFFERS=yes ;;
  *) DIFFERS="" ;;
esac
if [ -n "$DIFFERS" ]; then
  TREE="$SCRATCH/tree"
  g worktree add -q --detach "$TREE" "$HEAD" >/dev/null 2>"$SCRATCH/tree.err" ||
    stop "the reviewed commit cannot be checked out: $(tail -1 "$SCRATCH/tree.err")" 5
  rm -f "$SCRATCH/tree.err"
  # shellcheck disable=SC2034  # written to run.env by name
  CLEANUP="git -C $(printf %q "$REPO") worktree remove --force $(printf %q "$TREE")"
fi

RUN="$SCRATCH/run.env"
for v in SCRIPTS REPO TREE BASE HEAD PATHSPEC SCRATCH DET TS PLATFORM OWNER NAME PR THIRD_PARTY CLEANUP; do
  printf '%s=%q\n' "$v" "${!v}"
done > "$RUN"
bash "$SCRIPTS/review-moved.sh" --env "$RUN" --start >/dev/null
printf '%s\n' "$RUN" > "$SESSION_DIR/current"

# ---- what the reviewer reads ------------------------------------------------
printf 'Target: %s\n' "$TARGET"
[ -n "$BASE_NOTE" ] || BASE_NOTE="${TARGET_BRANCH:+ (merge base with $TARGET_BRANCH)}"
printf 'Base: %s%s\n' "$BASE" "$BASE_NOTE"
printf 'Head: %s%s\n' "$HEAD" "$([ "$SNAPSHOT" -eq 0 ] || printf ' (snapshot of the working tree)')"
printf 'Tree: %s\n' "$TREE"
printf 'Scratch: %s\n' "$SCRATCH"
printf 'Forge: %s %s%s\n' "$PLATFORM" "${OWNER:+$OWNER/}$NAME" "${PR:+, request $PR}"
if [ "$THIRD_PARTY" -eq 1 ]; then
  printf 'Third-party code: run no build, test or linter of the project before the user agrees.\n'
fi
printf 'Profile: %s\n' "$(jq -c . "$SCRATCH/profile.json")"
[ -z "$NOTES" ] || printf 'Notes:\n%s' "$NOTES"
printf 'Files: %s, hunks: %s (path, class, hunks)\n' "$(grep -c '' "$SCRATCH/files.tsv")" \
  "$(jq -r .hunks_total "$SCRATCH/facts.json")"
head -60 "$SCRATCH/files.tsv"
[ "$(grep -c '' "$SCRATCH/files.tsv")" -le 60 ] || printf '... the rest is in %s\n' "$SCRATCH/files.tsv"
printf '%s\n' "$RUN"
