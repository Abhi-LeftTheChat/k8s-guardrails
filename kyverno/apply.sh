#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

k apply -f kyverno/default-batch.yaml
bash kyverno/set-mode.sh deny
for ((i=0; i<60; i++)); do
  if k apply --dry-run=server -f tests/fixtures/admission/job-no-placement.yaml -o json 2>/dev/null |
    jq -e '.spec.template.spec | .priorityClassName == "batch-low" and .nodeSelector.pool == "batch"' >/dev/null
  then
    exit 0
  fi
  sleep 1
done
echo 'Timed out waiting for default-batch mutation.' >&2
exit 1
