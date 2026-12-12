#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"
exec "${PYTHON:-python3}" -m experiments.load "$@"
