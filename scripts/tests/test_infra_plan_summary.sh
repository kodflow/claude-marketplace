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

printf '%s' '{"resource_changes":[],"output_changes":{"old":{"actions":["delete"],"before":"hunter2"}}}' > "$BOX/plan.json"
run "$BOX/tfplan"
check "an output is deleted: exit 3" "3" "$rc"
check "an output is deleted: no resource is counted" "output old | delete
total: 1 (create 0, update 0, replace 0, delete 0, import 0, move 0, output 1, action 0, other 0)" "$out"

# What already changed outside the configuration, as a refresh-only plan gives it
printf '%s' '{"resource_drift":[
 {"address":"a.edited","change":{"actions":["update"],"before":{"size":"hunter2","n":1},"after":{"size":"hunter3","n":1}}},
 {"address":"a.gone","change":{"actions":["delete"],"before":{"size":"hunter2"},"after":null}},
 {"address":"a.moved","previous_address":"a.old","change":{"actions":["no-op"]}}]}' > "$BOX/plan.json"
run "$BOX/tfplan"
check "drift alone: exit 2" "2" "$rc"
check "drift alone: named, apart from the changes" "drift a.edited | update | changes: size
drift a.gone | delete
drift a.moved | move | moved from: a.old
total: 0 (create 0, update 0, replace 0, delete 0, $Z)
drift: 3 (changed outside the configuration, not in the total)" "$out"

# An attribute that is known in part: its known part is compared
printf '%s' '{"resource_changes":[{"address":"a.b","change":{"actions":["update"],
 "before":{"both":{"cidr":"hunter2","id":"x"},"part":{"cidr":"same","id":"x"},"list":[{"id":"x","p":1}],"was_text":"hunter2","all":"x"},
 "after":{"both":{"cidr":"hunter3"},"part":{"cidr":"same"},"list":[{"p":1}],"was_text":{"k":"hunter3"}},
 "after_unknown":{"both":{"id":true},"part":{"id":true},"list":[{"id":true}],"was_text":{"id":true},"all":true}}}]}' > "$BOX/plan.json"
run "$BOX/tfplan"
check "partly unknown attributes: only those whose known part changes" "update a.b | changes: both,was_text | unknown: all,both,list,part,was_text" "$(printf '%s\n' "$out" | head -1)"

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

# The block that reads an apply log: addresses, places and the exit code, no error text
doc="$ROOT/plugins/kodflow-devops/skills/infra"
sed -n '/^a=/,/^grep /p' "$doc/terraform.md" | sed "s#<scratch>#$BOX#" > "$BOX/read.sh"
cat > "$BOX/apply.log" <<'EOS'
module.m["hunter2"].aws_x.y["a b"]: Creating...
aws_key.k: Creation complete after 1s [id=hunter2]
aws_db.d: Destroying... [id=hunter2]
Error: login with key hunter2 failed

  with aws_db.d,
  on main.tf line 12, in resource "aws_db" "d":
  12: resource "aws_db" "d" { key = "hunter2" }

│ Error: hunter2 refused
│ 
│   with module.m.aws_x.y["hunter]2"],
│   on net/main.tf line 3, in module "m":
│ the body says hunter2
10:11:12.123 STDERR [live/unit] terraform: │ Error: hunter2
10:11:12.123 STDERR [live/unit] terraform: │   with provider["registry.terraform.io/hashicorp/aws"],
exit=1
EOS
got="$(bash "$BOX/read.sh")"
check "the apply log: what failed and where, never an error's text" 'module.m[...].aws_x.y[...]: Creating
aws_key.k: Creation complete
aws_db.d: Destroying
Error:
  with aws_db.d
  on main.tf line 12
│ Error:
│   with module.m.aws_x.y[...]
│   on net/main.tf line 3
10:11:12.123 STDERR [live/unit] terraform: │ Error:
10:11:12.123 STDERR [live/unit] terraform: │   with provider["registry.terraform.io/hashicorp/aws"]
exit=1' "$got"
check "the apply log: the same in the C locale" "$got" "$(LC_ALL=C bash "$BOX/read.sh")"

