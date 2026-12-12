#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

heading 'kind cluster, namespaces, and PriorityClasses'
bash cluster/setup.sh
heading 'Local images'
bash scripts/images.sh
heading 'Kyverno Helm installation'
bash kyverno/install.sh
heading 'Kyverno admission policies'
bash kyverno/apply.sh
heading 'Web deployment'
bash scripts/web.sh
heading 'Audit RBAC, storage and schedule'
conftest test audit/cronjob.yaml --policy policy
k apply -f audit/rbac.yaml -f audit/cronjob.yaml
printf '\nWeb is ready at http://127.0.0.1:8080/\nRun: make admission-test, make report, make test-all\n'
