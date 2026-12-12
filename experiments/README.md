# Mixed-workload latency experiment

The kind cluster runs one critical worker pinned to Docker CPUs 0 and 1 and one tainted batch worker pinned to CPUs 2 and 3. nginx runs on the critical worker. The stress image runs four CPU stress workers for up to 600 seconds. The runner waits 15 seconds before three 60-second hey repetitions with 50 concurrent workers and samples the Job's placement and CPU after each repetition.

## Procedure

Before installing Kyverno, run `make up web images`, then collect the preliminary runs.

```bash
make experiment RUN=baseline-pre
make experiment RUN=A-pre JOB=experiments/greedy-job.yaml
```

After `make all`, run the final comparison. The script runs baseline and D in Deny mode. It switches validation to Audit and removes batch mutation for A, then restores both policies, reruns the admission tests, and generates the summary. The audit schedule is paused for all three measurements and restored afterwards. Run on a dedicated lab with no other experiments in progress. When repeating the comparison, use a fresh `results/runs.csv` to keep the repetitions from the two sessions separate.

```bash
bash experiments/compare.sh
bash scripts/versions.sh
```

Run B is the greedy Job rejection in GitHub Actions. Run C tests the greedy Job at admission with mutation and Deny active. Run it with `bash tests/admission-tests.sh C`.

## Outputs

- [Raw measurements](../results/runs.csv) contain one row per repetition. The ignored `results/raw/` directory holds the original hey output files.
- [Final summary](../results/summary.md) reports median p95 and p99, HTTP error rate, sampled CPU and Job placement.
- [Latency chart](../results/latency.png) compares the final conditions.

## Limitations

The nodes run on a single Docker VM and share its kernel, caches, and disk. The load generator shares the host with Docker and can compete with other host activity. Kubernetes metrics report sampled CPU usage. Results describe relative behavior on this host and depend on the scheduler, available CPU and the web workload.

## Preliminary measurements

The preliminary runs used the same three 60-second repetitions before Kyverno was installed.

| Run | Median p95 (ms) | Median p99 (ms) | Job placement |
| --- | ---: | ---: | --- |
| baseline-pre | 16.00 | 29.10 | none |
| A-pre | 29.50 | 51.40 | kind-worker |

With the greedy Job sharing the critical worker, p95 increased 84.4% and p99 increased 76.6%.

## Final measurements

| Run | Median p95 (ms) | Median p99 (ms) | Median error (%) | Median job CPU (m) | Job node | p95 vs baseline |
| --- | ---: | ---: | ---: | ---: | --- | ---: |
| baseline | 15.80 | 27.00 | 0.000 | none | none | +0.0% |
| A | 32.10 | 55.80 | 0.000 | 1442.0 | kind-worker | +103.2% |
| D | 19.50 | 35.90 | 0.000 | 1000.0 | kind-worker2 | +23.4% |

![Grouped p95 and p99 latency comparison](../results/latency.png)

The baseline with Kyverno deployed measured p95 of 15.80 ms and p99 of 27.00 ms. Before Kyverno, the corresponding medians were 16.00 ms and 29.10 ms.

In A, the greedy Job ran on the critical worker in all three repetitions. Median p95 changed by +103.2% and p99 by +106.7% relative to baseline. In D, the compliant Job ran on the batch worker in all three repetitions. Median p95 changed by +23.4% and p99 by +33.0%. The run missed the guide's requirement for both percentiles to stay within 10% of baseline.

## Versions and host

```text
Docker client 29.9.3; server 29.9.3
kind v0.33.0 go1.27.1 darwin/arm64
Kubernetes node image: kindest/node:v1.35.8@sha256:07b2536e30b803ed61d1677a79df6115f798ce64c80f9e22f6ed45afd09323c0
kubectl v1.36.1; Kubernetes v1.35.8
v3.19.5+g4a19a5b
Chart kyverno-3.10.0; app v1.20.0
Conftest: 0.65.0
OPA: 1.11.0
hey v0.1.4
stress-ng, version 0.15.06 (gcc 12.2.0, aarch64 Linux 7.0.14-linuxkit)
Python 3.11.18
Host CPU: Apple M2
Docker CPUs: 8
```
