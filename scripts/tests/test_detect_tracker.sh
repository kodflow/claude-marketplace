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
    local r="$tmp/r.$$.$RANDOM"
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

# The three copies are byte for byte the same.
check "mirrors identical" "1" "$(cd "$ROOT/plugins" && cksum ./*/skills/_shared/scripts/detect-tracker.sh | awk '{print $1$2}' | sort -u | wc -l | tr -d ' ')"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
