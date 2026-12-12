#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

# Apply the kind-specific kubelet argument and the release manifest together.
k apply -k cluster/metrics
k -n kube-system rollout status deployment/metrics-server --timeout=180s
