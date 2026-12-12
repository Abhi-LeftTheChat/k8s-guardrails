#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

failed=0
for fixture in tests/fixtures/good/*.yaml tests/fixtures/bad/*.yaml; do
  name=${fixture##*/}
  status=0
  output=$(conftest test "$fixture" --policy policy --output json) || status=$?
  case $fixture in
    */good/*)
      if (( status == 0 )) && jq -e 'length == 1 and .[0].successes > 0' <<< "$output" >/dev/null; then
        printf 'PASS %s\n' "$name"
        continue
      fi
      ;;
    */bad/*)
      prefix=$(printf '%s:' "${name%%-*}" | tr '[:lower:]' '[:upper:]')
      if (( status == 1 )) && jq -e --arg prefix "$prefix" '
        [.[].failures[]?.msg] | length == 1 and all(startswith($prefix))
      ' <<< "$output" >/dev/null; then
        printf 'PASS %s\n' "$name"
        continue
      fi
      ;;
  esac
  printf 'FAIL %s\n%s\n' "$name" "$output" >&2
  failed=1
done
exit "$failed"
