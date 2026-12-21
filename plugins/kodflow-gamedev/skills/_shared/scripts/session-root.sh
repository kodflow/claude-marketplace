#!/bin/bash
# session-root.sh — the two paths a run of a skill works with, as plain text.
#
#   bash session-root.sh <skill>
#
#   ROOT=<the project: the git work tree of the current folder, else that folder>
#   SCRATCH=<a new, empty directory, this run's only>
#
# A skill injects this command at the top of its body, so the paths are on the
# page before the first step: a shell variable set in one Bash call is empty in
# the next. Every call makes another directory, so two runs never share one.
# Nothing is written in the project. The argument is the skill's own name,
# never the user's text. Exit 1, with the reason on the SCRATCH line, when no
# directory can be made.
#
# bash 3.2 (macOS /bin/bash), BSD tools and Git Bash.
set -u

name=${1:-run}
case "$name" in *[!a-z0-9-]*) name=run ;; esac

native() {   # Git Bash's /tmp/x as the C:/… the other tools understand
    if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s\n' "$1"; fi
}

root=$(GIT_OPTIONAL_LOCKS=0 git rev-parse --show-toplevel 2>/dev/null) || root=
[ -n "$root" ] || root=$(pwd)
printf 'ROOT=%s\n' "$(native "$root")"

tmp=${TMPDIR:-/tmp}
if scratch=$(mktemp -d "${tmp%/}/kodflow-$name.XXXXXX" 2>/dev/null); then
    printf 'SCRATCH=%s\n' "$(native "$scratch")"
else
    printf 'SCRATCH=none (cannot create a directory under %s)\n' "$tmp"
    exit 1
fi
