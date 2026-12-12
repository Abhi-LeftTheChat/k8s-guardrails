#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

case ${1:-} in
  audit) action=Audit ;;
  deny) action=Deny ;;
  *) echo 'Usage: kyverno/set-mode.sh audit|deny' >&2; exit 2 ;;
esac

k patch --local -f kyverno/require-guardrails.yaml --type=merge \
  -p "{\"spec\":{\"validationActions\":[\"$action\"]}}" -o yaml |
  k apply -f -
# Probe admission itself because policy status can precede webhook propagation.
for ((i=0; i<60; i++)); do
  status=0
  result=$(k apply --dry-run=server -f tests/fixtures/bad/r1-no-cpu-limit.yaml 2>&1) || status=$?
  if [[ $action == Audit && $status == 0 ]]; then exit 0; fi
  if [[ $action == Deny && $status != 0 && $result == *'R1:'* ]]; then exit 0; fi
  sleep 1
done
printf 'Timed out waiting for %s admission: %s\n' "$action" "$result" >&2
exit 1
