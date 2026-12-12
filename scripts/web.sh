#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"
k apply -f k8s/
k -n shop rollout status deployment/web --timeout=180s
check_web_health
