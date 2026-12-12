# Functional test evidence

Measured on the local kind lab. The two pull-request manifests were also tested using the same Conftest command as the GitHub workflow.

| Test | Input | Expected | Observed | Result |
| --- | --- | --- | --- | --- |
| T1 | `test/t1-no-limits` | CI rejects a Deployment without limits | Local Conftest exited 1 with both R1 messages | Local pass, hosted check pending |
| T2 / Run B | `test/t2-run-b` | CI rejects the greedy Job | Local Conftest exited 1 with R1, R2, and R3 messages | Local pass, hosted check pending |
| T3 | Deployment without CPU limit | Admission rejects the request with R1 | The webhook denied the Deployment with an R1 message | Pass |
| T4 | Job and CronJob missing placement | Add defaults and run the Job on the batch worker | Job became Ready on kind-worker2. CronJob dry run added placement and retained its explicit priority and other fields | Pass |
| T5 | Compliant Job | Admit and place on the batch worker | Job became Ready on kind-worker2 | Pass |
| T6 | Web Deployment restart | Admit a Ready Pod on the critical worker | Replacement Pod became Ready on kind-worker and the NodePort responded | Pass |
| Run C | Greedy Job with mutation and Deny enabled | Deny for missing limits after defaults are applied | Webhook denied the Job with R1 as the only rule code | Pass |
| T7 | Audit-mode Pod without limits and priority | Attribute the PolicyReport to team data | CronJob JSON listed the Pod under analytics and team data, then the fixture was removed and Deny was restored | Pass |

## Local CI output

```text
R1: Deployment/t1-no-limits container nginx has no cpu limit
R1: Deployment/t1-no-limits container nginx has no memory limit
R1: Job/greedy-job container stress has no cpu limit
R1: Job/greedy-job container stress has no memory limit
R2: Job/greedy-job has no priorityClassName
R3: Job/greedy-job is batch but does not tolerate pool=batch:NoSchedule
R3: Job/greedy-job is batch but has no nodeSelector pool=batch
```

## Live cluster output

```text
Error from server: error when creating "STDIN": admission webhook "vpol.validate.kyverno.svc-fail-finegrained-require-guardrails" denied the request: Policy require-guardrails failed: R1: Deployment/t3-1797083686-28560 requires CPU and memory limits on: nginx
PASS T3 reject missing CPU limit
PASS T4 default Job placement and keep it on the batch worker
PASS T5 admit compliant Job on the batch worker
PASS T6 admit the restarted web Pod on the critical worker
Error from server: error when creating "STDIN": admission webhook "vpol.validate.kyverno.svc-fail-finegrained-require-guardrails" denied the request: Policy require-guardrails failed: R1: Deployment/t3-1797083698-20750 requires CPU and memory limits on: nginx
PASS T3 reject missing CPU limit
PASS T4 default Job placement and keep it on the batch worker
PASS T5 admit compliant Job on the batch worker
PASS T6 admit the restarted web Pod on the critical worker
Error from server: error when creating "STDIN": admission webhook "vpol.validate.kyverno.svc-fail-finegrained-require-guardrails" denied the request: Policy require-guardrails failed: R1: Job/run-c-1797083709-3854 requires CPU and memory limits on: stress
PASS C reject greedy Job after placement defaults
```

The hourly Job template successfully ran on kind-worker2. Its JSON identified `t7-violator-1797083724-18817` under team `data`. The ServiceAccount can list namespaces, PolicyReports, and Events. Kubernetes denied its requests to list Secrets and delete Pods.

## Fresh clone verification

A new local clone rebuilt the kind cluster with `make all` in 5m5.757s. All three nodes reached Ready. The web service returned HTTP 200, both Kyverno policies reported Ready, and two audit Jobs completed with a bound PVC. `make test-all` ran all local checks and returned a nonzero exit because the GitHub CLI requires authentication for the two hosted checks.

```text
Test                   Result
Rego unit tests        PASS
CI fixtures            PASS
T3                     PASS
T4                     PASS
T5                     PASS
T6                     PASS
Python unit tests      PASS
Audit Job              PASS
T7                     PASS
T1 (GitHub)            FAIL
T2 (GitHub)            FAIL
```
