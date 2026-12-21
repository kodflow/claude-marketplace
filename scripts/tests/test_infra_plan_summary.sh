#!/bin/bash
# test_infra_plan_summary.sh - /infra plan-summary.sh prints addresses, actions
# and attribute names, never a value, and exits by the worst change.
# A fake `terraform` prints a canned `show -json` document: no real tool, no
# network, nothing written outside a temporary directory.

set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/plugins/kodflow-devops/skills/infra/scripts/plan-summary.sh"
BOX="$(mktemp -d "${TMPDIR:-/tmp}/infra-plan-summary.XXXXXX")"
trap 'rm -rf -- "$BOX"' EXIT INT TERM
pass=0; fail=0

check() { # name expected actual
    if [ "$2" = "$3" ]; then pass=$((pass + 1)); else
        fail=$((fail + 1)); printf 'FAIL %s\n  expected: %s\n  actual:   %s\n' "$1" "$2" "$3"; fi
}

mkdir -p "$BOX/bin"
cat > "$BOX/bin/terraform" <<'EOS'
#!/bin/sh
[ "$1" = show ] || exit 2
[ -n "${FAKE_FAIL:-}" ] && exit 1
cat "$FAKE_PLAN_JSON"
EOS
chmod +x "$BOX/bin/terraform"
touch "$BOX/tfplan"
export FAKE_PLAN_JSON="$BOX/plan.json"

run() { # args -> output in $out, status in $rc
    out=$(PATH="$BOX/bin:$PATH" bash "$SCRIPT" "$@" 2>&1); rc=$?
}

printf '{"resource_changes":[{"address":"a.b","change":{"actions":["no-op"]}},{"address":"data.x.y","change":{"actions":["read"]}}]}' > "$BOX/plan.json"
run "$BOX/tfplan"
check "no change: exit 0" "0" "$rc"
check "no change: totals only" "total: 0 (create 0, update 0, replace 0, delete 0, other 0)" "$out"

printf '%s' '{"resource_changes":[
 {"address":"aws_s3_bucket.logs","change":{"actions":["create"],"after":{"secret":"hunter2"}}},
 {"address":"aws_instance.web","change":{"actions":["update"],"before":{"password":"before-value"},"after":{"password":"after-value"}}}]}' > "$BOX/plan.json"
run "$BOX/tfplan"
check "create and update: exit 2" "2" "$rc"
case "$out" in *hunter2* | *before-value* | *after-value*) check "no attribute value printed" "none" "leaked" ;; *) check "no attribute value printed" "none" "none" ;; esac
check "one line per resource" "create aws_s3_bucket.logs
update aws_instance.web
total: 2 (create 1, update 1, replace 0, delete 0, other 0)" "$out"

printf '%s' '{"resource_changes":[
 {"address":"aws_db_instance.main","change":{"actions":["delete","create"],"replace_paths":[["engine"],["tags","env"]]},"action_reason":"replace_because_cannot_update"},
 {"address":"aws_s3_bucket.new","previous_address":"aws_s3_bucket.old","change":{"actions":["update"]}}]}' > "$BOX/plan.json"
run "$BOX/tfplan"
check "replace: exit 3" "3" "$rc"
check "replace shows attribute names, reason and rename" "replace aws_db_instance.main | forced by: engine,tags.env | reason: replace_because_cannot_update
update aws_s3_bucket.new | moved from: aws_s3_bucket.old
total: 2 (create 0, update 1, replace 1, delete 0, other 0)" "$out"

printf '{"resource_changes":[{"address":"aws_key.k","change":{"actions":["delete"]}}]}' > "$BOX/plan.json"
run "$BOX/tfplan"
check "delete: exit 3" "3" "$rc"

FAKE_FAIL=1 run "$BOX/tfplan"
check "a failing show is an error, not 'no change'" "1" "$rc"
run "$BOX/missing"
check "a missing plan file is an error" "1" "$rc"
run
check "no argument is an error" "1" "$rc"

printf '%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
