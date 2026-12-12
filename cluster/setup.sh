#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

clusters=$(kind get clusters)
if ! grep -qx kind <<< "$clusters"; then
  kind create cluster --name kind --config cluster/kind.yaml
elif [[ $(k config get-contexts kind-kind -o name 2>/dev/null || true) != kind-kind ]]; then
  kind export kubeconfig --name kind
fi
for entry in kind-worker:critical kind-worker2:batch; do
  [[ $(k get node "${entry%:*}" -o jsonpath='{.metadata.labels.pool}') == "${entry#*:}" ]] || {
    echo "Existing kind cluster does not match cluster/kind.yaml." >&2
    exit 1
  }
done
k wait --for=condition=Ready node --all --timeout=180s
k taint node kind-worker2 pool=batch:NoSchedule --overwrite
cpus=$(docker info --format '{{.NCPU}}')
if (( cpus >= 4 )); then
  docker update --cpuset-cpus=0,1 kind-worker
  docker update --cpuset-cpus=2,3 kind-worker2
else
  echo 'Warning: Docker needs four CPUs for worker isolation.' >&2
fi
k apply -f cluster/namespaces.yaml -f cluster/priority.yaml
heading 'Metrics server'
bash cluster/metrics-server.sh
