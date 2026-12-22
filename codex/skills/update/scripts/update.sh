#!/usr/bin/env bash
# update.sh - compare a project's devcontainer with its template, and update it.
#
# Rule for every file: add what is absent, refresh what still is what this
# script last wrote, keep and name everything else. The checksums of what it
# wrote sit beside each version file (.template-files), so a file changed here,
# or one it never wrote, is replaced only when --replace names its component:
# after a copy in ~/.claude/backups, and in a project only when git holds it.
# A document with a later date here, a read-only file and one that a link takes
# out of the project are never replaced. No file is deleted. --fix-features
# empties caches: see update-feature-refresh.sh. ~/.claude/settings.json is
# never read nor written.

set -uo pipefail

DC_REPO="kodflow/devcontainer-template"
INFRA_REPO="kodflow/infrastructure-template"
BRANCH="main"

PROJECT_COMPONENTS="hooks lifecycle image-hooks shared-utils p10k settings compose mcp-template mcp-fragments features docs templates devcontainer dockerfile vscode"
HOME_COMPONENTS="hooks docs templates"
INFRA_COMPONENTS="modules stacks ansible packer ci tests"
ALL_COMPONENTS="plugins $PROJECT_COMPONENTS $INFRA_COMPONENTS"

SHARED="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_shared/scripts" 2>/dev/null && pwd)"

usage() {
    cat <<TXT
Usage: update.sh [--check] [--component NAME[,NAME]] [--target project|home|all]
                 [--replace NAME[,NAME]] [--diff] [--json]
                 [--source DIR] [--infra-source DIR]
       update.sh --fix-features [--source DIR]

  --check         compare only: write nothing
  --component     these components only (the version file is then left alone)
  --target        project: the .devcontainer of this repository, and its
                  infrastructure folders (default)
                  home: ~/.claude (hooks, docs, templates)
                  all: both. --check shows both on a host
  --replace       take the template's version of the files changed here, for
                  these components
  --diff          print the difference of every file changed here (with --check,
                  nothing is written)
  --json          print the result as JSON (the messages go to stderr)
  --source        an extracted devcontainer-template instead of a download
  --infra-source  the same for infrastructure-template
  --fix-features  in the template repository: bump and stage the features whose
                  content changed since their last version. Elsewhere: refresh
                  the feature caches of this machine (prunes the Docker build cache).
                  Not with --check

Components: $ALL_COMPONENTS

Exit: 0 up to date or updated, 10 (--check) something differs, 1 error.
TXT
}

die() { echo "update: $*" >&2; exit 1; }

# in_list WORD "a b c"
in_list() { case " $2 " in *" $1 "*) return 0 ;; esac; return 1; }

# names_of "a,b" -> "a b", or stops on an unknown name
names_of() {
    local list name
    list="$(printf '%s' "$1" | tr ',' ' ')"
    [ -n "${list// /}" ] || die "no component named. Components: $ALL_COMPONENTS"
    for name in $list; do
        in_list "$name" "$ALL_COMPONENTS" || die "unknown component: $name. Components: $ALL_COMPONENTS"
    done
    printf '%s' "$list"
}

CHECK=0 JSON=0 DIFF=0 FIX=0
SELECTED="" REPLACED="" TARGET="" SOURCE="" INFRA_SOURCE=""
while [ $# -gt 0 ]; do
    case "$1" in
        --component|--replace|--target|--source|--infra-source)
            [ $# -ge 2 ] || die "$1 needs a value" ;;
    esac
    case "$1" in
        --check) CHECK=1 ;;
        --json) JSON=1 ;;
        --diff) DIFF=1 ;;
        --fix-features) FIX=1 ;;
        --component) SELECTED="$(names_of "$2")" || exit 1; shift ;;
        --replace) REPLACED="$(names_of "$2")" || exit 1; shift ;;
        --target) TARGET="$2"; shift ;;
        --source) SOURCE="$2"; shift ;;
        --infra-source) INFRA_SOURCE="$2"; shift ;;
        --help|-h) usage; exit 0 ;;
        *) die "unknown option: $1 (see --help)" ;;
    esac
    shift
done
[ "$CHECK$FIX" != 11 ] || die "--check writes nothing, --fix-features writes: give one of them"
case "$TARGET" in ""|project|home|all) ;; *) die "unknown target: $TARGET (project, home or all)" ;; esac
for dir in "$SOURCE" "$INFRA_SOURCE"; do
    [ -z "$dir" ] || [ -d "$dir" ] || die "not a folder: $dir"
done
[ -z "$SOURCE" ] || SOURCE="$(cd "$SOURCE" && pwd)"
[ -z "$INFRA_SOURCE" ] || INFRA_SOURCE="$(cd "$INFRA_SOURCE" && pwd)"
[ "$JSON" = 0 ] || command -v jq >/dev/null 2>&1 || die "--json needs jq"

WORK="$(mktemp -d)" || die "no temporary folder"
trap 'rm -rf "$WORK"' EXIT
exec 3>&1
[ "$JSON" = 0 ] || exec 1>&2

in_container() { [ -f /.dockerenv ] || [ -f /run/.containerenv ] || [ -n "${DEVCONTAINER:-}" ]; }
wants() { [ -z "$SELECTED" ] || in_list "$1" "$SELECTED"; }

# --- where ------------------------------------------------------------------
ROOT="$PWD"
if [ ! -d "$ROOT/.devcontainer" ]; then
    top="$(git rev-parse --show-toplevel 2>/dev/null)" && [ -d "$top" ] && ROOT="$(cd "$top" && pwd)"
fi
cd "$ROOT" || die "cannot enter $ROOT"
ROOT_REAL="$(pwd -P)"

DO_PROJECT=0 DO_HOME=0
case "$TARGET" in
    project) DO_PROJECT=1 ;;
    home) DO_HOME=1 ;;
    all) DO_PROJECT=1; DO_HOME=1 ;;
    *) DO_PROJECT=1; if [ "$CHECK" = 1 ] && ! in_container; then DO_HOME=1; fi ;;
