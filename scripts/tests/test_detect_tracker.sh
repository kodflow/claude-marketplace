#!/bin/bash
# ============================================================================
# test_detect_tracker.sh - the shared tracker detector never prints a token
# ============================================================================
# detect-tracker.sh is mirrored in three plugins; every copy is exercised. The
# remote is printed without its user part and a credential is reported whether
# it is user:password or a token alone.
# ============================================================================

set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
pass=0; fail=0

check() { # name expected actual
    if [ "$2" = "$3" ]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        printf 'FAIL %s\n  expected: %s\n  actual:   %s\n' "$1" "$2" "$3"
    fi
}

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
key() { printf '%s\n' "$2" | sed -n "s/^$1=//p"; }

run() { # script url
    local r
    r="$(mktemp -d "$tmp/r.XXXXXX")" || return 1
    git init -q "$r" && git -C "$r" remote add origin "$2"
    (cd "$r" && HOME="$tmp" bash "$1")
}

for plugin in kodflow-workflow kodflow-review kodflow-devops; do
    script="$ROOT/plugins/$plugin/skills/_shared/scripts/detect-tracker.sh"
    # The user part has its own column: the secret scanner reads this file, and
    # a whole URL would look like a leaked credential.
    for case in "user and password|user:s3cr3t|https://USER@example.com/a/b.git|1|https://example.com/a/b.git" \
                "token alone|s3cr3t|https://USER@example.com/a/b.git|1|https://example.com/a/b.git" \
                "password with an at sign|user:pa@s3cr3t|https://USER@example.com/a/b.git|1|https://example.com/a/b.git" \
                "ssh url with a password|git:s3cr3t|ssh://USER@example.com/a/b.git|1|ssh://example.com/a/b.git" \
                "ftp url with a password|u:s3cr3t|ftp://USER@example.com/a.git|1|ftp://example.com/a.git" \
                "ssh url with a port|git|ssh://USER@example.com:22/a/b.git|0|ssh://example.com:22/a/b.git" \
                "ssh url|git|ssh://USER@example.com/a/b.git|0|ssh://example.com/a/b.git" \
                "scp form|git|USER@example.com:a/b.git|0|git@example.com:a/b.git" \
                "plain https||https://example.com/a/b.git|0|https://example.com/a/b.git"; do
        IFS='|' read -r name user url flag remote <<EOF2
$case
EOF2
        url="${url/USER@/$user@}"
        out="$(run "$script" "$url")"
        check "$plugin: $name: flag" "$flag" "$(key REMOTE_HAS_CREDENTIAL "$out")"
        check "$plugin: $name: remote" "$remote" "$(key REMOTE "$out")"
        case "$out" in *s3cr3t*) check "$plugin: $name: secret not printed" clean leaked ;; *) pass=$((pass + 1)) ;; esac
    done
done

# HOST and PROJECT_PATH, whatever holds an "@", a "?" or a "#".
for plugin in kodflow-workflow kodflow-review kodflow-devops; do
    script="$ROOT/plugins/$plugin/skills/_shared/scripts/detect-tracker.sh"
    for case in "scp, at sign in the path|git|USER@example.com:archive@2026/project.git|example.com|archive@2026/project|git@example.com:archive@2026/project.git" \
                "scp, number first in the path|git|USER@example.com:2026/project.git|example.com|2026/project|git@example.com:2026/project.git" \
                "scp, no login||example.com:a/b@c/d.git|example.com|a/b@c/d|example.com:a/b@c/d.git" \
                "https, at sign in the path|u:s3cr3t|https://USER@example.com/archive@2026/project.git|example.com|archive@2026/project|https://example.com/archive@2026/project.git" \
                "https, no login, at sign in the path||https://example.com/archive@2026/project.git|example.com|archive@2026/project|https://example.com/archive@2026/project.git" \
                "password with an at sign|u:pa@s3cr3t|https://USER@example.com/a/b.git|example.com|a/b|https://example.com/a/b.git" \
                "password with ? and #|u:s3cr3t?s3cr3t#s3cr3t|https://USER@example.com/a/b.git|example.com|a/b|https://example.com/a/b.git" \
                "ssh url with a port|git|ssh://USER@example.com:22/a/b/c.git|example.com|a/b/c|ssh://example.com:22/a/b/c.git" \
                "subgroups|git|USER@example.com:a/b/c/d.git|example.com|a/b/c/d|git@example.com:a/b/c/d.git" \
                "local path||/srv/x@y:z/p.git||/srv/x@y:z/p|/srv/x@y:z/p.git"; do
        IFS='|' read -r name user url host path remote <<EOF2
$case
EOF2
        url="${url/USER@/$user@}"
        out="$(run "$script" "$url")"
        check "$plugin: $name: host" "$host" "$(key HOST "$out")"
        check "$plugin: $name: path" "$path" "$(key PROJECT_PATH "$out")"
        check "$plugin: $name: remote kept" "$remote" "$(key REMOTE "$out")"
        case "$out" in *s3cr3t*) check "$plugin: $name: secret not printed" clean leaked ;; *) pass=$((pass + 1)) ;; esac
    done
