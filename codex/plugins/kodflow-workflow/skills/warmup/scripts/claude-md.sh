#!/bin/bash
# ============================================================================
# claude-md.sh - what /warmup update measures in the CLAUDE.md files
# ============================================================================
# usage: claude-md.sh coverage | refs FILE | orphans | renames FILE
#                   | dated FILE... | outline FILE | conventions
# Paths are read and printed relative to the root of the repository. Nothing is
# written in it. `command grep`: a shell may define grep as a function whose
# `(^|[^X])` matches only at the start of a line.
# ============================================================================
set -u

usage() { sed -n '5,6s/^# //p' "$0" >&2; exit 2; }

# Names are printed as they are, accents included.
git() { command git --no-optional-locks -c core.quotePath=false "$@"; }

# Folders whose ignored CLAUDE.md files are copies, not the user's. drift.py
# holds the same two lists.
SKIP='(^|/)(\.git|node_modules|vendor|\.worktrees|worktrees|\.venv|venv|dist|build|target|bin|third_party|testdata|zig-out|zig-cache|__pycache__|logs|audits)/'

# Third-party text, tracked or not: never the project's instructions.
VENDORED='(^|[/"])(vendor|node_modules|third_party|testdata)/'

# <tracked|untracked|ignored>\t<path> of every instruction file, as git prints
# it. The user may keep them out of git: ignored ones count, the copies aside.
listed() {
  set -- '*CLAUDE.md' '*CLAUDE.local.md' '*AGENTS.md'
  {
    git ls-files --cached -- "$@" | command grep -vE "$VENDORED" | awk '{ print "tracked\t" $0 }'
    git ls-files --others --exclude-standard -- "$@" | command grep -vE "$VENDORED" | awk '{ print "untracked\t" $0 }'
    git ls-files --others --ignored --exclude-standard -- "$@" | command grep -vE "$SKIP" | awk '{ print "ignored\t" $0 }'
  } | command grep -E "$(printf '\t')\"?(.*/)?(CLAUDE|CLAUDE\.local|AGENTS)\.md\"?\$" | sort -u
}
claude_files() {
  listed | while IFS=$'\t' read -r state f; do
    [ -f "$f" ] && printf '%s\t%s\n' "$state" "$f"   # not one deleted on disk
  done
}

# Source, script and configuration files, as git prints them; an executable
# without an extension is a script.
code_files() {
  {
    git ls-files --cached --others --exclude-standard -- \
      '*.go' '*.ts' '*.tsx' '*.mts' '*.js' '*.jsx' '*.mjs' '*.cjs' '*.vue' '*.svelte' '*.py' '*.rs' '*.java' '*.kt' '*.scala' \
      '*.c' '*.h' '*.cc' '*.cpp' '*.cxx' '*.hpp' '*.m' '*.mm' '*.cs' '*.php' '*.rb' '*.swift' '*.zig' '*.lua' '*.dart' '*.ex' '*.exs' \
      '*.sh' '*.bash' '*.zsh' '*.bats' '*.ps1' '*.sql' '*.proto' '*.graphql' '*.tf' '*.hcl' '*.j2' '*.mk' '*Dockerfile*' '*Makefile' \
      '*.yml' '*.yaml' '*.toml' '*.ini' '*.cfg' '*.conf' '*.json'
    git ls-files -s | awk '$1 == "100755" { sub(/^[^\t]*\t/, ""); if ($0 !~ /\.[^\/]*$/) print }'
    git ls-files --others --exclude-standard | awk '!/\.[^\/]*$/' \
      | while IFS= read -r f; do if [ -f "$f" ] && [ -x "$f" ]; then printf '%s\n' "$f"; fi; done
  } | command grep -vE "$VENDORED"'|(^|[/"])(__pycache__|migrations|cassettes|__snapshots__|\.[^/]+)/|(^|[/"])([^/]*-lock|npm-shrinkwrap|packages\.lock)\.json"?$' \
    | sort -u
}

