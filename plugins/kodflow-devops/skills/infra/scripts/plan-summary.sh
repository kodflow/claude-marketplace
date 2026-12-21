#!/bin/bash
# plan-summary.sh <planfile> [--tool terraform|tofu]
#
# One line per changed resource, from `<tool> show -json <planfile>`. It prints
# addresses, actions and attribute NAMES only: never an attribute value, because
# `show -json` holds sensitive values in clear text.
#
# Run it in the directory the plan was made in.
# Exit: 0 no change, 2 changes, 3 at least one delete or replace, 1 error.

set -u -o pipefail

usage() { echo "usage: plan-summary.sh <planfile> [--tool terraform|tofu]" >&2; exit 1; }

plan=""
tool=""
while [ $# -gt 0 ]; do
    case "$1" in
        --tool) [ $# -ge 2 ] || usage; tool="$2"; shift 2 ;;
        -*) usage ;;
        *) [ -z "$plan" ] || usage; plan="$1"; shift ;;
    esac
done
[ -n "$plan" ] || usage
[ -f "$plan" ] || { echo "plan-summary: no such plan file: $plan" >&2; exit 1; }

if [ -z "$tool" ]; then
    if command -v terraform >/dev/null 2>&1; then tool=terraform; else tool=tofu; fi
fi
case "$tool" in terraform | tofu) ;; *) usage ;; esac
command -v "$tool" >/dev/null 2>&1 || { echo "plan-summary: $tool is not installed" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "plan-summary: jq is not installed" >&2; exit 1; }

# Empty fields become "-": a tab is whitespace for `read`, so empty fields would collapse.
rows=$("$tool" show -json "$plan" | jq -r '
  def dash: if . == "" then "-" else . end;
  .resource_changes[]?
  | (.change.actions | join(",")) as $joined
  | select($joined != "no-op" and $joined != "read")
  | [ (if (.change.actions | length) == 2 then "replace" else .change.actions[0] end),
      .address,
      ((.change.replace_paths // []) | map(map(tostring) | join(".")) | join(",") | dash),
      ((.action_reason // "") | dash),
      ((.previous_address // "") | dash) ]
  | @tsv') || { echo "plan-summary: could not read the plan with $tool show -json" >&2; exit 1; }

create=0; update=0; replace=0; delete=0; other=0
if [ -n "$rows" ]; then
    tab=$(printf '\t')
    while IFS="$tab" read -r action address paths reason previous; do
        line="$action $address"
        [ "$paths" = "-" ] || line="$line | forced by: $paths"
        [ "$reason" = "-" ] || line="$line | reason: $reason"
        [ "$previous" = "-" ] || line="$line | moved from: $previous"
        echo "$line"
        case "$action" in
            create) create=$((create + 1)) ;;
            update) update=$((update + 1)) ;;
            replace) replace=$((replace + 1)) ;;
            delete) delete=$((delete + 1)) ;;
            *) other=$((other + 1)) ;;
        esac
    done <<EOF
$rows
EOF
fi

total=$((create + update + replace + delete + other))
echo "total: $total (create $create, update $update, replace $replace, delete $delete, other $other)"
if [ $((replace + delete)) -gt 0 ]; then exit 3; fi
if [ "$total" -gt 0 ]; then exit 2; fi
exit 0
