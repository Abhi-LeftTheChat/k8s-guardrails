#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

cronjob=cronjob/guardrails-audit
audit_schedule=$(k -n platform get "$cronjob" --ignore-not-found -o jsonpath='{.spec.suspend}')

restore() {
  local failures=0
  bash kyverno/apply.sh || failures=1
  if [[ $audit_schedule == false ]]; then
    k -n platform patch "$cronjob" --type=merge -p '{"spec":{"suspend":false}}' || failures=1
  fi
  return "$failures"
}
trap restore EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Keep scheduled audit work out of all three measurements.
if [[ $audit_schedule == false ]]; then
  k -n platform patch "$cronjob" --type=merge -p '{"spec":{"suspend":true}}'
fi
bash kyverno/apply.sh
bash experiments/run.sh baseline
bash experiments/run.sh D experiments/compliant-job.yaml

bash kyverno/set-mode.sh audit
k delete mutatingpolicy/default-batch --ignore-not-found
for ((i=0; i<60; i++)); do
  if k create --dry-run=server -f experiments/greedy-job.yaml -o json 2>/dev/null |
    jq -e '.spec.template.spec | (.priorityClassName // "") == "" and
      (.nodeSelector.pool // "") == ""' >/dev/null
  then
    bash experiments/run.sh A experiments/greedy-job.yaml
    restore
    trap - EXIT
    make admission-test
    make summary
    exit 0
  fi
  sleep 1
done
echo 'Timed out waiting for batch mutation to stop.' >&2
exit 1