# Symbolic link: the file of the repository it names, from the root.
target() {
  [ -L "$1" ] || return 0
  t=$(readlink "$1"); case "$t" in /*) ;; *) t=$(dirname "$1")/$t ;; esac
  d=$(cd "$(dirname "$t")" 2>/dev/null && pwd -P) || return 0
  case "$d/" in "$(pwd -P)"/*) t="$d/$(basename "$t")"; printf '%s\n' "${t#"$(pwd -P)"/}" ;; esac
}

# Files:   <tracked|untracked|ignored>\t<lines>\t<characters>\t<path>
#          <path> is `link -> file` for a symbolic link: one row for the two
# Folders: create\t<direct code files>\t<dir>   holds code, has no CLAUDE.md
#          hub\t<children>\t<dir>               holds only folders, has no CLAUDE.md
# Left out: skipped\t<n>\t<why>
coverage() {
  FILES=$(claude_files)
  sizes
  # AGENTS.md alone: a CLAUDE.md would stop Claude Code reading it.
  if ! printf '%s\n' "$FILES" | command grep -qE 'AGENTS\.md$' \
    || printf '%s\n' "$FILES" | command grep -qE 'CLAUDE(\.local)?\.md$'; then folders; fi
  { listed | cut -f2-; code_files; } | sort -u | awk '/^"/ { n++ }
    END { if (n) print "skipped\t" n "\tnames with a quote, a backslash or a control character: read them with git ls-files" }'
}
sizes() {
  [ -n "$FILES" ] || return 0
  LINKS=$(printf '%s\n' "$FILES" | cut -f2- | while IFS= read -r f; do target "$f"; done)
  printf '%s\n' "$FILES" | while IFS=$'\t' read -r state f; do
    if [ -n "$LINKS" ] && printf '%s\n' "$LINKS" | command grep -qxF -- "$f"; then continue; fi
    to=$(target "$f")
    printf '%s\t%s\t%s\t%s\n' "$state" "$(wc -l < "$f" | tr -d ' ')" "$(wc -m < "$f" | tr -d ' ')" "$f${to:+ -> $to}"
  done
}
folders() {
  {
    printf '%s\n' "$FILES" | sed -n -e "s#^[a-z]*$(printf '\t')#/#" -e 's#/\.claude/CLAUDE\.md$#/CLAUDE.md#' \
      -e 's#^/CLAUDE\.md$#has .#p' -e 's#^/\(.*\)/CLAUDE\.md$#has \1#p'
    code_files | while IFS= read -r f; do [ -f "$f" ] && printf '%s\n' "$f"; done \
      | sed -e 's|/[^/]*$||' -e t -e 's|.*|.|' \
      | sed -E 's#((^|/)([a-z0-9_-]*-)?roles/[^/]+)/(tasks|defaults|handlers|templates|files|vars|meta)(/.*)?$#\1#' \
      | sed 's/^/code /'
  } | awk '
      { kind = $1; d = substr($0, 6) }
      kind == "has" { has[substr($0, 5)] = 1; next }
      { n[d]++
        # every folder above it, with the child that leads here
        while (d != ".") { p = d; if (!sub(/\/[^\/]*$/, "", p)) p = "."
          if (!((p, d) in seen)) { seen[p, d] = 1; kids[p]++ }
          d = p } }
      END {
        for (d in n) if (!(d in has)) print "create\t" n[d] "\t" d
        # a single child is a path segment, not a hub; the root always gets its file
        for (d in kids) if (!(d in n) && !(d in has) && (kids[d] > 1 || d == ".")) print "hub\t" kids[d] "\t" d
      }' | sort -t"$(printf '\t')" -k3
}

# Broken file references of one CLAUDE.md, by suffix match on the tracked files:
# docs often write `x.sh` for `scripts/x.sh`.
refs() {
  f=$1; d=$(dirname "$f")
  LIST=$(mktemp "${TMPDIR:-/tmp}/claude-md.XXXXXX") || exit 1
  trap 'rm -f "$LIST"' EXIT
  git ls-files --cached --others --exclude-standard > "$LIST"
  # shellcheck disable=SC2016
  command grep -oE '`[A-Za-z0-9_./-]+(\.(sh|md|go|ts|tsx|js|mjs|py|rs|tf|hcl|yml|yaml|j2|json|toml|sql|html|css|env|txt|conf|cfg|service|timer|mod|sum)|/)`' "$f" \
    | tr -d '`' | sort -u | while IFS= read -r t; do
        case "$t" in /*|~*|*://*) continue ;; esac
        p=${t%/}
        if [ -e "$d/$p" ] || [ -e "$p" ]; then continue; fi
        esc=$(printf '%s' "$p" | sed 's/[][\.*^$/]/\\&/g')
        command grep -qE "(^|/)$esc(/|\$)" "$LIST" || echo "$t"
      done
}

# A folder with a CLAUDE.md and no tracked file other than .md; the one in
# .claude/ speaks for the folder above.
orphans() {
  claude_files | cut -f2- | command grep -E '(^|/)CLAUDE\.md$' | command grep -vE '(^|/)\.claude/CLAUDE\.md$' \
    | while IFS= read -r f; do d=$(dirname "$f")
        [ -n "$(git ls-files --cached --others --exclude-standard -- "$d" | command grep -v '\.md$' | head -1)" ] \
          || echo "$f"; done
}

# Renames since this CLAUDE.md was last written, whose old name it still cites.
renames() {
  f=$1; d=$(dirname "$f"); [ "$d" = . ] && pre="" || pre="$d/"
  base=$(git log -1 --format=%H -- "$f")
  if [ -z "$base" ]; then echo "SKIPPED (not tracked, no history): $f"   # say it, do not skip silently
  else git diff -M --name-status --diff-filter=R "$base" HEAD \
    | awk -F'\t' -v p="$pre" 'index($2,p)==1 || index($3,p)==1 {print $2 "\t" $3}' \
    | while IFS=$'\t' read -r old new; do
        rel=${old#"$pre"}
        command grep -qF -- "$rel" "$f" && printf '%s -> %s\n' "$old" "$new"
      done | head -20
  fi
}

# A status phrase and a date on the same line OR the next one (the date often
# sits on the following line). A bare "rien" or "etat" is not a status: "rien
# (n'est) deploye|converge|applique" and "etat au|:" are.
dated() {
  for f in "$@"; do
    awk -v F="$f" '
      { l[NR]=$0 }
      END { for (i=1;i<=NR;i++) {
              w = l[i] (i<NR ? " " l[i+1] : "")
              if (tolower(l[i]) ~ /(as of|status:|(état|etat) (au|du|:)|en service|en production|est en ligne|en ligne depuis|deployed|déployé|rien (n.est )?(déployé|deploye|converg|appliqué|applique)|pas (déployé|deploye)|wip)/ \
                  && w ~ /(20[0-9][0-9]-[01][0-9]-[0-3][0-9]|[0-3][0-9]\/[01][0-9]\/20[0-9][0-9])/)
                printf "%s:%d:%s\n", F, i, substr(l[i],1,160) } }' "$f"
  done | head -50
}

# Sections with their start line and bytes, ignoring `#` lines inside fenced
# code blocks (a shell comment is not a heading).
outline() {
  # A fence closes on its own character, at least as long, with nothing after.
  LC_ALL=C awk '{ was = fence }
       was != "" { s = $0; gsub(/^[ \t]+|[ \t\r]+$/, "", s)
         if (index(s, fence) == 1) { gsub(substr(fence, 1, 1), "", s); if (s == "") fence = "" } }
       was == "" && /^[ \t]*(```|~~~)/ { match($0, /(```+|~~~+)/); fence = substr($0, RSTART, RLENGTH) }
       fence == "" && /^#(#?#?) / { if (h) printf "%d\t%d\t%s\n", start, bytes, h
                               h = $0; start = NR; bytes = 0 }
       { bytes += length($0) + 1 }
       END { if (h) printf "%d\t%d\t%s\n", start, bytes, h }' "$1"
}

# A file name present in at least 3 sibling folders and absent from the parent's
# CLAUDE.md. Prints: <sibling count>\t<parent>\t<file name>
conventions() {
  git ls-files | awk -F/ 'NF>1 { p=$0; if (NF>2) sub("/[^/]+/[^/]+$","",p); else p="."; k=p "\t" $NF
      if (!((k,$(NF-1)) in s)) { s[k,$(NF-1)]=1; n[k]++ } }
    END { for (k in n) if (n[k]>=3) print n[k] "\t" k }' \
    | while IFS="$(printf '\t')" read -r c par f; do
        set --
        for p in "$par/CLAUDE.md" "$par/.claude/CLAUDE.md"; do [ -f "$p" ] && set -- "$@" "$p"; done
        [ $# -gt 0 ] || continue
        command grep -qF -- "$f" "$@" || printf '%s\t%s\t%s\n' "$c" "$par" "$f"
      done
}

[ $# -gt 0 ] || usage
cmd=$1; shift
root=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "claude-md.sh: not a git work tree" >&2; exit 4; }
case "$cmd" in
  refs|renames|dated|outline)
    [ $# -gt 0 ] || usage
    for f in "$@"; do [ -f "$root/$f" ] || { echo "claude-md.sh: no such file from the root of the repository: $f" >&2; exit 2; }; done ;;
esac
cd "$root" || exit 1
case "$cmd" in
  coverage)    coverage ;;
  refs)        refs "$1" ;;
  orphans)     orphans ;;
  renames)     renames "$1" ;;
  dated)       dated "$@" ;;
  outline)     outline "$1" ;;
  conventions) conventions ;;
  *)           usage ;;
esac
exit 0
