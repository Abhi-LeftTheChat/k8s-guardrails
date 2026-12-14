#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

hold=${AUDIT_HOLD_SECONDS:-0}
[[ $hold =~ ^(0|[1-9][0-9]?)$ ]] && (( hold <= 60 )) || {
  echo 'AUDIT_HOLD_SECONDS must be between 0 and 60.' >&2
  exit 2
}
name="t7-violator-$(date -u +%s)-$RANDOM"
restore() {
  local failures=0
  k -n analytics delete pod "$name" --ignore-not-found --timeout=45s >&2 || failures=1
  bash kyverno/set-mode.sh deny >&2 || failures=1
  return "$failures"
}
trap restore EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

bash kyverno/set-mode.sh audit >&2
k -n analytics run "$name" --image=nginx:1.28.2 --restart=Never >&2
filter='any(.items[]; .scope.name == $name and
  any(.results[]?; .policy == "require-guardrails" and .result == "fail"))'
seen=0
for ((i=0; i<90; i++)); do
  if k -n analytics get policyreports -o json | jq -e --arg name "$name" "$filter" >/dev/null; then
    seen=1
    break
  fi
  sleep 2
done
(( seen )) || { echo 'No PolicyReport found for the T7 Pod.' >&2; exit 1; }
report=$(bash audit/run.sh)
jq -e --arg name "$name" '
  .counts_by_team.data > 0 and
  any(.violations[]; .resource_name == $name and .namespace == "analytics" and .team == "data")
' <<< "$report" >/dev/null
jq --arg name "$name" '{data: [.violations[] | select(.resource_name == $name)]}' <<< "$report"
if (( hold )); then
  printf 'Audit finding is visible for %ss before cleanup.\n' "$hold" >&2
  sleep "$hold"
fi
restore
trap - EXIT
