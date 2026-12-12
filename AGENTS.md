# Project: Policy-as-Code Guardrails for Shared Kubernetes Clusters

Goal: stop non-compliant workloads on a shared multi-team cluster. Rules are checked in CI (Conftest/Rego) and enforced at admission (Kyverno 1.20).

## Rules

R1: every container and initContainer sets both cpu and memory limits.
R2: every workload sets priorityClassName (critical-web or batch-low).
R3: batch workloads (Job, CronJob, or pod template label tier=batch) use nodeSelector pool=batch and tolerate the taint pool=batch:NoSchedule.
Admission defaults: Jobs and CronJobs without priorityClassName get batch-low, plus the batch nodeSelector and toleration. Limits are never defaulted.
Exempt namespaces: kube-system, kube-public, kube-node-lease, kyverno, local-path-storage.

## Cluster

kind cluster named kind: one control plane and two workers. kind-worker has label pool=critical.
kind-worker2 has label pool=batch and taint pool=batch:NoSchedule.
Namespaces: shop (label team=web), analytics (label team=data), platform (label team=platform).
PriorityClasses: critical-web (100000), batch-low (1000, preemptionPolicy Never).
Kyverno policy apiVersion: policies.kyverno.io/v1

## Layout

cluster/ k8s/ policy/ kyverno/ audit/ experiments/ tests/ scripts/ results/ .github/workflows/

## Working rules for the agent

- Do only what the current step asks. Do not refactor earlier steps unless asked.
- Pin every version (images, Helm charts, tools). Never use latest.
- Shell scripts use bash with set -euo pipefail and run from the repository root.
- Rego uses Rego v1 syntax (deny contains msg if ...).
- Kyverno: use ValidatingPolicy and MutatingPolicy. Never write ClusterPolicy.
- After each change, run the relevant check and show its output.
- Never edit or weaken a test to make it pass.
