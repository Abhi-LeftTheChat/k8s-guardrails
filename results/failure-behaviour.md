# Kyverno webhook outage

The lab failed open for this request. Admission accepted the server-side dry run during the outage.

The workload validation and mutation webhooks had `failurePolicy: Fail` and a 10-second timeout before the scale-down. While the controller was starting again, the workload-specific webhook registrations were absent. Kubernetes applies the failure policy and timeout to matching registered webhooks. The successful probe shows that this graceful scale-down left a gap in enforcement.

## Observed configuration

```text
ValidatingWebhookConfiguration kyverno-svc.kyverno.svc: failurePolicy=Fail, timeout=10s
ValidatingWebhookConfiguration kyverno-cleanup-controller.kyverno.svc: failurePolicy=Fail, timeout=10s
ValidatingWebhookConfiguration kyverno-svc.kyverno.svc: failurePolicy=Fail, timeout=10s
ValidatingWebhookConfiguration kyverno-svc.kyverno.svc: failurePolicy=Fail, timeout=10s
ValidatingWebhookConfiguration validate-policy.kyverno.svc: failurePolicy=Fail, timeout=10s
ValidatingWebhookConfiguration protect-generation-labels.kyverno.svc: failurePolicy=Fail, timeout=10s
ValidatingWebhookConfiguration vpol.validate.kyverno.svc-fail-finegrained-require-guardrails: failurePolicy=Fail, timeout=10s
ValidatingWebhookConfiguration kyverno-cleanup-controller.kyverno.svc: failurePolicy=Ignore, timeout=10s
MutatingWebhookConfiguration mutate-policy.kyverno.svc: failurePolicy=Fail, timeout=10s
MutatingWebhookConfiguration mpol.validate.kyverno.svc-fail-finegrained-default-batch: failurePolicy=Fail, timeout=10s
MutatingWebhookConfiguration monitor-webhooks.kyverno.svc: failurePolicy=Ignore, timeout=10s
```

## Probe output

```text
deployment.apps/r1-no-cpu-limit created (server dry run)
```

Restored 1 admission-controller replica(s). T3 through T6 passed after recovery.
