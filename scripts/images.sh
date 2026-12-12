#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

docker build -t local/stress-ng:1.0 experiments/stress
docker build -t local/guardrails-audit:1.0 audit
kind load docker-image --name kind local/stress-ng:1.0 local/guardrails-audit:1.0
