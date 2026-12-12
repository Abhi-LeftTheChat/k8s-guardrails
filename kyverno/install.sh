#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

readonly chart=3.10.0
helm repo add kyverno https://kyverno.github.io/kyverno/ --force-update
helm upgrade --install kyverno kyverno/kyverno \
  --version "$chart" --kube-context kind-kind --namespace kyverno --create-namespace \
  --wait --timeout 5m -f kyverno/values.yaml
k wait --for=condition=Established --timeout=120s \
  crd/validatingpolicies.policies.kyverno.io crd/mutatingpolicies.policies.kyverno.io
helm list --kube-context kind-kind -n kyverno