done

# The three copies are byte for byte the same.
check "mirrors identical" "1" "$(cd "$ROOT/plugins" && cksum ./*/skills/_shared/scripts/detect-tracker.sh | awk '{print $1$2}' | sort -u | wc -l | tr -d ' ')"

# tracker-state.sh: the detector's lines, then one LEDGER line per ledger file,
# and exit 0 in a repository, with or without remote, and outside any.
for plugin in kodflow-workflow kodflow-review kodflow-devops; do
    script="$ROOT/plugins/$plugin/skills/_shared/scripts/tracker-state.sh"
    r="$tmp/state.$plugin"
    git init -q "$r" && mkdir -p "$r/.claude/issues"
    printf -- '---\nslug: a\ntitle: Device flow\nbranch: feature/a\n---\n\n## Exchange log\n' > "$r/.claude/issues/a.md"
    printf 'no heading\n' > "$r/.claude/issues/b.md"
    out="$(cd "$r" && HOME="$tmp" bash "$script"; echo "rc=$?")"
    check "$plugin: state: exit code" "rc=0" "$(printf '%s\n' "$out" | tail -1)"
    check "$plugin: state: detector lines" "1" "$(printf '%s\n' "$out" | grep -c '^LEDGER_COUNT=2$')"
    check "$plugin: state: ledger names branch and title" "1" "$(printf '%s\n' "$out" | grep -c '^LEDGER .*/a\.md | feature/a | Device flow$')"
    check "$plugin: state: ledger without front matter" "1" "$(printf '%s\n' "$out" | grep -c '^LEDGER .*/b\.md |  | $')"
    for n in $(seq 1 25); do : > "$r/.claude/issues/n$n.md"; done
    out="$(cd "$r" && HOME="$tmp" bash "$script")"
    check "$plugin: state: twenty ledgers at most" "20" "$(printf '%s\n' "$out" | grep -c '^LEDGER ')"
    # Ledgers a subagent committed on the subject's branch, not in the checkout.
    b="$tmp/branch.$plugin"
    g() { git -C "$b" -c user.name=t -c user.email=t@example.com "$@"; }
    git init -q "$b" && g commit -q --allow-empty -m base && g branch -q -M main
    g checkout -q -b feature/csv-export && mkdir -p "$b/.claude/issues"
    printf -- '---\ntitle: CSV export\nbranch: feature/csv-export  # the subject\n---\n' > "$b/.claude/issues/csv-export.md"
    g add -A && g commit -q -m ledger && g branch -q fix/on-top && g branch -q other/x && g checkout -q main
    out="$(cd "$b" && HOME="$tmp" bash "$script"; echo "rc=$?")"
    check "$plugin: state: a ledger on a branch, once" "1" "$(printf '%s\n' "$out" | grep -c '^LEDGER feature/csv-export:\.claude/issues/csv-export\.md | feature/csv-export | CSV export$')"
    check "$plugin: state: no other ledger, exit 0" "1 rc=0" "$(printf '%s\n' "$out" | grep -c '^LEDGER ') $(printf '%s\n' "$out" | tail -1)"
    g checkout -q feature/csv-export
    out="$(cd "$b" && HOME="$tmp" bash "$script")"
    check "$plugin: state: a ledger of the checkout is not repeated" "1" "$(printf '%s\n' "$out" | grep -c '^LEDGER .*csv-export\.md |')"
    # A later section on the subject's branch only, an older copy in the checkout
    # and on a branch cut before it, which moved last.
    printf '\n### later\n' >> "$b/.claude/issues/csv-export.md"; g commit -qam later
    g checkout -q fix/on-top && g commit -q --allow-empty --date=2030-01-01T00:00:00Z -m newest
    out="$(cd "$b" && HOME="$tmp" bash "$script")"
    check "$plugin: state: both copies when they differ" "2" "$(printf '%s\n' "$out" | grep -c '^LEDGER .*csv-export\.md | feature/csv-export | CSV export$')"
    check "$plugin: state: the second is that of the subject's branch" "1" "$(printf '%s\n' "$out" | grep -c '^LEDGER feature/csv-export:')"
    # The subject's branch is gone: the ref that still holds the file, never named as the subject's.
    g checkout -q main && g branch -q -D feature/csv-export
    out="$(cd "$b" && HOME="$tmp" bash "$script")"
    check "$plugin: state: an inheriting branch is only where it was read" "LEDGER fix/on-top:.claude/issues/csv-export.md | feature/csv-export | CSV export" "$(printf '%s\n' "$out" | grep '^LEDGER ')"
    # A clone that has the subject's branch from origin only, and a local one cut before the later section.
    c="$tmp/clone.$plugin"
    g checkout -q -b feature/far && mkdir -p "$b/.claude/issues"
    printf -- '---\ntitle: Far\nbranch: feature/far\n---\n' > "$b/.claude/issues/far.md"
    g add -A && g commit -q -m far && g branch -q fix/cut && printf '\n### later\n' >> "$b/.claude/issues/far.md" && g commit -qam later && g checkout -q main
    git clone -q "$b" "$c" && git -C "$c" branch -q --no-track fix/cut origin/fix/cut && git -C "$c" remote set-url origin "$tmp/gone.git"
    out="$(cd "$c" && HOME="$tmp" bash "$script")"
    check "$plugin: state: a ledger only origin's branch holds, once, from that branch" "LEDGER origin/feature/far:.claude/issues/far.md | feature/far | Far" "$(printf '%s\n' "$out" | grep '^LEDGER .*far\.md')"
    check "$plugin: state: and it can be read there" "1" "$(git -C "$c" show origin/feature/far:.claude/issues/far.md | grep -c '^### later$')"
    # --branch: the ledger of one branch, under a ref git resolves, from any folder; what the branch inherited is not its own.
    mkdir -p "$c/sub"
    ask() { (cd "$c/sub" && HOME="$tmp" bash "$script" --branch "$1"; echo "rc=$?"); }
    check "$plugin: state: --branch, on origin only" "LEDGER origin/feature/far:.claude/issues/far.md | feature/far | Far
