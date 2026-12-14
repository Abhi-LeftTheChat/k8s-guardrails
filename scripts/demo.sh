#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

case ${1:-} in
  start) step=1; title='Start nginx and the dashboard' ;;
  baseline) step=2; title='Baseline — nginx alone' ;;
  audit-only) step=3; title='Without enforcement' ;;
  enforce) step=4; title='With guardrails' ;;
  ci) step=5; title='Local CI policy checks' ;;
  audit) step=6; title='Audit findings by team' ;;
  *) echo 'Open a numbered .command file in the Demo folder.' >&2; exit 2 ;;
esac

export PATH="/opt/homebrew/bin:/usr/local/bin:/Applications/Docker.app/Contents/Resources/bin:$PATH"
staged="$HOME/Documents/Codex/2026-12-12/b/work/bin"
if [[ -d $staged ]]; then export PATH="$staged:$PATH"; fi
export KUBECONFIG="$PWD/.kubeconfig"
export PYTHON="$PWD/.venv/bin/python"
seconds=${DEMO_SECONDS:-5}
[[ $seconds =~ ^([1-9]|[1-5][0-9]|60)$ ]] || { echo 'DEMO_SECONDS must be 1–60.' >&2; exit 2; }

base="$PWD/results/demo"
lock="$base/.active"
audit_cron=cronjob/guardrails-audit
run_dir=
url=
dashboard_pid=
owns_lock=false
published=false
policy_dirty=false
restore_schedule=false

show_page() {
  printf '%s\n' "$1"
  if [[ ${DEMO_NO_BROWSER:-0} != 1 ]]; then open "$1" || true; fi
}

write_status() {
  jq -n --argjson step "$step" --arg title "$title" --arg detail "$2" \
    --arg state "$1" --arg view "${3:-}" \
    '{step:$step,total:6,title:$title,detail:$detail,state:$state,view:$view}' > "$run_dir/state.tmp"
  mv "$run_dir/state.tmp" "$run_dir/state.json"
}

restore() {
  local failed=0
  if $policy_dirty; then
    if bash kyverno/apply.sh; then policy_dirty=false; else failed=1; fi
  fi
  if $restore_schedule; then
    if k -n platform patch "$audit_cron" --type=merge -p '{"spec":{"suspend":false}}'; then
      restore_schedule=false
    else
      failed=1
    fi
  fi
  return "$failed"
}

