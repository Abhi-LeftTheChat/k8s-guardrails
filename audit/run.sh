#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

name="guardrails-audit-$(date -u +%s)-$RANDOM"
k -n platform create job "$name" --from=cronjob/guardrails-audit >&2
if ! k -n platform wait --for=condition=complete "job/$name" --timeout=240s >&2 &&
   [[ $(k -n platform --request-timeout=10s get "job/$name" \
     -o jsonpath='{.status.conditions[?(@.type=="Complete")].status}') != True ]]; then
  k -n platform describe "job/$name" >&2
  k -n platform logs "job/$name" >&2 || true
  exit 1
fi
node=$(k -n platform get pods -l "job-name=$name" -o jsonpath='{.items[0].spec.nodeName}')
[[ $node == kind-worker2 ]] || { echo "Report ran on unexpected node $node" >&2; exit 1; }
printf 'Report job %s completed on %s\n' "$name" "$node" >&2
k -n platform logs "job/$name"
