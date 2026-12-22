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
check "no change: totals only" "total: 0 (create 0, update 0, replace 0, delete 0, import 0, move 0, output 0, action 0, other 0)" "$out"

printf '%s' '{"resource_changes":[
 {"address":"aws_s3_bucket.logs","change":{"actions":["create"],"after":{"secret":"hunter2"}}},
 {"address":"aws_instance.web","change":{"actions":["update"],"before":{"password":"before-value"},"after":{"password":"after-value"}}}]}' > "$BOX/plan.json"
run "$BOX/tfplan"
check "create and update: exit 2" "2" "$rc"
case "$out" in *hunter2* | *before-value* | *after-value*) check "no attribute value printed" "none" "leaked" ;; *) check "no attribute value printed" "none" "none" ;; esac
check "one line per resource" "create aws_s3_bucket.logs
update aws_instance.web | changes: password
total: 2 (create 1, update 1, replace 0, delete 0, import 0, move 0, output 0, action 0, other 0)" "$out"

printf '%s' '{"resource_changes":[
 {"address":"aws_db_instance.main","change":{"actions":["delete","create"],"replace_paths":[["engine"],["tags","env"]]},"action_reason":"replace_because_cannot_update"},
 {"address":"aws_s3_bucket.new","previous_address":"aws_s3_bucket.old","change":{"actions":["update"]}}]}' > "$BOX/plan.json"
run "$BOX/tfplan"
check "replace: exit 3" "3" "$rc"
check "replace shows attribute names, reason and rename" "replace aws_db_instance.main | forced by: engine,tags.env | reason: replace_because_cannot_update
update aws_s3_bucket.new | moved from: aws_s3_bucket.old
total: 2 (create 0, update 1, replace 1, delete 0, import 0, move 0, output 0, action 0, other 0)" "$out"

printf '%s' '{"planned_values":{},"action_invocations":[
 {"address":"action.aws_lambda_invoke.x","type":"aws_lambda_invoke","config_values":{"payload":"hunter2"},"invoke_action_trigger":{}},
 {"address":"action.aws_lambda_invoke.y","config_values":{"payload":"hunter2"},"lifecycle_action_trigger":{"triggering_resource_address":"a.b","action_trigger_event":"AfterCreate"}}]}' > "$BOX/plan.json"
run "$BOX/tfplan"
check "only actions to run: exit 2" "2" "$rc"
check "each action is named, without its configuration" "action action.aws_lambda_invoke.x
action action.aws_lambda_invoke.y | triggered by: a.b
total: 2 (create 0, update 0, replace 0, delete 0, import 0, move 0, output 0, action 2, other 0)" "$out"

printf '%s' '{"resource_changes":[
 {"address":"aws_security_group.g","change":{"actions":["update"],"before":{"name":"n","ingress":[{"cidr":"hunter2"}],"arn":"hunter2"},
  "after":{"name":"n","ingress":[{"cidr":"hunter3"}]},"after_unknown":{"arn":true,"ingress":[{}],"tags":{}}}},
 {"address":"aws_x.new","change":{"actions":["create"],"before":null,"after":{"name":"hunter2"},"after_unknown":{"id":true,"rule":[{"id":true}]}}}]}' > "$BOX/plan.json"
run "$BOX/tfplan"
check "changed and unknown attributes are named, no value" "update aws_security_group.g | changes: ingress | unknown: arn
create aws_x.new | unknown: id,rule
total: 2 (create 1, update 1, replace 0, delete 0, import 0, move 0, output 0, action 0, other 0)" "$out"

printf '{"resource_changes":[{"address":"aws_key.k","change":{"actions":["delete"]}}]}' > "$BOX/plan.json"
run "$BOX/tfplan"
check "delete: exit 3" "3" "$rc"

Z='import 0, move 0, output 0, action 0, other 0'
printf '%s' '{"resource_changes":[],"output_changes":{
 "vpc_id":{"actions":["update"],"before":"hunter2","after":"hunter3"},
 "same":{"actions":["no-op"],"before":"hunter2","after":"hunter2"}}}' > "$BOX/plan.json"
run "$BOX/tfplan"
check "only an output changes: exit 2" "2" "$rc"
check "an output: its name and action, no value" "output vpc_id | update
total: 1 (create 0, update 0, replace 0, delete 0, import 0, move 0, output 1, action 0, other 0)" "$out"

printf '%s' '{"resource_changes":[
 {"address":"a.in","change":{"actions":["no-op"],"importing":{"id":"hunter2"}}},
 {"address":"a.new","previous_address":"a.old","change":{"actions":["no-op"]}},
 {"address":"a.both","change":{"actions":["update"],"importing":{"id":"hunter2"}}}]}' > "$BOX/plan.json"
run "$BOX/tfplan"
check "import and rename: exit 2" "2" "$rc"
check "import and rename are named, no import id" "import a.in
move a.new | moved from: a.old
update a.both | also imported
total: 3 (create 0, update 1, replace 0, delete 0, import 1, move 1, output 0, action 0, other 0)" "$out"

for doc in '{"errored":true,"resource_changes":[]}' '{"format_version":"1.0"}' '' '[]' '{} {}' 'hunter2'; do
    printf '%s' "$doc" > "$BOX/plan.json"
    run "$BOX/tfplan"
    check "no usable plan [$doc]: exit 1" "1" "$rc"
    case "$out" in *hunter2* | *total*) check "no usable plan [$doc]: an error only" "error" "$out" ;; esac
done
printf '{"format_version":"1.2","planned_values":{}}' > "$BOX/plan.json"
run "$BOX/tfplan"
check "a plan without any change: exit 0" "0" "$rc"
check "a plan without any change: totals" "total: 0 (create 0, update 0, replace 0, delete 0, $Z)" "$out"

# One Terragrunt unit: the tool is terragrunt, run in the folder of the unit,
# and the relative plan path is made absolute before the folder changes.
cat > "$BOX/bin/terragrunt" <<'EOS'
#!/bin/sh
printf '%s\n' "$PWD" "$@" > "$FAKE_LOG"
cat "$FAKE_PLAN_JSON"
EOS
chmod +x "$BOX/bin/terragrunt"
export FAKE_LOG="$BOX/log"
mkdir -p "$BOX/live/unit"
real="$(cd "$BOX" && pwd)"
out=$(cd "$BOX" && PATH="$BOX/bin:$PATH" bash "$SCRIPT" tfplan --tool terragrunt --dir live/unit 2>&1); rc=$?
check "terragrunt: exit 0" "0" "$rc"
check "terragrunt: command and folder" "$real/live/unit run -- show -json $real/tfplan" "$(tr '\n' ' ' < "$BOX/log" | sed 's/ $//')"
run "$BOX/tfplan" --dir "$BOX/nowhere"
check "a missing --dir is an error" "1" "$rc"

printf '{"resource_changes":[]}' > "$BOX/plan.json"
FAKE_FAIL=1 run "$BOX/tfplan"
check "a failing show is an error, not 'no change'" "1" "$rc"
run "$BOX/missing"
check "a missing plan file is an error" "1" "$rc"
run
check "no argument is an error" "1" "$rc"

printf '%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