esac

REPO_MODE="$(bash "$SHARED/update-repo-mode.sh")" || die "cannot run $SHARED/update-repo-mode.sh"

PROFILE="devcontainer"
for dir in modules stacks ansible; do
    [ ! -d "$dir" ] || PROFILE="infrastructure"
done

# --- the sources ------------------------------------------------------------
# download REPO -> the extracted folder on stdout, or a failure
download() {
    local label="${1#*/}" dir="$WORK/${1#*/}" tar="$WORK/${1#*/}.tar.gz" code top
    code="$(curl -sL --connect-timeout 20 -w '%{http_code}' -o "$tar" "https://api.github.com/repos/$1/tarball/$BRANCH")"
    if [ "$code" != 200 ] || [ ! -s "$tar" ]; then
        echo "  ✗ $label download failed (HTTP $code)" >&2
        return 1
    fi
    if ! mkdir -p "$dir" || ! tar xzf "$tar" -C "$dir"; then
        echo "  ✗ $label extraction failed" >&2
        return 1
    fi
    for top in "$dir"/*/; do
        [ -d "$top" ] || break
        printf '%s' "${top%/}"
        return 0
    done
    echo "  ✗ $label is empty" >&2
    return 1
}

# The tarball's top folder is <owner>-<repo>-<commit>.
commit_of() {
    local sha="${1##*-}"
    case "$sha" in
        *[!0-9a-f]*) return 0 ;;
        ???????*) printf '%.7s' "$sha" ;;
    esac
}

# --- one component ----------------------------------------------------------
FAILED="" KEPT_TOTAL=0 DIFFERING=0 COMPARED=0
REPORT="$WORK/report"
: > "$REPORT"

# open_target LABEL BASE RECORD: what follows is relative to BASE
open_target() {
    LABEL="$1" BASE="$2" RECORD="$3"
    COMPARED=0 WRITE_FAILED=0 BACKUP=""
    SEEN="$WORK/seen"
    : > "$SEEN"
}

KINDS="local readonly outside uncommitted newer removed"

begin() {
    local kind
    NAME="$1"
    N_TOTAL=0 N_ABSENT=0 N_DIFFERS=0 N_WRITTEN=0 N_FAILED=0 N_LOCAL=0
    N_NEWER=0 PROBLEM="" REPLACE=0
    for kind in $KINDS; do : > "$WORK/names.$kind"; done
    if in_list "$1" "$REPLACED"; then REPLACE=1; fi
}

sum_of() { cksum < "$1" 2>/dev/null | awk '{ print $1 " " $2 }'; }
remember() { printf '%s %s\n' "$(sum_of "$2")" "$1" >> "$SEEN"; }

# The container image lists every version of a feature file it shipped.
shipped_by_image() {
    local manifest="${FEATURES_MANIFEST:-/etc/devcontainer-template/.template-files.json}" sha
    case "$1" in .devcontainer/features/*) ;; *) return 1 ;; esac
    [ -f "$manifest" ] || return 1
    sha="$( (sha256sum "$2" 2>/dev/null || shasum -a 256 "$2" 2>/dev/null) | awk '{ print $1 }')"
    [ -n "$sha" ] && jq -e --arg f "${1#.devcontainer/features/}" --arg h "sha256:$sha" \
        '.files[$f] == $h or ((.previous_hashes[$f] // []) | index($h)) != null' "$manifest" >/dev/null 2>&1
}

# untouched REL FILE: FILE still is what this script, or the image, wrote
untouched() {
    [ -f "$2" ] || return 1
    if [ -f "$RECORD" ] && grep -Fxq -- "$(sum_of "$2") $1" "$RECORD"; then return 0; fi
    shipped_by_image "$1" "$2"
}

# was_written REL: this script wrote it once
was_written() {
    [ -f "$RECORD" ] && P="$1" awk '{ sub(/^[0-9]+ [0-9]+ /, "") } $0 == ENVIRON["P"] { f = 1 } END { exit !f }' "$RECORD"
}

# keep KIND REL: the file stays as it is, and finish names it
keep() {
    N_LOCAL=$((N_LOCAL + 1))
    printf '%s\n' "$2" >> "$WORK/names.$1"
}

name_all() { # KIND TEXT
    local count
    count="$(wc -l < "$WORK/names.$1" | tr -d ' ')"
    [ "$count" -gt 0 ] || return 0
    printf '      %s: %s\n' "$2" "$(LC_ALL=C sort "$WORK/names.$1" | awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $0 }')"
}

# followed PATH: the path that its links lead to
followed() {
    local path="$1" to n=0
    while [ -L "$path" ] && [ "$n" -lt 40 ]; do
        to="$(readlink "$path")"
        case "$to" in /*) path="$to" ;; *) path="$(dirname "$path")/$to" ;; esac
        n=$((n + 1))
    done
    printf '%s' "$path"
}

# real_folder PATH: the physical folder of PATH, or of the nearest one that exists
real_folder() {
    local dir="$1"
    while [ ! -d "$dir" ]; do dir="$(dirname "$dir")"; done
    (cd "$dir" && pwd -P)
}

# leaves_project PATH: links take it out of the project. In ~/.claude they are the user's choice.
SEEN_DIR="" SEEN_REAL=""
leaves_project() {
    local path="$1"
    [ "$LABEL" != home ] || return 1
    if [ -L "$path" ]; then path="$(followed "$path")"; fi
    [ -d "$path" ] || path="$(dirname "$path")"
    if [ "$path" != "$SEEN_DIR" ]; then SEEN_DIR="$path"; SEEN_REAL="$(real_folder "$path")"; fi
    case "$SEEN_REAL/" in "$ROOT_REAL"/*) return 1 ;; esac
}

# out_of_project PATH: the same for a whole component, which is then left alone
out_of_project() {
    leaves_project "$1" || return 1
    PROBLEM="${1#"$BASE"/} is a link to $SEEN_REAL, out of the project, nothing written"
}

# may_write DST REL: false for a file that must stay whatever was asked
may_write() {
    if leaves_project "$1"; then keep outside "$2"; return 1; fi
    if [ -e "$1" ] && [ ! -w "$1" ]; then keep readonly "$2"; return 1; fi
}

# may_replace DST REL: --replace is about to lose what the user wrote. Git must
# hold it; where there is no git, a copy is made first.
may_replace() {
    local real dir
    real="$(followed "$1")"; dir="$(dirname "$real")"
    if [ "$LABEL" != home ] && git -C "$dir" rev-parse --show-toplevel >/dev/null 2>&1; then
        if git -C "$dir" ls-files --error-unmatch -- "$real" >/dev/null 2>&1 \
            && [ -z "$(git -C "$dir" status --porcelain -- "$real" 2>&1)" ]; then return 0; fi
        keep uncommitted "$2"
        return 1
    fi
    [ "$CHECK" = 0 ] || return 0
    if [ -z "$BACKUP" ]; then
        BACKUP="${RECORD%/*}/backups/update-$(date -u +%Y%m%dT%H%M%SZ)"
        if [ -e "$BACKUP" ]; then BACKUP="$BACKUP-$$"; fi
    fi
    if mkdir -p "$(dirname "$BACKUP/$2")" && cp -p "$1" "$BACKUP/$2"; then return 0; fi
    N_FAILED=$((N_FAILED + 1))
    return 1
}

keep_local() { # REL OURS THEIRS
    keep local "$1"
    if [ "$DIFF" = 1 ]; then
        echo "  difference of $1 (- here, + template):"
        diff -u "$2" "$3" 2>&1 | sed 's/^/     /'
    fi
}

# put SRC DST: DST is replaced in one step, so a full disk leaves it whole. Its
# mode stays, and a link still leads to it.
put() {
    local real new
    real="$(followed "$2")"; new="$real.kf-new.$$"
    if [ -e "$real" ] && [ ! -w "$real" ]; then return 1; fi
    if { [ ! -e "$real" ] || cp -p "$real" "$new"; } && cp "$1" "$new" && mv -f "$new" "$real"; then return 0; fi
    rm -f "$new"
    return 1
}

write_file() { # SRC DST REL
    if mkdir -p "$(dirname "$2")" && put "$1" "$2"; then
        case "$2" in *.sh) chmod +x "$2" ;; esac
        N_WRITTEN=$((N_WRITTEN + 1))
        remember "$3" "$2"
    else
        N_FAILED=$((N_FAILED + 1))
    fi
}

sync_file() { # SRC DST
    local rel="${2#"$BASE"/}"
    N_TOTAL=$((N_TOTAL + 1))
    if [ ! -e "$2" ] && [ ! -L "$2" ]; then
        if leaves_project "$2"; then keep outside "$rel"; return 0; fi
        N_ABSENT=$((N_ABSENT + 1))
        if was_written "$rel"; then printf '%s\n' "$rel" >> "$WORK/names.removed"; fi
    elif cmp -s "$1" "$2"; then
        remember "$rel" "$2"
        return 0
    elif untouched "$rel" "$2"; then
        may_write "$2" "$rel" || return 0
        N_DIFFERS=$((N_DIFFERS + 1))
    elif [ "$REPLACE" = 1 ]; then
        if ! may_write "$2" "$rel" || ! may_replace "$2" "$rel"; then return 0; fi
        N_DIFFERS=$((N_DIFFERS + 1))
    else
        keep_local "$rel" "$2" "$1"
        return 0
    fi
    [ "$CHECK" = 1 ] || write_file "$1" "$2" "$rel"
}

# sync_glob DIR PATTERN DST: *.local.sh belongs to the project
sync_glob() {
    local file
    while IFS= read -r -d '' file; do
        case "$file" in *.local.sh) continue ;; esac
        sync_file "$file" "$3/${file##*/}"
    done < <(find "$1" -maxdepth 1 -type f -name "$2" -print0 2>/dev/null)
}

