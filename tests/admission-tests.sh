#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

requested=("$@")
suffix="$(date -u +%s)-$RANDOM"
bad="t3-$suffix"
defaults="t4-$suffix"
compliant="t5-$suffix"
created=()
cleanup() {
  local job failures=0
  if (( ${#created[@]} == 0 )); then return 0; fi
  for job in "${created[@]}"; do
    k -n analytics delete job "$job" --ignore-not-found --timeout=60s >&2 || failures=1
  done
  return "$failures"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

render() {
  k create --dry-run=client -f "$1" -o json |
    jq --arg name "$2" '.metadata.name = $name'
}

denies_r1() {
  local output status=0
  output=$(render "$1" "$2" | k create -f - 2>&1) || status=$?
  printf '%s\n' "$output" >&2
  if (( status == 0 )); then
    k delete "$3" "$2" -n "$4" --ignore-not-found >&2 || return 1
    return 1
  fi
  [[ $output == *'denied the request'* && $output == *'R1:'* &&
     $output != *'R2:'* && $output != *'R3:'* ]]
}

check_job() {
  local fixture=$1 name=$2
  local manifest
  manifest=$(render "$fixture" "$name") || return 1
  k create -f - <<< "$manifest" >&2 || return 1
  created+=("$name")
  k -n analytics get job "$name" -o json | jq -e '
    .spec.template.spec | .priorityClassName == "batch-low" and .nodeSelector.pool == "batch"
    and any(.tolerations[]; .key == "pool" and .value == "batch" and .effect == "NoSchedule")
  ' >/dev/null || return 1
  local pod
  pod=$(k -n analytics get pods -l "job-name=$name" -o jsonpath='{.items[0].metadata.name}') || return 1
  for ((i=0; i<30 && ${#pod}==0; i++)); do
    sleep 1
    pod=$(k -n analytics get pods -l "job-name=$name" -o jsonpath='{.items[0].metadata.name}') || return 1
  done
  [[ -n $pod ]] || return 1
  k -n analytics wait --for=condition=Ready "pod/$pod" --timeout=90s >&2 || return 1
  k -n analytics get "pod/$pod" -o wide >&2 || return 1
  [[ $(k -n analytics get "pod/$pod" -o jsonpath='{.spec.nodeName}') == kind-worker2 ]]
}

check_defaults() {
  check_job tests/fixtures/admission/job-no-placement.yaml "$defaults" || return 1
  # Exercise the nested CronJob path and verify additions preserve other values.
  k create --dry-run=client -f tests/fixtures/good/cronjob.yaml -o json |
    jq --arg name "cron-$defaults" '
      .metadata.name = $name |
      .spec.jobTemplate.spec.template.spec |= (
        .priorityClassName = "critical-web" | .nodeSelector = {"kubernetes.io/os": "linux"} |
        .tolerations = [{"key": "other", "operator": "Exists", "effect": "NoSchedule"}]
      )' |
    k create --dry-run=server -f - -o json |
    jq -e '
      .spec.jobTemplate.spec.template.spec |
      .priorityClassName == "critical-web" and .nodeSelector.pool == "batch"
      and .nodeSelector["kubernetes.io/os"] == "linux" and
      any(.tolerations[]; .key == "other") and
      any(.tolerations[]; .key == "pool" and .value == "batch" and .effect == "NoSchedule")
      and .containers[0].resources.limits.memory == "256Mi"
    ' >/dev/null
}

check_web() {
  k -n shop rollout restart deployment/web >&2 || return 1
  k -n shop rollout status deployment/web --timeout=120s >&2 || return 1
  k -n shop get pods -l app=web -o json | jq -e '
    [.items[] | select(.metadata.deletionTimestamp == null)] |
    length == 1 and all(.[]; .spec.nodeName == "kind-worker" and
      any(.status.conditions[]; .type == "Ready" and .status == "True"))' >/dev/null || return 1
  k -n shop get pods -l app=web -o wide >&2 || return 1
  check_web_health
}

failed=0
run_test() {
  local code=$1 description=$2
  shift 2
  if (( ${#requested[@]} > 0 )); then
    local id found=0
    for id in "${requested[@]}"; do
      if [[ $id == "$code" ]]; then found=1; fi
    done
    if (( ! found )); then return 0; fi
  fi
  if "$@"; then
    printf 'PASS %s %s\n' "$code" "$description"
  else
    printf 'FAIL %s %s\n' "$code" "$description"
    failed=1
  fi
}

run_test T3 'reject missing CPU limit' denies_r1 tests/fixtures/bad/r1-no-cpu-limit.yaml "$bad" deployment shop
run_test T4 'default Job placement and keep it on the batch worker' check_defaults
run_test T5 'admit compliant Job on the batch worker' check_job experiments/compliant-job.yaml "$compliant"
run_test T6 'admit the restarted web Pod on the critical worker' check_web
# Run C is opt-in so make admission-test produces exactly four result lines.
if [[ " ${requested[*]:-} " == *' C '* ]]; then
  run_test C 'reject greedy Job after placement defaults' denies_r1 \
    experiments/greedy-job.yaml "run-c-$suffix" job analytics
fi
cleanup || failed=1
trap - EXIT
exit "$failed"
