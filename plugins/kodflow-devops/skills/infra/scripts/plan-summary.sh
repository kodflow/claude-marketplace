#!/bin/bash
# plan-summary.sh <planfile> [--tool terraform|tofu|terragrunt] [--dir DIR]
#
# One line per change of the plan, from `<tool> show -json <planfile>`: the
# resources, what an `import` or a `moved` block writes to the state, the outputs,
# and the actions of providers that the apply runs. "drift" lines, counted apart,
# are what already changed outside the configuration. It prints addresses, actions and attribute NAMES only: never a
# value, because `show -json` holds sensitive values in clear text.
#
# Run it in the directory the plan was made in, or name that one with --dir. For
# a Terragrunt unit that is the folder of its terragrunt.hcl, with
# --tool terragrunt.
# "changes:" names the attributes that an update or a replace modifies, "unknown:"
# those known after the apply only; an attribute known in part can be in both.
# Exit: 0 no change, 2 changes (drift alone included), 3 the plan deletes or
# replaces at least one resource or output, 1 error (a plan that failed and an
# answer that is no plan included).

set -u -o pipefail

usage() { echo "usage: plan-summary.sh <planfile> [--tool terraform|tofu|terragrunt] [--dir DIR]" >&2; exit 1; }

plan=""
tool=""
dir="."
while [ $# -gt 0 ]; do
    case "$1" in
        --tool) [ $# -ge 2 ] || usage; tool="$2"; shift 2 ;;
        --dir) [ $# -ge 2 ] || usage; dir="$2"; shift 2 ;;
        -*) usage ;;
        *) [ -z "$plan" ] || usage; plan="$1"; shift ;;
    esac
done
[ -n "$plan" ] || usage
[ -f "$plan" ] || { echo "plan-summary: no such plan file: $plan" >&2; exit 1; }
# Terragrunt runs the tool in its own folder: only an absolute path is found there.
plan="$(cd "$(dirname "$plan")" && pwd)/$(basename "$plan")"
cd "$dir" || { echo "plan-summary: not a directory: $dir" >&2; exit 1; }

if [ -z "$tool" ]; then
    if command -v terraform >/dev/null 2>&1; then tool=terraform; else tool=tofu; fi
fi
case "$tool" in terraform | tofu | terragrunt) ;; *) usage ;; esac
command -v "$tool" >/dev/null 2>&1 || { echo "plan-summary: $tool is not installed" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "plan-summary: jq is not installed" >&2; exit 1; }

show() {
    if [ "$tool" = terragrunt ]; then terragrunt run -- show -json "$plan"; else "$tool" show -json "$plan"; fi
}