sync_tree() { # DIR DST
    local file
    while IFS= read -r -d '' file; do
        case "$file" in *.local.sh) continue ;; esac
        sync_file "$file" "$2/${file#"$1"/}"
    done < <(find "$1" -type f -print0 2>/dev/null)
}

# finish: print the component's line, from what was counted
finish() {
    local state changed=$((N_ABSENT + N_DIFFERS + N_LOCAL)) newer=""
    if [ "$N_TOTAL" = 0 ] && [ -z "$PROBLEM" ]; then
        state="not-shipped"
    elif [ -n "$PROBLEM" ]; then
        state="not-compared"
    elif [ "$N_LOCAL" -gt 0 ]; then
        state="local-changes"
    elif [ "$changed" = 0 ]; then
        state="same"
    elif [ "$N_ABSENT" = "$N_TOTAL" ]; then
        state="absent"
    else
        state="differs"
    fi
    if [ "$N_NEWER" -gt 0 ]; then newer=", $N_NEWER newer here"; fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$LABEL" "$NAME" "$state" "$changed" "$N_WRITTEN" "$N_FAILED" "$N_LOCAL" >> "$REPORT"

    if [ "$state" = "not-shipped" ]; then
        echo "  - $NAME: the template ships none"
        return 0
    fi
    if [ -z "$PROBLEM" ]; then COMPARED=$((COMPARED + 1)); fi
    [ "$state" = "same" ] || DIFFERING=$((DIFFERING + 1))
    KEPT_TOTAL=$((KEPT_TOTAL + N_LOCAL))

    if [ "$CHECK" = 1 ]; then
        [ "$state" = "same" ] && changed="$N_TOTAL"
        echo "  $NAME | $state | $changed files${PROBLEM:+ | $PROBLEM}"
    elif [ -n "$PROBLEM" ] || [ "$N_FAILED" -gt 0 ]; then
        WRITE_FAILED=1
        FAILED="$FAILED${FAILED:+, }$NAME ($LABEL)"
        echo "  ✗ $NAME: ${PROBLEM:-$N_FAILED file(s) could not be written}"
    elif [ "$N_LOCAL" -gt 0 ]; then
        echo "  ⚠ $NAME: $N_WRITTEN written, $N_LOCAL kept"
    else
        echo "  ✓ $NAME ($N_WRITTEN written, $((N_TOTAL - N_WRITTEN - N_NEWER)) already the same$newer)"
    fi
    name_all local "changed here"
    name_all readonly "read-only, kept"
    name_all outside "a link takes it out of the project, kept"
    name_all uncommitted "not committed, kept (commit it, then --replace)"
    name_all newer "newer here, kept"
    name_all removed "removed here, $([ "$CHECK" = 1 ] && echo "will be added back" || echo "added back")"
}

