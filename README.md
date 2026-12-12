# Policy-as-Code Guardrails for Shared Kubernetes Clusters

Batch workloads on a shared Kubernetes cluster can compete with latency-sensitive services. This project checks workload manifests before merge, enforces the same CPU, memory, priority, and placement rules at admission, and provides per-team visibility into violations.

## Architecture

- **CI.** Conftest evaluates Kubernetes YAML with Rego v1. GitHub Actions runs the policy unit tests, checks `k8s/`, and tests the good and bad manifest fixtures.
- **Admission.** Kyverno 1.20 validates Pods and workload controllers. A separate mutation policy fills in missing Job and CronJob placement fields on creation.
- **Audit.** An hourly CronJob lists current PolicyReport failures and recent Kyverno blocked-request Events. It writes CSV and JSON to a persistent volume and logs the JSON output.

## Quick start

Use Docker Desktop on macOS, Docker in WSL2 on Windows, or Docker Engine on Linux. Allocate at least four Docker CPUs and 8 GB of memory. The lab uses the `kind-kind` context and binds the nginx NodePort on local port 8080. Use a dedicated kind cluster for this project.

Install kind 0.33.0, kubectl compatible with Kubernetes 1.35, Helm 3.19.5, Git, GitHub CLI, Python 3.10–3.13, Conftest 0.65.0, hey 0.1.4, jq, curl, and Make. The GitHub CLI login is needed for the hosted acceptance checks. On macOS, the Homebrew package for hey can be identified with `brew list --versions hey`. The guide uses Docker's Linux VM CPUs for worker pinning.

```bash
make check
python3 -m venv .venv
. .venv/bin/activate
python -m pip install -r audit/requirements.txt -r experiments/requirements.txt
make all
make test-all
```

If your default Python is newer than the supported range, use a supported interpreter such as `python3.11 -m venv .venv` when creating the virtual environment.

Open [the local web service](http://127.0.0.1:8080/). Inspect node labels and metrics using `kubectl --context kind-kind get nodes -L pool` and `kubectl --context kind-kind top nodes`. Run `make report` to inspect audit output. `make down` deletes the lab cluster and the reports stored in its volume.

## Rules

| Rule | Requirement |
| --- | --- |
| R1 | Every container and init container sets CPU and memory limits. |
| R2 | Every workload requests `critical-web` or `batch-low` via `priorityClassName`. |
| R3 | Jobs, CronJobs, and workloads with Pod label `tier=batch` use `nodeSelector.pool: batch` and an explicit `pool=batch:NoSchedule` toleration. A Pod created by a Job is also checked. |

The five exempt namespaces are `kube-system`, `kube-public`, `kube-node-lease`, `kyverno`, and `local-path-storage`. The mutation policy adds missing Job and CronJob placement fields and preserves explicit values. CPU and memory limits must come from the workload author.

## Verification

| Test | Expected result | Local outcome |
| --- | --- | --- |
| T1 | A Deployment without limits fails the GitHub `conftest` job with R1. | Conftest rejected the fixture. Hosted check pending. |
| T2 / Run B | The greedy Job fails the GitHub `conftest` job with R1, R2, and R3. | Conftest rejected the fixture. Hosted check pending. |
| T3 | The API server denies a Deployment without a CPU limit. | Pass |
| T4 | Job and CronJob templates receive missing defaults. The Job Pod is Ready on `kind-worker2`. | Pass |
| T5 | The compliant Job Pod is Ready on `kind-worker2`. | Pass |
| T6 | The restarted web Pod is Ready on `kind-worker`, and nginx responds over HTTP. | Pass |
| T7 | The audit Job attributes the intentionally noncompliant Pod to team `data`. | Pass |

See [observed results](results/functional-tests.md) for actual outcomes. Run `make policy-test`, `make ci-test`, `make admission-test`, and `python -m pytest -q` independently while iterating. The full target also queries the remote pull-request runs for `test/t1-no-limits` and `test/t2-run-b`. The test branches contain intentionally failing manifests. Details for hosting and protection are in [the GitHub checklist](.github/hosted-checks.md).

## Experiment

The comparison collects 50 concurrent HTTP requests for three 60-second repetitions per condition. `baseline` has no Job, `A` runs the greedy Job on the critical worker, and `D` runs the compliant Job on the batch worker. See the [experiment protocol](experiments/README.md) for commands, recorded data, and limitations.

| Run | Median p95 (ms) | Median p99 (ms) | Median error (%) | Median job CPU (m) | Job node | p95 vs baseline |
| --- | ---: | ---: | ---: | ---: | --- | ---: |
| baseline | 15.80 | 27.00 | 0.000 | none | none | +0.0% |
| A | 32.10 | 55.80 | 0.000 | 1442.0 | kind-worker | +103.2% |
| D | 19.50 | 35.90 | 0.000 | 1000.0 | kind-worker2 | +23.4% |

![Grouped p95 and p99 latency comparison](results/latency.png)

## Limitations

- Both worker nodes share a Docker VM, kernel, caches, and storage with the load generator on the same host. Treat latency measurements as comparative observations from this lab.
- The lab accepted a noncompliant server-side dry run when the only Kyverno admission replica was gracefully scaled down. The [outage test](results/failure-behaviour.md) records the webhook settings and enforcement recovery.
- Kubernetes Events expire after about an hour by default. The hourly report is a snapshot of Events still present at collection time. See [denial reporting](audit/DENIED-NOTES.md).
- The metrics-server TLS setting is scoped to this kind lab. Report files accumulate on the PVC until the lab owner removes them.
