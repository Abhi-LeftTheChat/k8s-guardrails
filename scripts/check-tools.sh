#!/usr/bin/env bash
set -euo pipefail

failed=0
check() {
  local tool=$1 linux=$2 mac=$3 version
  shift 3
  if command -v "$tool" >/dev/null && version=$("$@" 2>&1); then
    printf '%-10s %s\n' "$tool" "$(printf '%s\n' "$version" | sed -n '1p')"
  else
    printf 'FAIL %s: Ubuntu: %s | macOS: %s\n' "$tool" "$linux" "$mac" >&2
    failed=1
  fi
}

check docker 'sudo apt install docker.io' 'brew install --cask docker' docker --version
check kind 'go install sigs.k8s.io/kind@v0.33.0' 'brew install kind' kind version
check kubectl 'sudo snap install kubectl --classic' 'brew install kubectl' kubectl version --client
check helm 'sudo snap install helm --classic' 'brew install helm' helm version --short
check git 'sudo apt install git' 'brew install git' git --version
check gh 'sudo apt install gh' 'brew install gh' gh --version
check python3 'sudo apt install python3 python3-venv' 'brew install python@3.13' python3 -c \
  'import sys; assert sys.version_info >= (3, 10); print(sys.version.split()[0])'
check conftest 'go install github.com/open-policy-agent/conftest@v0.65.0' 'brew install conftest' conftest --version
check hey 'go install github.com/rakyll/hey@v0.1.4' 'brew install hey' bash -c \
  'go version -m "$(command -v hey)" 2>/dev/null | awk "\$1 == \"mod\" {print \$2, \$3; found=1} END {exit !found}" || printf "installed (hey has no version flag)\\n"'
check jq 'sudo apt install jq' 'brew install jq' jq --version
check curl 'sudo apt install curl' 'brew install curl' curl --version

if cpus=$(docker info --format '{{.NCPU}}') && [[ $cpus =~ ^[0-9]+$ ]] && (( cpus >= 4 )); then
  printf 'Docker CPUs %s\n' "$cpus"
else
  printf 'FAIL Docker CPUs: Ubuntu: sudo systemctl start docker | macOS: open -a Docker; allocate at least 4 CPUs\n' >&2
  failed=1
fi
if (( failed )); then exit 1; fi
printf 'All tools OK\n'