# close_target VERSION_FILE COMMIT: record what was written, stamp the version.
# The stamp covers the whole template: not after a partial or a failed run.
close_target() {
    local file
    [ "$CHECK" = 0 ] || return 0
    for file in "$RECORD" "$1"; do
        leaves_project "$file" || continue
        echo "  ✗ ${file##*/} is a link out of the project: neither ${RECORD##*/} nor ${1##*/} was written"
        FAILED="$FAILED${FAILED:+, }${file##*/} ($LABEL)"
        return 0
    done
    if [ -s "$SEEN" ]; then
        cat "$RECORD" > "$WORK/old" 2>/dev/null
        if ! awk '{ path = $0; sub(/^[0-9]+ [0-9]+ /, "", path) }
                  NR == FNR { now[path] = $0; next }
                  !(path in now) { print }
                  END { for (path in now) print now[path] }' "$SEEN" "$WORK/old" \
                | LC_ALL=C sort -k3 > "$WORK/new" \
           || ! cat "$WORK/new" > "$RECORD"; then
            FAILED="$FAILED${FAILED:+, }${RECORD##*/} ($LABEL)"
            return 0
        fi
    fi
    if [ "$WRITE_FAILED" = 1 ]; then
        echo "  ${1##*/} not written: a component could not be written"
    elif [ -n "$SELECTED" ]; then
        echo "  ${1##*/} not written: only some components were updated"
    elif [ "$COMPARED" = 0 ] || [ -z "$2" ]; then
        echo "  ${1##*/} not written: no component compared, or commit unknown"
    elif grep -Fq "\"$2\"" "$1" 2>/dev/null; then
        echo "  ✓ ${1##*/} ($2, unchanged)"
    elif printf '{"commit": "%s", "updated": "%s"}\n' "$2" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$1"; then
        echo "  ✓ ${1##*/} ($2)"
    else
        FAILED="$FAILED${FAILED:+, }${1##*/} ($LABEL)"
    fi
}