# Empty fields become "-": a tab is whitespace for `read`, so empty fields would collapse.
# The errors of jq are dropped: they can quote a piece of the document.
rows=$(show | jq -rs '
  def dash: if . == "" then "-" else . end;
  def unknowns: (.after_unknown // {}) | if type == "object" then to_entries | map(select(any(.value | ..; . == true)) | .key) else [] end;
  # A value without its unknown leaves, so that the known ones are compared.
  def known($u): . as $v | try delpaths([$u | paths(. == true)]) catch $v;
  def changed: .before as $b | .after as $a | (.after_unknown // {}) as $u
    | if ($b | type) == "object" and ($a | type) == "object" and ($u | type) == "object"
      then $b + $a | keys_unsorted | map(select($u[.] != true and ($u[.] as $k | $b[.] | known($k)) != ($u[.] as $k | $a[.] | known($k))))
      else [] end;
  def moved: (.previous_address // "") != "";
  def verb: if length == 2 then "replace" else .[0] end;
  if length != 1 or (.[0] | type) != "object"
     or (.[0] | has("resource_changes") or has("resource_drift") or has("output_changes") or has("planned_values") or has("action_invocations") | not)
  then "!no-plan"
  elif .[0].errored == true then "!errored"
  else .[0]
  | ( .resource_drift[]?
      | select(.change.actions != ["no-op"] or moved)
      | ["drift", .address, (if .change.actions == ["no-op"] then "move" else (.change.actions | verb) end), "-",
          ((.previous_address // "") | dash), "-",
          (.change | changed | sort | join(",") | dash), "-"] ),
    ( .resource_changes[]?
      | (.change.actions | join(",")) as $joined
      | (.change.importing != null) as $import
      | moved as $moved
      | select($joined != "read" and ($joined != "no-op" or $import or $moved))
      | [ (if $joined != "no-op" then (.change.actions | verb) elif $import then "import" else "move" end),
          .address,
          ((.change.replace_paths // []) | map(map(tostring) | join(".")) | join(",") | dash),
          ((.action_reason // "") | dash),
          ((.previous_address // "") | dash),
          (if $import and $joined != "no-op" then "yes" else "-" end),
          (.change | changed | sort | join(",") | dash),
          (.change | unknowns | sort | join(",") | dash) ] ),
    ( .output_changes // {} | to_entries[]
      | select((.value.actions // []) | length > 0 and . != ["no-op"])
      | ["output", .key, (.value.actions | verb), "-", "-", "-", "-", "-"] ),
    ( .action_invocations[]?
      | ["action", (.address // "-"),
          ((.lifecycle_action_trigger.triggering_resource_address // .invoke_action_trigger.calling_resource_address // "") | dash),
          "-", "-", "-", "-", "-"] )
  | @tsv end' 2>/dev/null) || { echo "plan-summary: could not read the plan with $tool show -json" >&2; exit 1; }
case "$rows" in
    '!no-plan') echo "plan-summary: $tool show -json gave no plan" >&2; exit 1 ;;
    '!errored') echo "plan-summary: this plan failed before its end and cannot be applied: plan again" >&2; exit 1 ;;
esac

create=0; update=0; replace=0; delete=0; other=0; import=0; move=0; output=0; action_runs=0; drift=0; destructive=0
if [ -n "$rows" ]; then
    tab=$(printf '\t')
    while IFS="$tab" read -r action address paths reason previous imported changed unknown; do
        if [ "$action" = output ]; then
            echo "output $address | $paths"
            output=$((output + 1))
            case "$paths" in delete | replace) destructive=1 ;; esac
            continue
        fi
        if [ "$action" = action ]; then
            line="action $address"
            [ "$paths" = "-" ] || line="$line | triggered by: $paths"
            echo "$line"
            action_runs=$((action_runs + 1))
            continue
        fi
        line="$action $address"
        if [ "$action" = drift ]; then line="$line | $paths"
        elif [ "$paths" != "-" ]; then line="$line | forced by: $paths"; fi
        [ "$changed" = "-" ] || line="$line | changes: $changed"
        [ "$unknown" = "-" ] || line="$line | unknown: $unknown"
        [ "$reason" = "-" ] || line="$line | reason: $reason"
        [ "$previous" = "-" ] || line="$line | moved from: $previous"
        [ "$imported" = "-" ] || line="$line | also imported"
        echo "$line"
        case "$action" in
            create) create=$((create + 1)) ;;
            update) update=$((update + 1)) ;;
            replace) replace=$((replace + 1)); destructive=1 ;;
            delete) delete=$((delete + 1)); destructive=1 ;;
            drift) drift=$((drift + 1)) ;;
            import) import=$((import + 1)) ;;
            move) move=$((move + 1)) ;;
            *) other=$((other + 1)) ;;
        esac
    done <<EOF
$rows
EOF
fi

total=$((create + update + replace + delete + import + move + output + action_runs + other))
echo "total: $total (create $create, update $update, replace $replace, delete $delete, import $import, move $move, output $output, action $action_runs, other $other)"
[ "$drift" -eq 0 ] || echo "drift: $drift (changed outside the configuration, not in the total)"
if [ "$destructive" = 1 ]; then exit 3; fi
if [ $((total + drift)) -gt 0 ]; then exit 2; fi
exit 0