rc=0" "$(ask feature/far)"
    check "$plugin: state: --branch, an inherited ledger is not its own" "rc=0" "$(ask fix/cut)"
    check "$plugin: state: --branch, an unknown branch" "rc=0" "$(ask feature/none)"
    git -C "$c" branch -q --no-track feature/far origin/feature/far
    check "$plugin: state: --branch, the local branch goes first" "LEDGER feature/far:.claude/issues/far.md | feature/far | Far
rc=0" "$(ask feature/far)"
    check "$plugin: state: the local branch goes first" "1" "$(cd "$c" && HOME="$tmp" bash "$script" | grep -c '^LEDGER feature/far:.*far\.md |')"
    g branch -q -D feature/far fix/cut
    # The limits are for display: --all lists every ledger, of the checkout and of the branches.
    check "$plugin: state: --all, every ledger of the checkout" "27" "$(cd "$r" && HOME="$tmp" bash "$script" --all | grep -c '^LEDGER ')"
    for n in $(seq 1 55); do
        blob="$(printf -- '---\ntitle: Subject %s\nbranch: fix/s%s\n---\n' "$n" "$n" | g hash-object -w --stdin)"
        tree="$(printf '100644 blob %s\ts%s.md\n' "$blob" "$n" | g mktree)"
        tree="$(printf '040000 tree %s\tissues\n' "$tree" | g mktree)"
        tree="$(printf '040000 tree %s\t.claude\n' "$tree" | g mktree)"
        g update-ref "refs/heads/fix/s$n" "$(g commit-tree -m "s$n" "$tree")"
    done
    check "$plugin: state: twenty ledgers of branches at most" "20" "$(cd "$b" && HOME="$tmp" bash "$script" | grep -c '^LEDGER ')"
    out="$(cd "$b" && HOME="$tmp" bash "$script" --all; echo "rc=$?")"
    check "$plugin: state: --all, every branch" "56 rc=0" "$(printf '%s\n' "$out" | grep -c '^LEDGER ') $(printf '%s\n' "$out" | tail -1)"
    out="$(cd "$tmp" && HOME="$tmp" bash "$script"; echo "rc=$?")"
    check "$plugin: state: outside a repository" "rc=0" "$(printf '%s\n' "$out" | tail -1)"
done
# The branch commands of tracker.md section 4: an origin that cannot be reached
# must stop them before a branch is cut from the old origin/HEAD.
br="$tmp/br"; up="$tmp/up.git"
git init -q "$br" && git -C "$br" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m base
git -C "$br" branch -q -M main && git init -q --bare "$up" && git -C "$up" symbolic-ref HEAD refs/heads/main
git -C "$br" remote add origin "$up" && git -C "$br" push -q origin main
awk '/^```bash$/ { f = 1; b = ""; next } f && /^```$/ { f = 0; if (b ~ /git branch --no-track/) printf "%s", b; next } f { b = b $0 "\n" }' \
    "$ROOT/plugins/kodflow-workflow/skills/_shared/tracker.md" | sed -e 's/<kind>/feature/' -e 's/<iid>/12/' -e 's/<slug>/new/' > "$tmp/br.sh"
(cd "$br" && bash "$tmp/br.sh" >/dev/null 2>&1)
check "branch commands: exit code" "0" "$?"
check "branch commands: the branch is cut" "feature/12-new" "$(git -C "$br" branch --list --format='%(refname:short)' 'feature/*')"
git -C "$br" branch -q -D feature/12-new && git -C "$br" remote set-url origin "$tmp/gone.git"
(cd "$br" && bash "$tmp/br.sh" >/dev/null 2>&1)
check "branch commands: an unreachable origin fails" "yes" "$([ "$?" -ne 0 ] && echo yes)"
check "branch commands: and cuts nothing" "" "$(git -C "$br" branch --list 'feature/*')"

check "state mirrors identical" "1" "$(cd "$ROOT/plugins" && cksum ./*/skills/_shared/scripts/tracker-state.sh | awk '{print $1$2}' | sort -u | wc -l | tr -d ' ')"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