# --- the knowledge base -----------------------------------------------------
verified_of() {
    local d
    d="$(awk '{ sub(/\r$/, "") }
        NR == 1 && $0 != "---" { exit }
        NR > 1 && $0 == "---" { exit }
        /^verified:/ { gsub(/["\047]/, "", $2); print $2; exit }' "$1" 2>/dev/null)"
    case "$d" in
        [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) echo "$d" ;;
    esac
}

# reindex.py also rewrites the frontmatter of every document it reads. It runs
# on a copy and only the two index files come back, so no document changes.
# -L: a linked document is copied, never written through its link.
# The template's script runs, never one that the user may have changed.
rebuild_docs_index() { # DOCS ROOT_WRITTEN_IN_THE_INDEX REINDEX
    local docs="$1" copy="$WORK/index" file
    for file in INDEX.json INDEX.md; do
        if leaves_project "$docs/$file"; then
            echo "  ⚠ docs: index not rebuilt, a link takes $file out of the project"
            return 0
        fi
    done
    if [ ! -f "$3" ]; then
        echo "  ⚠ docs: index not rebuilt, the template ships no reindex.py"
        return 0
    fi
    if ! command -v python3 >/dev/null 2>&1; then
        echo "  ⚠ docs: python3 absent, index not rebuilt"
        return 0
    fi
    rm -rf "$copy"
    if mkdir "$copy" 2>/dev/null \
        && cp -RLp "$docs/." "$copy/" \
        && chmod -R u+w "$copy" \
        && python3 "$3" "$copy" >/dev/null 2>&1 \
        && jq --arg root "$2" '.root = $root' "$copy/INDEX.json" > "$copy/INDEX.json.new" \
        && [ -f "$copy/INDEX.md" ]; then
        if put "$copy/INDEX.json.new" "$docs/INDEX.json" && put "$copy/INDEX.md" "$docs/INDEX.md"; then
            echo "  ✓ docs index rebuilt"
        else
            WRITE_FAILED=1
            FAILED="$FAILED${FAILED:+, }docs index ($LABEL)"
            echo "  ✗ docs index could not be written"
        fi
    else
        echo "  ⚠ docs: index not rebuilt: reindex.py failed on a copy of $docs"
    fi
}

body_of() { awk 'NR == 1 && /^---\r?$/ { f = 1; next } f && /^---\r?$/ { f = 0; next } !f' "$1"; }

# A document with a later date here is never replaced; one with the same date
# and the same text is the same, since reindex.py rewrites the frontmatter. The
# rest follows the rule of every file. learned/ is the user's. The two index
# files are rebuilt, not copied over.
sync_docs() { # FROM TO
    local file rel theirs ours
    while IFS= read -r -d '' file; do
        rel="${file#"$1"/}"
        case "$rel" in learned/*|.*|*/.*) continue ;; esac
        if [ -e "$2/$rel" ] || [ -L "$2/$rel" ]; then
            case "$rel" in INDEX.json|INDEX.md) continue ;; esac
            theirs="$(verified_of "$file")"
            ours="$(verified_of "$2/$rel")"
            if [ -n "$theirs" ] && [[ "$ours" > "$theirs" ]]; then
                N_TOTAL=$((N_TOTAL + 1)) N_NEWER=$((N_NEWER + 1))
                printf '%s\n' "${2#"$BASE"/}/$rel" >> "$WORK/names.newer"
                continue
            elif [ -n "$theirs" ] && [ "$ours" = "$theirs" ] && ! cmp -s "$file" "$2/$rel" \
                && [ "$(body_of "$file")" = "$(body_of "$2/$rel")" ]; then
                N_TOTAL=$((N_TOTAL + 1))
                continue
            fi
        fi
        sync_file "$file" "$2/$rel"
    done < <(find "$1" -type f -print0 2>/dev/null)
}

# --- the merged files -------------------------------------------------------
# devcontainer.local.json holds what the project adds: it is merged over the
# template. Without it, a file that differs is kept and its difference printed.
sync_devcontainer_json() {
    local theirs="$1/.devcontainer/devcontainer.json" ours="$ROOT/.devcontainer/devcontainer.json"
    local override="$ROOT/.devcontainer/devcontainer.local.json" merge="$1/.devcontainer/images/scripts/merge-devcontainer-json.mjs"
    local before="$DIFF"
    [ -f "$theirs" ] || return 0
    if [ -f "$override" ]; then
        if ! command -v node >/dev/null 2>&1 || [ ! -f "$merge" ]; then
            PROBLEM="devcontainer.local.json cannot be merged (node or the merge script is absent), file kept"
            return 0
        fi
        if ! node "$merge" "$theirs" "$override" "$WORK/devcontainer.json" 2>"$WORK/merge.err"; then
            PROBLEM="devcontainer.local.json cannot be merged ($(grep -m1 Error "$WORK/merge.err")), file kept"
            return 0
        fi
        theirs="$WORK/devcontainer.json"
    fi
    DIFF=1
    sync_file "$theirs" "$ours"
    DIFF="$before"
    if [ "$N_LOCAL" -gt 0 ] && [ ! -f "$override" ]; then
        echo "  To keep these changes and still follow the template: write only the keys you add or"
        echo "  change in .devcontainer/devcontainer.local.json (strict JSON; an array replaces the"
        echo "  template's), then run again with --replace devcontainer."
    fi
}

# The devcontainer service comes from the template; everything else of the
# project (services, volumes, networks, secrets, configs, name, x-*) is merged
# over it. A volume or a network that both define keeps the project's value, and
# is named: nothing tells an old value of the template from a choice made here.
# The merge would put an alias before its anchor: a file with one is kept.
sync_compose() {
    local theirs="$1/.devcontainer/docker-compose.yml" ours="$ROOT/.devcontainer/docker-compose.yml"
    local merged="$WORK/compose.yaml" over="$WORK/over.yaml" clash rel="${ours#"$BASE"/}"
    [ -f "$theirs" ] || return 0
    if [ ! -f "$ours" ] || cmp -s "$theirs" "$ours"; then
        sync_file "$theirs" "$ours"
        return 0
    fi
    if grep -v '^[[:space:]]*#' "$ours" | grep -E '((:|-|,)[[:space:]]+|(\[|\{|,)[[:space:]]*)[&*][^[:space:]&*]' >/dev/null; then
        N_TOTAL=1
        echo "  compose: not merged, the file holds YAML anchors. Bring the template's changes by hand (--check --diff shows them)"
        keep_local "$rel" "$ours" "$theirs"
        return 0
    fi
    if ! command -v yq >/dev/null 2>&1; then
        PROBLEM="docker-compose.yml cannot be merged (yq is absent), file kept"
        return 0
    fi
    if ! cp "$theirs" "$merged" \
        || ! yq 'del(.services.devcontainer) | with_entries(select(.value != null))' "$ours" > "$over" \
        || ! yq -i ". *= load(\"$over\")" "$merged"; then
        PROBLEM="merge failed"
    fi
    if [ -n "$PROBLEM" ] || [ ! -s "$merged" ] || ! yq '.services.devcontainer' "$merged" >/dev/null 2>&1; then
        PROBLEM="docker-compose.yml cannot be merged, file kept"
        return 0
    fi
    if ! yq -o=json '.' "$theirs" > "$WORK/theirs.json" || ! yq -o=json '.' "$merged" > "$WORK/merged.json" \
        || ! clash="$(jq -rn --slurpfile t "$WORK/theirs.json" --slurpfile m "$WORK/merged.json" '
            [("volumes", "networks") as $k | ($t[0][$k] // {}) | to_entries[]
             | select($m[0][$k][.key] != .value) | "\($k).\(.key)"] | join(", ")' 2>/dev/null)"; then
        PROBLEM="docker-compose.yml cannot be compared after its merge, file kept"
        return 0
    fi
    clash="${clash%$'\r'}"
    sync_file "$merged" "$ours"
    if [ -n "$clash" ]; then
        echo "  compose: not the template's value, kept: $clash. To take the template's, delete them here, then --replace compose"
        [ "$N_LOCAL" -gt 0 ] || keep local "$rel ($clash)"
    fi
}

# The template only adds the keys the project does not set.
sync_vscode() {
    local theirs="$1/.vscode/settings.json" ours="$ROOT/.vscode/settings.json" merged="$WORK/vscode.json"
    [ -f "$theirs" ] || return 0
    if [ -f "$ours" ] && [ "$REPLACE" = 0 ] \
        && jq -n --slurpfile t "$theirs" --slurpfile u "$ours" '$u[0] * ($t[0] * $u[0])' 2>/dev/null | tr -d '\r' > "$merged" \
        && [ -s "$merged" ]; then
        N_TOTAL=$((N_TOTAL + 1))
        if ! jq -en --slurpfile m "$merged" --slurpfile u "$ours" '$m[0] == $u[0]' >/dev/null 2>&1; then
            may_write "$ours" ".vscode/settings.json" || return 0
            N_DIFFERS=$((N_DIFFERS + 1))
            [ "$CHECK" = 1 ] || write_file "$merged" "$ours" ".vscode/settings.json"
        fi
        return 0
    fi
    sync_file "$theirs" "$ours"
}

# --- the targets ------------------------------------------------------------
sync_component() { # NAME SRC CLAUDE_DIR
    local dc="$2/.devcontainer" here="$ROOT/.devcontainer" claude="$2/.devcontainer/images/.claude"
    begin "$1"
    case "$1" in
        hooks) out_of_project "$3/scripts" ;;
        docs|templates) out_of_project "$3/$1" ;;
        settings) out_of_project "$3/settings.json" ;;
        lifecycle) out_of_project "$here/hooks/lifecycle" ;;
        image-hooks) out_of_project "$here/images/hooks/shared" || out_of_project "$here/images/hooks/lifecycle" ;;
        shared-utils) out_of_project "$here/hooks/shared/utils.sh" ;;
        p10k) out_of_project "$here/images/.p10k.zsh" ;;
        mcp-template) out_of_project "$here/images/mcp.json.tpl" ;;
        mcp-fragments) out_of_project "$here/images/mcp-fragments" ;;
        features) out_of_project "$here/features" ;;
        dockerfile) out_of_project "$here/Dockerfile" ;;
        devcontainer) out_of_project "$here/devcontainer.json" ;;
        compose) out_of_project "$here/docker-compose.yml" ;;
        vscode) out_of_project "$ROOT/.vscode/settings.json" ;;
    esac
    if [ -n "$PROBLEM" ]; then finish; return 0; fi
    case "$1" in
        hooks) sync_glob "$claude/scripts" '*.sh' "$3/scripts" ;;
        docs) sync_docs "$claude/docs" "$3/docs" ;;
        templates) sync_tree "$claude/templates" "$3/templates" ;;
        settings) [ ! -f "$claude/settings.json" ] || sync_file "$claude/settings.json" "$3/settings.json" ;;
        lifecycle) sync_glob "$dc/hooks/lifecycle" '*.sh' "$here/hooks/lifecycle" ;;
        image-hooks)
            sync_glob "$dc/images/hooks/shared" '*.sh' "$here/images/hooks/shared"
            sync_glob "$dc/images/hooks/lifecycle" '*.sh' "$here/images/hooks/lifecycle" ;;
        shared-utils) [ ! -f "$dc/hooks/shared/utils.sh" ] || sync_file "$dc/hooks/shared/utils.sh" "$here/hooks/shared/utils.sh" ;;
        p10k) [ ! -f "$dc/images/.p10k.zsh" ] || sync_file "$dc/images/.p10k.zsh" "$here/images/.p10k.zsh" ;;
        mcp-template) [ ! -f "$dc/images/mcp.json.tpl" ] || sync_file "$dc/images/mcp.json.tpl" "$here/images/mcp.json.tpl" ;;
        mcp-fragments) sync_glob "$dc/images/mcp-fragments" '*.json' "$here/images/mcp-fragments" ;;
        features) sync_tree "$dc/features" "$here/features" ;;
        dockerfile) [ ! -f "$dc/Dockerfile" ] || sync_file "$dc/Dockerfile" "$here/Dockerfile" ;;
        devcontainer) sync_devcontainer_json "$2" ;;
        compose) sync_compose "$2" ;;
        vscode) sync_vscode "$2" ;;
    esac
    finish
}

