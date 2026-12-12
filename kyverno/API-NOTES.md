# Kyverno policy API

The pinned Helm chart is 3.10.0 and its app version is v1.20.0. The running kind cluster served `ValidatingPolicy` and `MutatingPolicy` at `policies.kyverno.io/v1`, confirmed by API discovery and `kubectl explain`.

| Field | Use |
| --- | --- |
| `matchConstraints` | Select namespaced Kubernetes workloads by group, version, resource and operation. Filter exempt names using the namespace name label. |
| `matchConditions` | Optional named CEL predicates evaluated after resource matching. |
| `variables` | Named CEL expressions. Earlier variables can be referenced as `variables.<name>`. |
| `validations` | CEL expressions with static `message` or dynamic `messageExpression`. |
| `validationActions` | Validating policy actions are `Deny`, `Audit`, and `Warn`. This project switches between Audit and Deny. |
| `mutations` | CEL patches using `patchType: JSONPatch` or `ApplyConfiguration`. The lab uses JSON Patch to append and preserve existing placement fields. |
| `autogen` | Optional Pod controller or native Kubernetes admission policy generation. The lab lists each controller directly and disables native validating policy generation. |
| `failurePolicy`, `webhookConfiguration` | The lab uses `Fail` and a 10-second timeout on both policies. |

Inspect the served schema with these commands.

```bash
kubectl --context kind-kind api-resources --api-group=policies.kyverno.io
kubectl --context kind-kind explain validatingpolicy.spec --api-version=policies.kyverno.io/v1
kubectl --context kind-kind explain mutatingpolicy.spec --api-version=policies.kyverno.io/v1
```

See the published [ValidatingPolicy reference](https://kyverno.io/docs/policy-types/validating-policy/) and [MutatingPolicy reference](https://kyverno.io/docs/policy-types/mutating-policy/).
