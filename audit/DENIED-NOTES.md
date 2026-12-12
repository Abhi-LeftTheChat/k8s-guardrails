# Denied admission requests

PolicyReports describe existing resources. When Kyverno blocks a create request, its admission controller emits a Kubernetes Event about the policy, with a related reference to the attempted resource. The reporter lists `events.k8s.io/v1` Events and keeps those with reporting controller `kyverno-admission`, reason `PolicyViolation`, and action `Resource Blocked`. The team comes from the related resource's namespace, since events about cluster-scoped policies can be stored in `default`.

Inspect an Event after running T3.

```bash
kubectl --context kind-kind get events.events.k8s.io -A -o json |
  jq '.items[] | select(.reportingController == "kyverno-admission"
    and .action == "Resource Blocked") | {regarding, related, eventTime, note}'
```

Events expire after about an hour with the default API server Event TTL. The hourly job captures recent Events still present when it runs and can include overlapping records. The report counts Event occurrences and can include separate entries for violations from one request. Admission metrics are useful for aggregate counts. Events retain the per-resource reference needed to attribute a denial to a team.

The Event shape follows [Kyverno's v1.20 event builder](https://github.com/kyverno/kyverno/blob/v1.20.0/pkg/event/events.go). See the [Policy Reports guide](https://kyverno.io/docs/guides/reports/) for report retention behavior.

## Observed test denial

```json
{
  "count": 1,
  "message": "Deployment shop/t3-1797083637-2326: [validation] fail (blocked); R1: Deployment/t3-1797083637-2326 requires CPU and memory limits on: nginx",
  "namespace": "shop",
  "policy": "require-guardrails",
  "resource_kind": "Deployment",
  "resource_name": "t3-1797083637-2326",
  "team": "web",
  "time": "2026-12-12T13:53:57.675465+00:00"
}
```

The lab also emitted blocked Events for denied server-side dry runs. The event export includes those attempts.

## Observed metrics

The admission metrics endpoint exposed `kyverno_admission_requests_total`, `kyverno_admission_review_duration_seconds`, and `kyverno_validating_policy_results_total`. The report uses Events for the attempted resource name, namespace, and timestamp.