# Copies left by an older template sit beside their plugin twins, among files
# the user may have written: they are named, never removed.
list_legacy() {
    local dir
    for dir in "$1/commands" "$1/agents"; do
        if [ -d "$dir" ] && [ -n "$(ls -A "$dir" 2>/dev/null)" ]; then
            echo "  ⚠ $dir holds $(find "$dir" -type f | wc -l | tr -d ' ') file(s); the plugins ship the same names. Review them."
        fi
    done
}

sync_target() { # LABEL BASE CLAUDE_DIR STATE_DIR COMPONENTS
    local name
    open_target "$1" "$2" "$4/.template-files"
    for name in $5; do
        if wants "$name"; then sync_component "$name" "$DC_DIR" "$3"; fi
    done
    name="$DC_DIR/.devcontainer/images/.claude/docs/reindex.py"
    if [ "$CHECK" = 0 ] && wants docs && [ -d "$3/docs" ]; then
        if [ "$1" = home ]; then
            rebuild_docs_index "$3/docs" "$3/docs" "$name"
        elif awk -F '\t' -v l="$1" '$1 == l && $2 == "docs" && $5 > 0 { f = 1 } END { exit !f }' "$REPORT"; then
            rebuild_docs_index "$3/docs" "${3#"$2"/}/docs" "$name"
        fi
    fi
    if [ -n "$BACKUP" ]; then echo "  replaced files were copied first to $BACKUP"; fi
    list_legacy "$3"
    close_target "$4/.template-version" "$(commit_of "$DC_DIR")"
}

# A protected path is the project's: never overwritten, and reported when the
# project has none.
is_protected() {
    case "/$1/" in */inventory/*|*/docs/*) return 0 ;; esac
    case "${1##*/}" in terragrunt.hcl|CLAUDE.md|AGENTS.md|README.md|Makefile|.env*) return 0 ;; esac
    return 1
}

sync_infra() {
    local name file rel shipped=0 missing=""
    for name in $INFRA_COMPONENTS; do
        if [ -d "$INFRA_DIR/$name" ]; then shipped=1; fi
    done
    if [ "$shipped" = 0 ]; then
        echo "  infrastructure-template ships no component, nothing to sync"
        return 0
    fi
    open_target infrastructure "$ROOT" "$ROOT/.infra-template-files"
    for name in $INFRA_COMPONENTS; do
        wants "$name" || continue
        begin "$name"
        if out_of_project "$ROOT/$name"; then finish; continue; fi
        while IFS= read -r -d '' file; do
            rel="${file#"$INFRA_DIR"/}"
            if is_protected "$rel"; then
                [ -e "$ROOT/$rel" ] || [ -L "$ROOT/$rel" ] || missing="$missing${missing:+, }$rel"
                continue
            fi
            sync_file "$file" "$ROOT/$rel"
        done < <(find "$INFRA_DIR/$name" -type f -print0 2>/dev/null)
        finish
    done
    if [ -n "$BACKUP" ]; then echo "  replaced files were copied first to $BACKUP"; fi
    if [ -n "$missing" ]; then echo "  protected, absent here, not created: $missing"; fi
    close_target "$ROOT/.infra-template-version" "$(commit_of "$INFRA_DIR")"
}

