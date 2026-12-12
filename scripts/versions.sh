#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

docker version --format 'Docker client {{.Client.Version}}; server {{.Server.Version}}'
kind version
awk '/image: &nodeImage/ {print "Kubernetes node image: " $NF}' cluster/kind.yaml
k version -o json | jq -r '"kubectl " + .clientVersion.gitVersion + "; Kubernetes " + .serverVersion.gitVersion'
helm version --short
helm --kube-context kind-kind list --namespace kyverno -o json |
  jq -r '.[] | select(.name == "kyverno") | "Chart " + .chart + "; app " + .app_version'
conftest --version
if command -v go >/dev/null; then
  go version -m "$(command -v hey)" | awk '$1 == "mod" {print "hey", $3}'
else
  echo 'hey: use the pinned v0.1.4 binary (the CLI has no version flag)'
fi
docker run --rm local/stress-ng:1.0 --version
"${PYTHON:-python3}" --version
case $(uname -s) in
  Darwin)
    model=$(/usr/sbin/system_profiler SPHardwareDataType -json |
      jq -r '.SPHardwareDataType[0] | .chip_type // .cpu_type // empty')
    ;;
  Linux)
    model=$(awk -F: '/^(model name|Hardware)[[:space:]]*:/ {
      sub(/^ +/, "", $2); print $2; exit
    }' /proc/cpuinfo)
    ;;
  *) model="" ;;
esac
printf 'Host CPU: %s\n' "${model:-$(uname -m)}"
docker info --format 'Docker CPUs: {{.NCPU}}'
