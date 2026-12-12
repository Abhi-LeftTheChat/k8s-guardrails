# Audit-mode review

Kyverno 1.20.0 admitted the intentionally noncompliant Job while validation ran in Audit mode and batch mutation was suspended. These are all failed results in the captured PolicyReports.

| Namespace | Resource | Assessment |
| --- | --- | --- |
| analytics | `Job/greedy-job` | Real violation. Missing limits, priority, and batch placement. |
| analytics | `Pod/greedy-job-2245n` | Real violation. Missing limits, priority, and batch placement. |

No failures appeared for the web workloads or infrastructure namespaces. The captured web Deployment, ReplicaSet, and Pod each passed. The greedy Job and its Pod were deleted after inspection.

## PolicyReport messages

```text
R1: Job/greedy-job requires CPU and memory limits on: stress | R2: Job/greedy-job requires priorityClassName critical-web or batch-low | R3: Job/greedy-job is batch and requires nodeSelector pool=batch and a pool=batch:NoSchedule toleration
R1: Pod/greedy-job-2245n requires CPU and memory limits on: stress | R2: Pod/greedy-job-2245n requires priorityClassName critical-web or batch-low | R3: Pod/greedy-job-2245n is batch and requires nodeSelector pool=batch and a pool=batch:NoSchedule toleration
```