cleanup() {
  local status=$?
  trap - EXIT
  if ! restore; then
    echo 'Cluster cleanup failed. See dashboard/DEMO.md for recovery.' >&2
    status=1
  fi
  if $published && (( status != 0 )); then
    write_status failed 'This step stopped early. Check the Terminal output.' || true
  fi
  if [[ -n $dashboard_pid ]]; then
    kill "$dashboard_pid" 2>/dev/null || true
    wait "$dashboard_pid" 2>/dev/null || true
  fi
  if $owns_lock; then rmdir "$lock"; fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [[ -r "$base/current" ]]; then
  session=$(cat "$base/current")
  if [[ $session =~ ^run-[A-Za-z0-9]+$ ]]; then
    run_dir="$base/$session"
    if [[ -r "$run_dir/url" ]]; then url=$(cat "$run_dir/url"); fi
  fi
fi
dashboard_running() {
  [[ $url =~ ^http://127\.0\.0\.1:[0-9]+/$ ]] &&
    curl -fsS --max-time 2 -o /dev/null "$url"
}

if (( step == 1 )) && dashboard_running; then
  echo 'The demo dashboard is already running. Use its original Terminal window.'
  show_page "$url"
  show_page http://127.0.0.1:8080/
  exit 0
fi
if (( step != 1 )) && ! dashboard_running; then
  echo 'Double-click 01 Start nginx and dashboard.command and leave its Terminal window open.' >&2
  exit 1
fi
mkdir -p "$base"
mkdir "$lock" 2>/dev/null || {
  echo 'Another demo step is active. If it was forcibly stopped, see dashboard/DEMO.md.' >&2
  exit 1
}
owns_lock=true
heading "$step/6  $title"

bootstrap() {
  if [[ ! -x $PYTHON ]]; then
    local interpreter
    interpreter=$(command -v python3.11 || command -v python3)
    "$interpreter" -m venv .venv
  fi
  if ! "$PYTHON" -c 'import kubernetes' >/dev/null 2>&1; then
    "$PYTHON" -m pip install -r audit/requirements.txt
  fi
  for tool in docker kind kubectl helm make jq conftest hey curl; do
    command -v "$tool" >/dev/null || { printf 'Missing %s. Install it and reopen this launcher.\n' "$tool" >&2; return 1; }
  done
  if ! docker info >/dev/null 2>&1; then
    echo 'Starting Docker Desktop.'
    open -a Docker
    for ((attempt=0; attempt<30; attempt++)); do
      docker info >/dev/null 2>&1 && break
      sleep 2
    done
  fi
  docker info >/dev/null
  if ! k get mutatingpolicy default-batch >/dev/null 2>&1 ||
     ! k -n platform get "$audit_cron" >/dev/null 2>&1 ||
     ! curl -fsS --max-time 3 -o /dev/null http://127.0.0.1:8080/; then
    make all
  fi
  bash kyverno/apply.sh
  check_web_health
}

if (( step == 1 )); then
  bootstrap
  run_dir=$(mktemp -d "$base/run-XXXXXX")
  write_status complete 'nginx returned HTTP 200. Next, open 02 Baseline.'
  "$PYTHON" -B -m dashboard --port 0 --benchmark-file "$run_dir/runs.csv" \
    --demo-status "$run_dir/state.json" > "$run_dir/dashboard.log" 2>&1 &
  dashboard_pid=$!
  url=
  for ((attempt=0; attempt<50; attempt++)); do
    url=$(sed -n 's/^Guardrails dashboard: //p' "$run_dir/dashboard.log" | head -n 1)
    if [[ -n $url ]]; then break; fi
    kill -0 "$dashboard_pid" 2>/dev/null || break
    sleep .2
  done
  [[ -n $url ]] || { cat "$run_dir/dashboard.log" >&2; exit 1; }
  printf '%s\n' "$url" > "$run_dir/url"
  printf '%s\n' "${run_dir##*/}" > "$base/current.tmp"
  mv "$base/current.tmp" "$base/current"
  curl -fsS -o /dev/null -w 'nginx HTTP %{http_code}\n' http://127.0.0.1:8080/
  k get nodes -L pool
  k -n shop get pods -l app=web -o wide
  show_page "$url"
  show_page http://127.0.0.1:8080/
  rmdir "$lock"
  owns_lock=false
  echo 'Leave this Terminal window open. Double-click the other steps one at a time.'
  wait "$dashboard_pid"
  exit 0
fi

begin() {
  write_status running "$1" "${2:-}"
  published=true
}

suspend_schedule() {
  if [[ $(k -n platform get "$audit_cron" -o jsonpath='{.spec.suspend}') == false ]]; then
    restore_schedule=true
    k -n platform patch "$audit_cron" --type=merge -p '{"spec":{"suspend":true}}'
  fi
}

wait_for_audit_admission() {
  local attempt error
  echo 'Checking that the admission webhook can accept the audit Job.'
  for ((attempt=0; attempt<12; attempt++)); do
    if error=$(k --request-timeout=5s -n platform create job guardrails-audit-demo-probe \
      --from="$audit_cron" --dry-run=server -o name 2>&1); then
      return 0
    fi
    case "$error" in
      *'failed calling webhook'*|*'context deadline exceeded'*|*'Unable to connect'*) sleep 3 ;;
      *) printf '%s\n' "$error" >&2; return 1 ;;
    esac
  done
  printf 'Audit Job admission is unavailable. Last response: %s\n' "$error" >&2
  return 1
}

measure() {
  local label=$1 manifest=$2 expected_node=$3 tmp spec name
  suspend_schedule
  tmp=$(mktemp -d "$run_dir/samples-$label-XXXXXX")
  if [[ -n $manifest ]]; then
    spec="$tmp/job.json"
    name=$(printf 'demo-%s' "${tmp##*/}" | tr '[:upper:]' '[:lower:]')
    k create --dry-run=client -f "$manifest" -o json |
      jq --arg name "$name" '.metadata.name = $name' > "$spec"
    "$PYTHON" -m experiments.run "$label" "$spec" --seconds "$seconds" --warmup 4 --output-dir "$tmp"
  else
    "$PYTHON" -m experiments.run "$label" --seconds "$seconds" --warmup 4 --output-dir "$tmp"
  fi
  awk -F, -v run="$label" -v node="$expected_node" '
    $1 == run { seen++; if ($8 != node) wrong++ }
    END { exit !(seen == 3 && wrong == 0) }
  ' "$tmp/runs.csv" || { printf '%s did not use %s for all samples.\n' "$label" "$expected_node" >&2; return 1; }
  # Replace this scenario only, retaining the other steps from the same demo session.
  {
    head -n 1 "$tmp/runs.csv"
    if [[ -f "$run_dir/runs.csv" ]]; then
      awk -F, -v run="$label" 'NR > 1 && $1 != run' "$run_dir/runs.csv"
    fi
    tail -n +2 "$tmp/runs.csv"
  } > "$run_dir/runs.tmp"
  mv "$run_dir/runs.tmp" "$run_dir/runs.csv"
}

case $1 in
  baseline)
    begin 'Measuring nginx with no competing batch Job.'
    bash kyverno/apply.sh
    measure baseline '' none
    result='Baseline measured. Open Benchmarks for p95, p99, throughput, and errors.'
    ;;
  audit-only)
    begin 'Temporarily using Audit mode and disabling batch defaults to place the greedy Job.'
    policy_dirty=true
    bash kyverno/set-mode.sh audit
    k delete mutatingpolicy/default-batch --ignore-not-found
    ready=false
    for ((attempt=0; attempt<60; attempt++)); do
      if k create --dry-run=server -f experiments/greedy-job.yaml -o json 2>/dev/null |
        jq -e '.spec.template.spec | (.priorityClassName // "") == "" and (.nodeSelector.pool // "") == ""' >/dev/null
      then ready=true; break; fi
      sleep 1
    done
    $ready || { echo 'Batch mutation did not stop.' >&2; exit 1; }
    measure A experiments/greedy-job.yaml kind-worker
    result='The greedy Job shared the critical worker. Deny and batch defaults have been restored.'
    ;;
  enforce)
    begin 'Checking that invalid workloads are denied and compliant Jobs use the batch worker.' denied
    bash kyverno/apply.sh
    make admission-test
    bash tests/admission-tests.sh C
    measure D experiments/compliant-job.yaml kind-worker2
    result='The greedy Job was denied. The compliant Job ran on the batch worker.'
    ;;
  ci)
    begin 'Checking the Rego rules and manifest fixtures locally.'
    make policy-test ci-test
    result='Local Rego tests and manifest fixture checks passed.'
    ;;
  audit)
    begin 'Look for team web under Blocked requests, then team data under Current violations.' denied
    wait_for_audit_admission
    make report
    write_status running 'Look for the temporary analytics finding under Current violations.' violations
    policy_dirty=true
    AUDIT_HOLD_SECONDS=12 bash tests/audit-integration.sh
    policy_dirty=false
    result='The audit identified team data. The test Pod was cleaned up and Deny was restored.'
    ;;
esac
restore
write_status complete "$result" denied
printf '\n%s\nDashboard: %s\n' "$result" "$url"
