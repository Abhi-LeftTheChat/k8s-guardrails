package main

import rego.v1

web_spec := {
    "priorityClassName": "critical-web",
    "containers": [{"name": "app", "resources": {"limits": {"cpu": "1", "memory": "256Mi"}}}],
}
batch_spec := object.union(web_spec, {
    "priorityClassName": "batch-low",
    "nodeSelector": {"pool": "batch"},
    "tolerations": [{"key": "pool", "value": "batch", "effect": "NoSchedule"}],
})

deployment(spec) := {
    "kind": "Deployment",
    "metadata": {"name": "sample"},
    "spec": {"template": {"spec": spec}},
}
job(spec) := {
    "kind": "Job",
    "metadata": {"name": "sample"},
    "spec": {"template": {"spec": spec}},
}
cronjob(spec) := {
    "kind": "CronJob",
    "metadata": {"name": "sample"},
    "spec": {"jobTemplate": {"spec": {"template": {"spec": spec}}}},
}
with_limits(limits) := object.union(web_spec, {
    "containers": [{"name": "app", "resources": {"limits": limits}}],
})
exempt_pod := {"kind": "Pod", "metadata": {"namespace": "kube-system"}, "spec": {
    "containers": [{"name": "app"}],
}}

test_compliant_deployment if deny == set() with input as deployment(web_spec)
test_missing_cpu if {
    deny == {"R1: Deployment/sample container app has no cpu limit"}
        with input as deployment(with_limits({"memory": "256Mi"}))
}
test_missing_memory if {
    deny == {"R1: Deployment/sample container app has no memory limit"}
        with input as deployment(with_limits({"cpu": "1"}))
}
test_missing_init_limits if {
    spec := object.union(web_spec, {"initContainers": [{"name": "init"}]})
    deny == {"R1: Deployment/sample container init has no cpu limit",
        "R1: Deployment/sample container init has no memory limit"} with input as deployment(spec)
}
test_cronjob_missing_limits if {
    spec := object.union(batch_spec, {"containers": [{"name": "app"}]})
    deny == {"R1: CronJob/sample container app has no cpu limit",
        "R1: CronJob/sample container app has no memory limit"} with input as cronjob(spec)
}
test_r1_exemption if deny == set() with input as exempt_pod
test_service if deny == set() with input as {"kind": "Service", "spec": {}}

test_missing_priority if {
    deny == {"R2: Deployment/sample has no priorityClassName"}
        with input as deployment(object.remove(web_spec, {"priorityClassName"}))
}
test_unknown_priority if {
    deny == {"R2: Deployment/sample uses unknown priorityClassName other"}
        with input as deployment(object.union(web_spec, {"priorityClassName": "other"}))
}
test_critical_priority if deny == set() with input as deployment(web_spec)
test_batch_priority if {
    deny == set() with input as deployment(object.union(web_spec, {"priorityClassName": "batch-low"}))
}
test_r2_exemption if deny == set() with input as exempt_pod

test_job_missing_selector if {
    deny == {"R3: Job/sample is batch but has no nodeSelector pool=batch"}
        with input as job(object.remove(batch_spec, {"nodeSelector"}))
}
test_job_missing_toleration if {
    deny == {"R3: Job/sample is batch but does not tolerate pool=batch:NoSchedule"}
        with input as job(object.remove(batch_spec, {"tolerations"}))
}
test_job_exists_toleration if {
    spec := object.union(batch_spec, {
        "tolerations": [{"key": "pool", "operator": "Exists", "effect": "NoSchedule"}],
    })
    deny == set() with input as job(spec)
}
test_job_exists_toleration_with_value_denied if {
    spec := object.union(batch_spec, {
        "tolerations": [{"key": "pool", "operator": "Exists", "value": "batch", "effect": "NoSchedule"}],
    })
    deny == {"R3: Job/sample is batch but does not tolerate pool=batch:NoSchedule"}
        with input as job(spec)
}
test_batch_deployment if {
    spec := object.remove(batch_spec, {"nodeSelector"})
    doc := object.union(deployment(spec), {"spec": {"template": {"metadata": {"labels": {"tier": "batch"}}}}})
    deny == {"R3: Deployment/sample is batch but has no nodeSelector pool=batch"} with input as doc
}
test_regular_deployment if deny == set() with input as deployment(web_spec)
test_valid_cronjob if deny == set() with input as cronjob(batch_spec)
test_valid_job if deny == set() with input as job(batch_spec)
test_job_pod_label if {
    doc := {"kind": "Pod", "metadata": {"name": "sample", "labels": {"batch.kubernetes.io/job-name": "job"}},
        "spec": object.remove(batch_spec, {"nodeSelector"})}
    deny == {"R3: Pod/sample is batch but has no nodeSelector pool=batch"} with input as doc
}