# Skills, agents and hooks come from the marketplace. A refresh that fails makes
# the run incomplete; the version files stamp the template, not the plugins.
refresh_plugins() {
    local list ids id failed="" count=0
    if ! command -v claude >/dev/null 2>&1; then
        echo "  ⚠ plugins: claude CLI absent, not refreshed"
        return 0
    fi
    if ! list="$(claude plugin list --json 2>/dev/null </dev/null)" || [ -z "$list" ] \
       || ! ids="$(printf '%s' "$list" | jq -r \
            '.[] | select(.enabled == true and (.id | endswith("@kodflow"))) | .id' 2>/dev/null | tr -d '\r')"; then
        echo "  ⚠ plugins: \`claude plugin list --json\` could not be read, nothing refreshed"
        [ "$CHECK" = 1 ] || FAILED="$FAILED${FAILED:+, }plugins (the list could not be read)"
        return 0
    fi
    if [ -z "$ids" ]; then
        echo "  ⚠ plugins: none enabled from the kodflow marketplace. To install one:"
        echo "     claude plugin marketplace add https://github.com/kodflow/claude-marketplace.git"
        echo "     claude plugin install kodflow-workflow@kodflow"
        return 0
    fi
    ids="$(printf '%s\n' "$ids" | sort -u)"
    if [ "$CHECK" = 1 ]; then
        echo "  plugins: $(printf '%s\n' "$ids" | wc -l | tr -d ' ') enabled, not compared; an update refreshes them"
        return 0
    fi
    claude plugin marketplace update kodflow >/dev/null 2>&1 </dev/null || failed=" marketplace"
    while IFS= read -r id; do
        if claude plugin update "$id" >/dev/null 2>&1 </dev/null; then
            count=$((count + 1))
        else
            failed="$failed $id"
        fi
    done < <(printf '%s\n' "$ids")
    if [ -z "$failed" ]; then
        echo "  ✓ plugins ($count refreshed)"
    else
        echo "  ✗ plugins: refresh failed for:$failed (offline?). Run: claude plugin update <name>@kodflow"
        FAILED="$FAILED${FAILED:+, }plugins:$failed"
    fi
}

# --- the published features -------------------------------------------------
# scan_features TEMPLATE_DIR -> $WORK/scan, one line per feature (a pinned digest starts with @)
scan_features() {
    local rc
    bash "$SHARED/update-feature-scan.sh" --mode "$REPO_MODE" --template-root "$1" > "$WORK/scan"
    rc=$?
    if [ "$rc" != 0 ]; then echo "  ⚠ features: the scan stopped (exit $rc)"; fi
    return "$rc"
}

report_features() {
    local ref pinned published template state fresh=0 unknown=0
    echo "Published features ($REPO_MODE)"
    scan_features "$1" || return 0
    while IFS='|' read -r ref pinned published template state; do
        case "$state" in
            fresh) fresh=$((fresh + 1)) ;;
            unknown) unknown=$((unknown + 1)) ;;
            missing) case "$pinned" in @*) ;; *) pinned=":$pinned" ;; esac; echo "  ⚠ $ref$pinned is not in the template" ;;
            stale)
                if [ "$REPO_MODE" = template ]; then
                    echo "  ⚠ $ref changed since version $template: bump it (--fix-features)"
                else
                    echo "  ⚠ $ref: published $published, template $template. A rebuild does not bring it before it is published"
                fi ;;
        esac
    done < "$WORK/scan"
    echo "  $fresh fresh, $unknown unknown (registry not reached, history not readable, or no version)"
}

fix_features() {
    if [ "$REPO_MODE" = template ]; then
        scan_features "$ROOT" || return 1
        awk -F '|' '$5 == "stale" { n = $1; sub(/.*\//, "", n); print n }' "$WORK/scan" | sort -u > "$WORK/names"
        awk -F '|' '$5 == "unknown" { n = $1; sub(/.*\//, "", n); printf "%s%s", (c++ ? ", " : "  ⚠ not judged (shallow clone, no history, or registry not reached): "), n }
            END { if (c) print "" }' "$WORK/scan"
        if [ ! -s "$WORK/names" ]; then echo "  no feature to bump"; return 0; fi
        echo "  bumped and staged (feature|old|new|kind):"
        bash "$SHARED/update-feature-bump.sh" < "$WORK/names"
    else
        scan_features "$1" || return 1
        awk -F '|' '$2 != "" { print $1 ($2 ~ /^@/ ? "" : ":") $2 }' "$WORK/scan" | sort -u > "$WORK/names"
        if [ ! -s "$WORK/names" ]; then echo "  no kodflow feature in this project"; return 0; fi
        bash "$SHARED/update-feature-refresh.sh" < "$WORK/names"
    fi
}

# --- retired items ----------------------------------------------------------
list_retired() {
    local mcp="$HOME/.claude/mcp.json" server q out=""
    if [ -f "$mcp" ] && command -v jq >/dev/null 2>&1; then
        q="$(printf '%q' "$mcp")"
        for server in codacy taskmaster; do
            if jq -e ".mcpServers.$server" "$mcp" >/dev/null 2>&1; then
                out="$out  - MCP server $server in $mcp. To remove it:
      cp -p $q $q.before-$server && jq 'del(.mcpServers.$server)' $q.before-$server > $q
"
            fi
        done
    fi
    if [ -d .taskmaster ]; then
        out="$out  - $ROOT/.taskmaster (may hold task data). To remove it:
      rm -r $(printf '%q' "$ROOT/.taskmaster")
"
    fi
    if [ -n "$out" ]; then
        echo "Retired items, for you to review (nothing was removed):"
        printf '%s' "$out"
    fi
}

