#!/usr/bin/env bash
# Where does work get recorded for the repository we are standing in?
#
# Emits shell-sourceable KEY=VALUE lines. Callers (/feature, /fix) use
# this instead of each guessing at a forge, so the same repository always lands
# in the same tracker.
#
# Order is deliberate: a note store first when one is grafted onto the session,
# then the repository's own forge, then a local draft file. The note store wins
# because it is the only destination that survives a repository being moved,
# renamed, or mirrored.
#
# This script CANNOT see MCP servers — they live in the agent's tool list, not
# the shell. It reports what it can prove from disk and the network, and marks
# the note store UNKNOWN for the agent to resolve against its own tool list.
set -uo pipefail

emit() { printf '%s=%s\n' "$1" "$2"; }

root=$(git rev-parse --show-toplevel 2>/dev/null) || root=""
emit REPO_ROOT "$root"
[ -z "$root" ] && { emit FORGE none; emit REASON "not in a git work tree"; exit 0; }

remote=$(git -C "$root" remote get-url origin 2>/dev/null || echo "")
# Never echo the remote itself: a token embedded in the URL would land in the
# transcript. Strip any user:password@ before anything is emitted.
safe_remote=$(printf '%s' "$remote" | sed -E 's#://[^/]*@#://#')
emit REMOTE "$safe_remote"
emit REMOTE_HAS_CREDENTIAL "$(printf '%s' "$remote" | grep -qE '^https?://[^/]*@|^[a-z+]+://[^/@:]+:[^/]*@' && echo 1 || echo 0)"

# Project path with every subgroup kept. A greedy .*[:/] would eat all but the
# last two segments and turn acme/products/messaging/service into messaging/service,
# which 404s on every acme project — they are all in subgroups.
#
# With a scheme, the authority ends at the first "/" and the login at its last
# "@". In the user@host:path form only what precedes the first ":" can hold the
# login: an "@" or a number in the path belongs to the path. Anything else is a
# local path, which has no host.
case "$remote" in
  *://*)
    rest=${remote#*://}
    authority=${rest%%/*}
    host=${authority##*@}
    host=${host%%:*}
    path=${rest#"$authority"}
    path=${path#/}
    ;;
  *:*)
    host=${remote%%:*}
    path=${remote#*:}
    case "$host" in
      */*) host=""; path=$remote ;;
      *)   host=${host##*@} ;;
    esac
    ;;
  *)
    host=""
    path=$remote
    ;;
esac
path=${path%.git}
emit HOST "$host"
emit PROJECT_PATH "$path"
emit PROJECT_ENC "$(python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1], safe=""))' "$path" 2>/dev/null || printf '%s' "$path")"

case "$host" in
  github.com)      emit FORGE github ;;
  gitlab.*|*gitlab*) emit FORGE gitlab ;;
  "")              emit FORGE none ;;
  *)               emit FORGE unknown ;;
esac

emit GH_CLI "$(command -v gh >/dev/null 2>&1 && echo 1 || echo 0)"
emit GLAB_CLI "$(command -v glab >/dev/null 2>&1 && echo 1 || echo 0)"
emit GITLAB_API_URL "${GITLAB_API_URL:-}"
emit GITLAB_TOKEN_IN_ENV "$([ -n "${GITLAB_PERSONAL_ACCESS_TOKEN:-}" ] && echo 1 || echo 0)"
emit NODE_EXTRA_CA_CERTS "${NODE_EXTRA_CA_CERTS:-}"

emit DEFAULT_BRANCH "$(git -C "$root" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null | sed 's|^origin/||')"
emit CURRENT_BRANCH "$(git -C "$root" symbolic-ref --quiet --short HEAD 2>/dev/null || echo DETACHED)"
# Session notes (.claude/contexts, plans, goals) do not make the tree dirty.
emit DIRTY "$(git -C "$root" status --porcelain -- . ':(exclude).claude/contexts' ':(exclude).claude/plans' ':(exclude).claude/goals' 2>/dev/null | wc -l | tr -d ' ')"

# The issue the branch is named for: a candidate subject, to compare with the
# request (tracker.md section 3).
emit BRANCH_ISSUE "$(git -C "$root" symbolic-ref --quiet --short HEAD 2>/dev/null | sed -nE 's#^(feature|fix|feat|bugfix)/([0-9]+)-.*#\2#p')"

emit LOCAL_DRAFTS "$([ -d "$root/.drafts" ] && echo 1 || echo 0)"
emit LEDGER_DIR "$root/.claude/issues"
emit LEDGER_COUNT "$(ls "$root/.claude/issues" 2>/dev/null | wc -l | tr -d ' ')"

# Resolved by the agent against its own tool list, not from the shell.
emit NOTE_STORE UNKNOWN
