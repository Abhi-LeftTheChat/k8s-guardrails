#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

failed=0
table=()
check() {
  local label=$1
  shift
  if "$@"; then
    table+=("$label|PASS")
  else
    table+=("$label|FAIL")
    failed=1
  fi
}

check_remote() {
  local branch=$1 id log rule
  shift
  id=$(gh run list --workflow policy-check.yml --event pull_request --branch "$branch" --limit 1 \
    --json databaseId,conclusion --jq '.[] | select(.conclusion == "failure") | .databaseId') || return 1
  [[ -n $id ]] || return 1
  log=$(gh run view "$id" --log-failed) || return 1
  for rule in "$@"; do
    [[ $log == *"$rule:"* ]] || return 1
  done
}

check 'Rego unit tests' conftest verify --policy policy
check 'CI fixtures' bash tests/ci-tests.sh

admission_status=0
admission=$(bash tests/admission-tests.sh) || admission_status=$?
printf '%s\n' "$admission"
for test in T3 T4 T5 T6; do
  check "$test" grep -q "^PASS $test " <<< "$admission"
done
if (( admission_status && ! failed )); then failed=1; fi
check 'Python unit tests' "${PYTHON:-python3}" -m pytest -q
check 'Audit Job' make -s report
check T7 bash tests/audit-integration.sh
check 'T1 (GitHub)' check_remote test/t1-no-limits R1
check 'T2 (GitHub)' check_remote test/t2-run-b R1 R2 R3

printf '\n%-22s %s\n' Test Result
for row in "${table[@]}"; do
  printf '%-22s %s\n' "${row%|*}" "${row#*|}"
done
exit "$failed"