# --- run --------------------------------------------------------------------
HAS_DC=0
if [ -d "$ROOT/.devcontainer" ]; then HAS_DC=1; fi
NEED_DC=0 NEED_INFRA=0
if [ "$DO_PROJECT" = 1 ] && [ "$REPO_MODE" = downstream ]; then
    for name in $PROJECT_COMPONENTS; do if [ "$HAS_DC" = 1 ] && wants "$name"; then NEED_DC=1; fi; done
    for name in $INFRA_COMPONENTS; do if [ "$PROFILE" = infrastructure ] && wants "$name"; then NEED_INFRA=1; fi; done
fi
if [ "$DO_HOME" = 1 ]; then
    for name in $HOME_COMPONENTS; do if wants "$name"; then NEED_DC=1; fi; done
fi
if [ "$FIX" = 1 ]; then
    NEED_INFRA=0 NEED_DC=0
    if [ "$REPO_MODE" = downstream ]; then
        [ "$HAS_DC" = 1 ] || die "no .devcontainer in $ROOT"
        NEED_DC=1
    fi
fi

DC_DIR="" INFRA_DIR=""
if [ "$NEED_DC" = 1 ]; then
    if [ -n "$SOURCE" ]; then
        DC_DIR="$SOURCE"
    else
        DC_DIR="$(download "$DC_REPO")" || { DC_DIR=""; FAILED="download of $DC_REPO"; }
    fi
    if [ -n "$DC_DIR" ] && [ ! -d "$DC_DIR/.devcontainer" ]; then
        echo "  ✗ devcontainer-template holds no .devcontainer/" >&2
        DC_DIR=""
        FAILED="content of $DC_REPO"
    fi
fi

if [ "$FIX" = 1 ]; then
    [ -z "$FAILED" ] || die "stopped: $FAILED"
    echo "Features ($REPO_MODE)"
    fix_features "$DC_DIR" || die "the features were not repaired"
    exit 0
fi

if [ "$NEED_INFRA" = 1 ]; then
    if [ -n "$INFRA_SOURCE" ]; then
        INFRA_DIR="$INFRA_SOURCE"
    elif [ -z "$SOURCE" ]; then
        INFRA_DIR="$(download "$INFRA_REPO")" || { INFRA_DIR=""; FAILED="$FAILED${FAILED:+, }download of $INFRA_REPO"; }
    fi
fi

if wants plugins; then
    echo "Plugins"
    refresh_plugins
fi

DONE=""
if [ "$DO_PROJECT" = 1 ]; then
    echo "Project $ROOT"
    if [ "$REPO_MODE" = template ]; then
        echo "  this repository is the template: its files come from git, nothing to compare"
    else
        if [ "$HAS_DC" = 0 ]; then
            echo "  no .devcontainer here: no devcontainer to update"
        elif [ -n "$DC_DIR" ]; then
            sync_target project "$ROOT" "$ROOT/.devcontainer/images/.claude" "$ROOT/.devcontainer" "$PROJECT_COMPONENTS"
            if [ "$COMPARED" -gt 0 ]; then DONE="$DONE${DONE:+, }project"; fi
        fi
        if [ "$PROFILE" = infrastructure ]; then
            if [ -n "$INFRA_DIR" ]; then
                COMPARED=0
                sync_infra
                if [ "$COMPARED" -gt 0 ]; then DONE="$DONE${DONE:+, }infrastructure"; fi
            elif [ "$NEED_INFRA" = 1 ] && [ -n "$SOURCE" ]; then
                echo "  infrastructure not compared: --source without --infra-source"
            fi
        elif [ -n "$SELECTED" ]; then
            for name in $INFRA_COMPONENTS; do
                if in_list "$name" "$SELECTED"; then echo "  - $name: no modules/, stacks/ or ansible/ here, not an infrastructure project"; fi
            done
        fi
    fi
fi

if [ "$DO_HOME" = 1 ]; then
    echo "Home $HOME/.claude"
    if [ -n "$DC_DIR" ]; then
        [ "$CHECK" = 1 ] || mkdir -p "$HOME/.claude" || die "cannot create $HOME/.claude"
        sync_target home "$HOME/.claude" "$HOME/.claude" "$HOME/.claude" "$HOME_COMPONENTS"
        if [ "$COMPARED" -gt 0 ]; then DONE="$DONE${DONE:+, }home"; fi
    fi
elif [ "$CHECK" = 0 ] && ! in_container; then
    echo "Home $HOME/.claude: not updated (--target home)"
fi

if [ "$DO_PROJECT" = 1 ] && wants features && [ "$HAS_DC" = 1 ]; then
    if [ "$REPO_MODE" = template ]; then
        report_features "$ROOT"
    elif [ -n "$DC_DIR" ] && [ -f .devcontainer/devcontainer.json ]; then
        report_features "$DC_DIR"
    fi
fi

list_retired

if [ "$JSON" = 1 ]; then
    jq -R -s --arg failed "$FAILED" --argjson check "$CHECK" --arg commit "$(commit_of "$DC_DIR")" \
        '{check: ($check == 1), commit: $commit, failed: $failed, components: [split("\n")[] | select(. != "") | split("\t")
          | {target: .[0], name: .[1], state: .[2], files: (.[3] | tonumber), written: (.[4] | tonumber),
             failed: (.[5] | tonumber), kept: (.[6] | tonumber)}]}' "$REPORT" >&3
fi

echo ""
if [ -n "$FAILED" ]; then
    if [ "$CHECK" = 1 ]; then echo "✗ Check incomplete: $FAILED"; else echo "✗ Update incomplete: $FAILED"; fi
    exit 1
fi
if [ "$CHECK" = 1 ]; then
    if [ "$DIFFERING" = 0 ]; then
        if [ -n "$DONE" ]; then echo "Up to date: $DONE"; else echo "Nothing compared"; fi
        exit 0
    fi
    echo "$DIFFERING component(s) differ; nothing was written"
    exit 10
fi
if [ -n "$DONE" ]; then
    echo "✓ Update complete: $DONE"
    if [ "$KEPT_TOTAL" -gt 0 ]; then echo "  $KEPT_TOTAL file(s) changed here were kept"; fi
elif wants plugins; then
    echo "Plugins only: no file was updated"
else
    echo "Nothing was updated"
fi
