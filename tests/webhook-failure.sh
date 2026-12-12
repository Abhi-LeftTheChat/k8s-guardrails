#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

deployment=kyverno-admission-controller
replicas=$(k -n kyverno get deployment "$deployment" -o jsonpath='{.spec.replicas}')
[[ $replicas =~ ^[1-9][0-9]*$ ]] || { echo 'The admission controller must be running.' >&2; exit 1; }
selector=$(k -n kyverno get deployment "$deployment" -o json |
  jq -r '.spec.selector.matchLabels | to_entries | map("\(.key)=\(.value)") | join(",")')
[[ -n $selector ]]

webhooks=$(k get validatingwebhookconfigurations,mutatingwebhookconfigurations -o json | jq -er '
  [.items[] | .kind as $kind | .webhooks[] | select(.clientConfig.service.namespace == "kyverno") |
    "\($kind) \(.name): failurePolicy=\(.failurePolicy), timeout=\(.timeoutSeconds)s"]
  | select(length > 0) | join("\n")')

restore() {
  k -n kyverno scale "deployment/$deployment" --replicas="$replicas" &&
    k -n kyverno rollout status "deployment/$deployment" --timeout=180s &&
    bash kyverno/apply.sh
}
trap restore EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

k -n kyverno scale "deployment/$deployment" --replicas=0
pods=$(k -n kyverno get pods -l "$selector" -o name)
while IFS= read -r pod; do
  [[ -z $pod ]] || k -n kyverno wait --for=delete "$pod" --timeout=120s
done <<< "$pods"

registrations=$(k get validatingwebhookconfigurations,mutatingwebhookconfigurations -o json |
  jq -r '.items[].webhooks[]?.name |
    select(startswith("vpol.") or startswith("mpol."))')
status=0
outcome=$(k --request-timeout=40s create --dry-run=server \
  -f tests/fixtures/bad/r1-no-cpu-limit.yaml 2>&1) || status=$?
printf "Outage probe (exit %s): %s\n" "$status" "$outcome"
restore
trap - EXIT
bash tests/admission-tests.sh
if (( status == 0 )); then
  behavior='The lab failed open for this request. Admission accepted the server-side dry run during the outage.'
elif [[ $outcome == *'failed calling webhook'* ]]; then
  behavior='The lab failed closed for this request. The API server rejected the server-side dry run because the Kyverno webhook had no available backend.'
else
  printf 'The request failed for an unexpected reason: %s\n' "$outcome" >&2
  exit 1
fi

{
  printf '# Kyverno webhook outage\n\n%s\n\n' "$behavior"
  printf 'The failure policy determines the API server response to webhook call failures. An unavailable endpoint can fail immediately. The timeout bounds a webhook call that fails to respond.\n\n'
  printf '## Observed configuration\n\n```text\n%s\n```\n\n' "$webhooks"
  printf '## Workload policy webhooks during scale-down\n\n```text\n%s\n```\n\n' \
    "${registrations:-No workload validating or mutating webhook registrations were returned.}"
  printf '## Probe output\n\n```text\n%s\n```\n\n' "$outcome"
  printf 'Restored %s admission-controller replica(s). T3 through T6 passed after recovery.\n' "$replicas"
} > results/failure-behaviour.md
cat results/failure-behaviour.md
