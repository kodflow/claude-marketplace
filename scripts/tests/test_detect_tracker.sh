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
    for case in "user and password|https://user:s3cr3t@example.com/a/b.git|1|https://example.com/a/b.git" \
                "token alone|https://s3cr3t@example.com/a/b.git|1|https://example.com/a/b.git" \
                "password with an at sign|https://user:pa@s3cr3t@example.com/a/b.git|1|https://example.com/a/b.git" \
                "ssh url with a password|ssh://git:s3cr3t@example.com/a/b.git|1|ssh://example.com/a/b.git" \
                "ftp url with a password|ftp://u:s3cr3t@example.com/a.git|1|ftp://example.com/a.git" \
                "ssh url with a port|ssh://git@example.com:22/a/b.git|0|ssh://example.com:22/a/b.git" \
                "ssh url|ssh://git@example.com/a/b.git|0|ssh://example.com/a/b.git" \
                "scp form|git@example.com:a/b.git|0|git@example.com:a/b.git" \
                "plain https|https://example.com/a/b.git|0|https://example.com/a/b.git"; do
        IFS='|' read -r name url flag remote <<EOF2
$case
EOF2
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
