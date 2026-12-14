# Policy-as-Code Guardrails for Shared Kubernetes Clusters

When several teams share one Kubernetes cluster, a heavy batch job can take CPU away from a latency-sensitive web service. This project stops badly configured workloads from doing that. The same three rules are checked **before merge** (Conftest in GitHub Actions) and again **at admission** (Kyverno), and violations are reported **per team**.

## Contents

- [Architecture](#architecture)
- [Rules](#rules)
- [Repository layout](#repository-layout)
- [Prerequisites](#prerequisites)
- [Quick start](#quick-start)
- [Try the guardrails](#try-the-guardrails)
- [Audit reports and dashboard](#audit-reports-and-dashboard)
- [Verification](#verification)
- [Experiment](#experiment)
- [Limitations](#limitations)
- [Troubleshooting](#troubleshooting)

## Architecture

| Layer | Tool | When it runs | What it does |
| --- | --- | --- | --- |
| CI check | Conftest + Rego | Pull requests and pushes to `main` | Tests manifest files before merge |
| Admission | Kyverno | Every matching request to the API server | Fills Job placement defaults, then validates |
| Audit | Python CronJob | Hourly, at minute 5 | Writes per-team CSV and JSON reports |
| Dashboard | Python web server | On demand | Read-only view on `127.0.0.1:8081` |

### System overview

```mermaid
flowchart TB
    dev([Developer])

    subgraph GH["GitHub"]
        direction TB
        pr["Pull request or push to main"]
        ci["policy-check workflow<br/>conftest verify<br/>conftest test k8s/<br/>tests/ci-tests.sh"]
        pr --> ci
    end

    subgraph CL["kind cluster"]
        direction TB
        api["API server"]
        mut["Kyverno MutatingPolicy<br/>default-batch"]
        val["Kyverno ValidatingPolicy<br/>require-guardrails"]
        store[("Accepted objects")]
        web["kind-worker, pool=critical<br/>shop/web (nginx)"]
        batch["kind-worker2, pool=batch<br/>batch Jobs and audit CronJob"]
        ev["Events<br/>blocked requests"]
        rep["PolicyReports<br/>existing violations"]
        audit["platform/guardrails-audit<br/>report.py"]
        pvc[("PVC guardrails-reports<br/>CSV and JSON")]

        api --> mut --> val
        val -- "allowed" --> store
        store --> web
        store --> batch
        val -- "blocked" --> ev
        val -. "Audit results" .-> rep
        ev --> audit
        rep --> audit
        audit --> pvc
    end

    dash["Dashboard<br/>127.0.0.1:8081"]

    dev -- "git push" --> pr
    ci -- "pass or fail" --> dev
    dev -- "kubectl create / apply" --> api
    val -- "error message" --> dev
    ev --> dash
    rep --> dash

    classDef ci fill:#EFF5FF,stroke:#1D4ED8,color:#14213D
    classDef gate fill:#F5F3FF,stroke:#6D28D9,color:#14213D
    classDef node fill:#ECFDF8,stroke:#0F766E,color:#14213D
    classDef log fill:#F0FDF4,stroke:#15803D,color:#14213D
    class pr,ci ci
    class mut,val gate
    class web,batch node
    class ev,rep,audit,pvc,dash log
```

### Life of an admission request

```mermaid
sequenceDiagram
    autonumber
    actor U as Developer
    participant A as API server
    participant M as default-batch (mutate)
    participant V as require-guardrails (validate)
    participant C as Cluster

    U->>A: Create a workload
    opt Job or CronJob being created
        A->>M: Mutating webhook
        M-->>A: Add missing priority, nodeSelector and toleration
    end
    A->>V: Validating webhook
    alt All rules pass
        V-->>A: Allow
        A->>C: Save and schedule
        A-->>U: created
    else A rule fails in Deny mode
        V-->>A: Deny with R1, R2 or R3 message
        V->>C: Record a Kubernetes Event
        A-->>U: Error with the reason
    else A rule fails in Audit mode
        V-->>A: Allow
        A->>C: Save and schedule
        V->>C: Record the failure in a PolicyReport
    end
```

### Cluster layout

```mermaid
flowchart LR
    user([Browser or hey]) -- "localhost:8080" --> np["NodePort 30080"]

    subgraph K["kind cluster (Kubernetes v1.35.8)"]
        cp["control plane<br/>API server, scheduler"]
        subgraph W1["kind-worker | pool=critical | CPUs 0,1"]
            nginx["shop/web<br/>priority critical-web"]
        end
        subgraph W2["kind-worker2 | pool=batch | tainted | CPUs 2,3"]
            jobs["analytics Jobs<br/>priority batch-low"]
            aud["platform audit CronJob<br/>priority batch-low"]
        end
        cp --- W1
        cp --- W2
    end

    np --> nginx

    classDef web fill:#EFF5FF,stroke:#1D4ED8,color:#14213D
    classDef batch fill:#ECFDF8,stroke:#0F766E,color:#14213D
    class nginx web
    class jobs,aud batch
```

## Rules

| Rule | Requirement |
| --- | --- |
| **R1** | Every container and init container sets both CPU and memory limits. |
| **R2** | Every workload sets `priorityClassName` to `critical-web` or `batch-low`. |
| **R3** | Batch workloads use `nodeSelector: pool: batch` and tolerate `pool=batch:NoSchedule`. |

A workload counts as **batch** if it is a Job or CronJob, its Pod template has the label `tier: batch`, or it is a Pod created by a Job.

**Exempt namespaces:** `kube-system`, `kube-public`, `kube-node-lease`, `kyverno`, `local-path-storage`.

### Admission defaults

When a Job or CronJob is **created**, `default-batch` adds any of these that are missing: `priorityClassName: batch-low`, `nodeSelector.pool: batch` and the batch toleration. It keeps values you have already set and **never adds resource limits**.

### Priority classes

| Name | Value | Behaviour |
| --- | ---: | --- |
| `critical-web` | 100000 | May preempt lower-priority Pods |
| `batch-low` | 1000 | `preemptionPolicy: Never` |

### A compliant batch Job

```yaml
apiVersion: batch/v1
kind: Job
metadata:
  name: compliant-job
  namespace: analytics
spec:
  backoffLimit: 0
  template:
    metadata:
      labels:
        tier: batch
    spec:
      restartPolicy: Never
      priorityClassName: batch-low      # R2
      nodeSelector:
        pool: batch                     # R3: go to the batch node
      tolerations:
        - key: pool                     # R3: allowed on the batch node
          operator: Equal
          value: batch
          effect: NoSchedule
      containers:
        - name: stress
          image: local/stress-ng:1.0
          imagePullPolicy: IfNotPresent
          args: ["--cpu", "4", "--timeout", "600s"]
          resources:
            requests:
              cpu: "1"
              memory: 128Mi
            limits:                     # R1
              cpu: "1"
              memory: 256Mi
```

### Audit and Deny modes

`kyverno/require-guardrails.yaml` is written with `validationActions: [Audit]`. `make all` and `make kyverno-apply` switch it to **Deny**. Applying the YAML file by hand puts it back into Audit mode.

```bash
bash kyverno/set-mode.sh audit   # record violations, allow the request
bash kyverno/set-mode.sh deny    # reject violations
```

## Repository layout

| Path | Contents |
| --- | --- |
| [`.github/`](.github/) | CI workflow, code owners, hosted-check checklist |
| [`policy/`](policy/) | Rego rules and 21 unit tests |
| [`kyverno/`](kyverno/) | Admission policies, install and mode scripts, API notes |
| [`cluster/`](cluster/) | kind configuration, namespaces, priority classes, metrics-server |
| [`k8s/`](k8s/) | Web Deployment and Service |
| [`audit/`](audit/) | Report script, image, RBAC, CronJob |
| [`experiments/`](experiments/) | Load test, experiment runner, summary and chart |
| [`dashboard/`](dashboard/) | Read-only local dashboard |
| [`tests/`](tests/) | Fixtures and test scripts |
| [`results/`](results/) | Recorded measurements and test evidence |
| [`scripts/`](scripts/) | Setup helpers used by `make` |

## Prerequisites

- Docker Desktop (macOS), Docker in WSL2 (Windows) or Docker Engine (Linux), with **at least 4 CPUs and 8 GB of memory**
- kind 0.33.0, kubectl compatible with Kubernetes 1.35, Helm 3.19.5
- Git and GitHub CLI (`gh auth login`, needed for the hosted checks)
- Python 3.10 to 3.13
- Conftest 0.65.0, hey 0.1.4, jq, curl, Make

The lab uses the `kind-kind` context and local port 8080. Use a dedicated kind cluster.

## Quick start

```bash
git clone https://github.com/Abhi-LeftTheChat/k8s-guardrails.git
cd k8s-guardrails

make check                      # check the tools

python3 -m venv .venv
. .venv/bin/activate
python -m pip install -r audit/requirements.txt -r experiments/requirements.txt

make all                        # build the whole lab
make test-all                   # run the full test suite
```

Then open <http://127.0.0.1:8080/> for the web service.

`make all` runs these steps in order: create the cluster and metrics-server, build and load two images, install Kyverno, apply the policies in Deny mode, deploy the web service, and set up the audit job.

### Make targets

| Command | Purpose |
| --- | --- |
| `make help` | List all targets |
| `make check` | Check tools and Docker resources |
| `make up` / `make down` | Create or delete the cluster |
| `make metrics` | Install metrics-server |
| `make images` | Build and load the stress and audit images |
| `make web` | Deploy the web service |
| `make policy-test` | Run Rego tests and check `k8s/` |
| `make ci-test` | Check the good and bad fixtures |
| `make kyverno-install` | Install Kyverno (chart 3.10.0, app 1.20.0) |
| `make kyverno-apply` | Apply both policies in Deny mode |
| `make admission-test` | Run T3 to T6 |
| `make report` | Run the audit job once and print the report |
| `make experiment RUN=<name> JOB=<file>` | Measure one condition |
| `make summary` | Build the result table and chart |
| `make all` | Build everything |
| `make test-all` | Run local and GitHub checks |

`make down` also deletes the reports stored in the cluster volume.

## Try the guardrails

**1. A Deployment without a CPU limit is rejected**

```bash
kubectl --context kind-kind create --dry-run=server \
  -f tests/fixtures/bad/r1-no-cpu-limit.yaml
```

The request is denied with a message like:

```text
R1: Deployment/r1-no-cpu-limit requires CPU and memory limits on: nginx
```

**2. A Job without placement is completed automatically**

```bash
kubectl --context kind-kind create -f tests/fixtures/admission/job-no-placement.yaml
kubectl --context kind-kind -n analytics get job job-no-placement -o yaml
kubectl --context kind-kind -n analytics get pods -o wide
kubectl --context kind-kind -n analytics delete job job-no-placement
```

The saved Job has `batch-low`, the node selector and the toleration, and its Pod runs on `kind-worker2`.

**3. One greedy Job, two different answers**

`experiments/greedy-job.yaml` has no limits, priority or placement.

| Checkpoint | Result | Why |
| --- | --- | --- |
| Conftest | R1, R2 and R3 errors | It reads the file as written |
| Admission, Deny mode | R1 only | Mutation fills in priority and placement first |

## Audit reports and dashboard

`audit/report.py` collects failures from PolicyReports and blocked requests from Kubernetes Events, then maps each namespace to its `team` label.

| Namespace | Team |
| --- | --- |
| `shop` | web |
| `analytics` | data |
| `platform` | platform |

```bash
make report                      # run the report now
python -m dashboard              # live view at http://127.0.0.1:8081/
python -m dashboard --offline    # bundled sample data, no cluster needed
```

The audit ServiceAccount can only get and list namespaces, Events and PolicyReports. Events expire after about an hour, so each report is a snapshot and not a permanent history. See [denial reporting](audit/DENIED-NOTES.md).

## Verification

| Test | Expected result | Outcome |
| --- | --- | --- |
| T1 | A Deployment without limits fails the GitHub `conftest` job with R1 | Passes locally, hosted check pending |
| T2 / Run B | The greedy Job fails the GitHub `conftest` job with R1, R2 and R3 | Passes locally, hosted check pending |
| T3 | The API server denies a Deployment without a CPU limit | Pass |
| T4 | Job and CronJob templates receive missing defaults | Pass |
| T5 | The compliant Job runs on `kind-worker2` | Pass |
| T6 | The restarted web Pod runs on `kind-worker` and responds | Pass |
| T7 | The audit report attributes a violation to team `data` | Pass |

Recorded output is in [functional tests](results/functional-tests.md). The GitHub setup steps are in the [hosted-checks list](.github/hosted-checks.md).

Run parts of the suite on their own:

```bash
make policy-test
make ci-test
make admission-test
python -m pytest -q
bash tests/admission-tests.sh C    # greedy Job at admission
```

## Experiment

hey sends 50 concurrent requests to the web service for 60 seconds, three times per condition. Values are medians.

| Condition | p95 (ms) | p99 (ms) | Requests / sec | p95 vs Baseline |
| --- | ---: | ---: | ---: | ---: |
| Baseline | 16.2 | 25.4 | 8,607 | +0.0% |
| Greedy job | 26.9 | 46.8 | 4,282 | +66.0% |
| Compliant job | 12.7 | 23.1 | 11,896 | -21.6% |

```mermaid
xychart-beta
    title "Latency in ms (lower is better) — p95 (first bar) vs p99 (second bar)"
    x-axis ["Baseline", "Greedy job", "Compliant job"]
    y-axis "Latency (ms)" 0 --> 50
    bar [16.2, 26.9, 12.7]
    bar [25.4, 46.8, 23.1]
```

```mermaid
xychart-beta
    title "Requests per second (higher is better)"
    x-axis ["Baseline", "Greedy job", "Compliant job"]
    y-axis "Requests / sec" 0 --> 14000
    bar [8607, 4282, 11896]
```

**What this shows:** compared with the greedy job, the compliant job lowered p95 latency by 52.8% (26.9 ms → 12.7 ms), lowered p99 latency by 50.6% (46.8 ms → 23.1 ms), and increased throughput by 2.78x (4,282 → 11,896 req/s).

To repeat the comparison, move `results/runs.csv` aside first so old and new runs are not mixed:

```bash
bash experiments/compare.sh
```

See the [experiment protocol](experiments/README.md) for conditions and versions.

## Limitations

- **Single machine.** All nodes share one Docker VM, kernel, caches and storage with the load generator. Treat latency numbers as comparisons within this lab.
- **Kyverno outage.** With the admission controller scaled to zero, a non-compliant server-side dry run was accepted. The recorded note attributes this to the workload webhooks being absent during the scale-down. See [failure behaviour](results/failure-behaviour.md).
- **Priority is self-declared.** A batch Job can set `critical-web` and still pass.
- **No upper bound on limits.** R1 requires limits but does not cap their size.
- **Batch detection depends on kind or label.** Heavy work in a Deployment without `tier: batch` is not checked by R3.
- **Rules exist twice.** Rego and CEL versions must be kept in step.
- **Events expire** after about an hour by default.
- The metrics-server insecure TLS flag is for this local kind lab only.
- Report files stay on the volume until the lab is deleted.

## Troubleshooting

| Problem | What to check |
| --- | --- |
| `make check` fails | Install the listed tool; confirm Docker is running with 4+ CPUs |
| Port 8080 is busy | Stop the other program before `make all` |
| Bad workloads are accepted | Run `make kyverno-apply` to return to Deny mode |
| `kubectl top` shows no metrics | Wait a minute, then run `make metrics` |
| `make test-all` fails only on T1 and T2 | Run `gh auth login`, then push the test branches and open the pull requests |
| Dashboard shows recorded data | Confirm the `kind-kind` cluster is running and the virtual environment is active |