# The plan commands, as the documents give them, with a tool that prints a value:
# nothing reaches the screen, the exit code is kept, a failure is read by the block above
cat > "$BOX/bin/noisy" <<'EOS'
#!/bin/sh
echo '+ user_data = "hunter2"'
echo '+ note = "hunter2 is a dependency of db but detected no outputs"'
[ -z "${FAKE_FAIL:-}" ] || { printf 'Error: hunter2\n\n  with aws_db.d["hunter2"],\n'; echo '* /live/vpc/terragrunt.hcl is a dependency of /live/app/terragrunt.hcl but detected no outputs. hunter2' >&2
echo 'WARN Config /live/db/terragrunt.hcl is a dependency of /live/app/terragrunt.hcl that has no outputs, but mock outputs provided and returning hunter2'
echo '10:11:12.123 WARN   [live/my app] Config /live/my db/terragrunt.hcl is a dependency of /live/my app/terragrunt.hcl that has no outputs, but mock outputs provided and returning hunter2'; exit 1; }
EOS
chmod +x "$BOX/bin/noisy"; cp "$BOX/bin/noisy" "$BOX/bin/terragrunt"
for f in terraform.md references/terragrunt.md; do
    grep -E '^(<tool>|terragrunt) (.* )?plan -.* > ' "$doc/$f" | sed "s#<scratch>#$BOX#g; s#<dir>#$BOX/out#; s#<tool>#noisy#" > "$BOX/plan.sh"
    check "$f: one plan command with its output in a file" "1" "$(grep -c . "$BOX/plan.sh")"
    out="$(PATH="$BOX/bin:$PATH" bash "$BOX/plan.sh" 2>&1)"; rc=$?
    check "$f: the plan prints nothing here" "0 " "$rc $out"
    out="$(FAKE_FAIL=1 PATH="$BOX/bin:$PATH" bash "$BOX/plan.sh" 2>&1)"; rc=$?
    check "$f: nor when it fails, and the exit code is kept" "1 " "$rc $out"
    check "$f: what a failed plan lets through" "Error:
  with aws_db.d[...]
exit=1" "$(sed 's#apply.log#plan.log#' "$BOX/read.sh" | bash)"
done
sed -n '/sed .*detected no outputs/p' "$doc/references/terragrunt.md" | sed "s#<scratch>#$BOX#" > "$BOX/deps.sh"
check "the dependencies without outputs are named, a value that quotes the sentence is counted" "/live/app/terragrunt.hcl reads /live/db/terragrunt.hcl
/live/app/terragrunt.hcl reads /live/vpc/terragrunt.hcl
/live/my app/terragrunt.hcl reads /live/my db/terragrunt.hcl
not read: 1" "$(bash "$BOX/deps.sh")"

deps() { cat > "$BOX/plan.log"; bash "$BOX/deps.sh" 2>&1; }
mock='that has no outputs, but mock outputs provided and returning hunter2'
check "relative paths, with spaces, in each of the three messages" "../my net/terragrunt.hcl reads ./b/terragrunt.hcl.json
./app/terragrunt.hcl reads ./vpc/terragrunt.hcl
./my app/terragrunt.hcl reads ../my net/terragrunt.hcl
./web/terragrunt.hcl reads ./app/terragrunt.hcl" "$(deps <<EOS
Config ./vpc/terragrunt.hcl is a dependency of ./app/terragrunt.hcl $mock
10:11:12.123 WARN   [./my app] Config ../my net/terragrunt.hcl is a dependency of ./my app/terragrunt.hcl $mock
time=2026-01-01T10:11:12Z level=warning prefix=[./my app] msg="Config ./app/terragrunt.hcl is a dependency of ./web/terragrunt.hcl that has no outputs, resolving its outputs to an empty object hunter2"
10:11:12.124 ERROR  ./vpc/terragrunt.hcl is a dependency of ./app/terragrunt.hcl but detected no outputs. hunter2
	* ./b/terragrunt.hcl.json is a dependency of ../my net/terragrunt.hcl but detected no outputs. hunter2
EOS
)"
check "a folder whose name ends like the message prefix stays in the path" "/live/app/terragrunt.hcl reads /live/Config /vpc/terragrunt.hcl
/live/web/terragrunt.hcl reads /live/my Config /vpc/terragrunt.hcl" "$(deps <<EOS
Config /live/Config /vpc/terragrunt.hcl is a dependency of /live/app/terragrunt.hcl $mock
10:11:12.123 ERROR  /live/Config /vpc/terragrunt.hcl is a dependency of /live/app/terragrunt.hcl but detected no outputs. hunter2
10:11:12.124 WARN   [./web] Config /live/my Config /vpc/terragrunt.hcl is a dependency of /live/web/terragrunt.hcl $mock
EOS
)"
check "a value before the message does not come out with the path" "./app/terragrunt.hcl reads ./vpc/terragrunt.hcl
not read: 2" "$(deps <<EOS
note = "/hunter2 ./hunter2" Config ./vpc/terragrunt.hcl is a dependency of ./app/terragrunt.hcl $mock
note = "/hunter2 and ./vpc/terragrunt.hcl is a dependency of ./app/terragrunt.hcl $mock
hunter2 vpc/terragrunt.hcl is a dependency of ./app/terragrunt.hcl $mock
EOS
)"
check "a line whose paths cannot be read is counted, never printed" "not read: 3" "$(deps <<EOS
Config C:/hunter2/terragrunt.hcl is a dependency of C:/app/terragrunt.hcl $mock
Config ./vpc/region=hunter2/terragrunt.hcl is a dependency of ./app/terragrunt.hcl $mock
hunter2 $mock
EOS
)"
check "bytes that are not text let nothing through" "./a/terragrunt.hcl reads ./v/terragrunt.hcl
not read: 1" "$(printf 'Config ./v/terragrunt.hcl is a dependency of ./a/terragrunt.hcl %s \377hunter2\nhunter2 \377 %s \377hunter2\n' "$mock" "$mock" | deps)"
check "a log without such a line: nothing" "" "$(echo 'user_data = "hunter2"' | deps)"

printf '%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
