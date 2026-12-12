package main

import rego.v1

exempt_namespaces := {"kube-system", "kube-public", "kube-node-lease", "kyverno", "local-path-storage"}
template_kinds := {"Deployment", "StatefulSet", "DaemonSet", "ReplicaSet", "Job"}
priorities := {"critical-web", "batch-low"}
limit_fields := {"cpu", "memory"}

pod_template(doc) := doc if doc.kind == "Pod"
pod_template(doc) := doc.spec.template if doc.kind in template_kinds
pod_template(doc) := doc.spec.jobTemplate.spec.template if doc.kind == "CronJob"

template := result if {
    is_object(input)
    not object.get(input, ["metadata", "namespace"], "default") in exempt_namespaces
    result := pod_template(input)
}

pod_spec := template.spec
workload := sprintf("%s/%s", [input.kind, object.get(input, ["metadata", "name"], "<unnamed>")])
priority := object.get(pod_spec, "priorityClassName", "")

containers := array.concat(
    object.get(pod_spec, "containers", []),
    object.get(pod_spec, "initContainers", []),
)

deny contains msg if {
    some container in containers
    some field in limit_fields
    object.get(container, ["resources", "limits", field], null) == null
    msg := sprintf("R1: %s container %s has no %s limit", [workload, container.name, field])
}

deny contains msg if {
    priority == ""
    msg := sprintf("R2: %s has no priorityClassName", [workload])
}

deny contains msg if {
    priority != ""
    not priority in priorities
    msg := sprintf("R2: %s uses unknown priorityClassName %v", [workload, priority])
}

is_batch if input.kind in {"Job", "CronJob"}
is_batch if object.get(template, ["metadata", "labels", "tier"], "") == "batch"
is_batch if {
    input.kind == "Pod"
    "batch.kubernetes.io/job-name" in object.keys(object.get(template, ["metadata", "labels"], {}))
}

batch_operator(t) if {
    object.get(t, "operator", "Equal") == "Equal"
    object.get(t, "value", "") == "batch"
}

batch_operator(t) if {
    t.operator == "Exists"
    object.get(t, "value", "") == ""
}

has_batch_toleration if {
    some t in object.get(pod_spec, "tolerations", [])
    t.key == "pool"
    t.effect == "NoSchedule"
    batch_operator(t)
}

deny contains msg if {
    is_batch
    object.get(pod_spec, ["nodeSelector", "pool"], "") != "batch"
    msg := sprintf("R3: %s is batch but has no nodeSelector pool=batch", [workload])
}

deny contains msg if {
    is_batch
    pod_spec
    not has_batch_toleration
    msg := sprintf("R3: %s is batch but does not tolerate pool=batch:NoSchedule", [workload])
}
