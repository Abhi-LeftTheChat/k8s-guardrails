#!/usr/bin/env bash
# Source from a script that already enables strict mode.
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

# All cluster mutations are scoped to the lab context, regardless of the current context.
k() {
  kubectl --context kind-kind "$@"
}

heading() {
  printf '\n== %s ==\n' "$*"
}

check_web_health() {
  curl --fail --silent --show-error --max-time 5 --retry 10 --retry-delay 1 \
    --retry-all-errors --retry-max-time 20 -o /dev/null http://127.0.0.1:8080/
}
