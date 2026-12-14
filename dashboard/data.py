"""Read guardrails data from the lab and from recorded experiment files."""

from __future__ import annotations

import csv
import json
import math
import subprocess
from datetime import datetime, timezone
from pathlib import Path
from statistics import median

from audit.report import read_cluster

ROOT = Path(__file__).resolve().parents[1]
SCENARIOS = {"baseline": "Baseline", "A": "Greedy job", "D": "Compliant job"}
METRICS = ("p95_ms", "p99_ms", "requests_per_sec", "error_pct")


def cluster_resource(*args: str) -> dict:
    result = subprocess.run(
        ["kubectl", "--context", "kind-kind", "--request-timeout=4s",
         "get", *args, "-o", "json"],
        capture_output=True, check=True, text=True, timeout=6,
    )
    return json.loads(result.stdout)


def live_status() -> dict:
    cluster_nodes = cluster_resource("nodes")
    policy = cluster_resource("validatingpolicy", "require-guardrails")
    nodes = []
    for node in cluster_nodes["items"]:
        metadata = node["metadata"]
        labels = metadata.get("labels", {})
        nodes.append({
            "name": metadata["name"],
            "pool": labels.get("pool", "control plane"),
            "ready": any(
                condition.get("type") == "Ready" and condition.get("status") == "True"
                for condition in node.get("status", {}).get("conditions", [])
            ),
        })
    return {"nodes": nodes, "mode": ", ".join(policy["spec"]["validationActions"])}


def audit_data(offline: bool) -> tuple[dict, dict]:
    if offline:
        reason = "Recorded data selected"
    else:
        try:
            from kubernetes.client.exceptions import ApiException
            from kubernetes.config.config_exception import ConfigException
            from urllib3.exceptions import HTTPError
        except ImportError:
            reason = "Python Kubernetes client unavailable"
        else:
            try:
                status = live_status()
                violations, denied = read_cluster("kind-kind")
                return status, {
                    "source": "live", "at": datetime.now(timezone.utc).isoformat(),
                    "violations": violations, "denied": denied,
                }
            except (OSError, subprocess.SubprocessError, ApiException, ConfigException, HTTPError):
                reason = "Local cluster or audit data unavailable"
    snapshot = json.loads((ROOT / "dashboard/recorded-audit.json").read_text(encoding="utf-8"))
    return {"nodes": [], "mode": None}, {
        "source": "recorded", "reason": reason,
        "at": max((event.get("time", "") for event in snapshot["denied"]), default=""),
        "violations": snapshot["violations"], "denied": snapshot["denied"],
    }


def benchmark_timestamp(value: str | None) -> str:
    try:
        time = datetime.fromisoformat((value or "").replace("Z", "+00:00"))
    except ValueError:
        return ""
    if time.tzinfo is None:
        time = time.replace(tzinfo=timezone.utc)
    return time.astimezone(timezone.utc).isoformat(timespec="microseconds")


def benchmark_data(path: Path) -> list[dict]:
    if not path.exists():
        return []
    samples: dict[str, list[dict]] = {key: [] for key in SCENARIOS}
    with path.open(encoding="utf-8", newline="") as file:
        for row in csv.DictReader(file):
            if row.get("run") not in samples:
                continue
            try:
                sample = {metric: float(row[metric]) for metric in METRICS}
            except (TypeError, ValueError, KeyError):
                continue
            if not all(math.isfinite(value) and value >= 0 for value in sample.values()):
                continue
            samples[row["run"]].append({
                **sample, "node": row.get("job_node", "none"),
                "recorded_at": benchmark_timestamp(row.get("timestamp")),
            })
    return [
        {"key": key, "label": label, "samples": len(rows),
         "nodes": sorted({sample["node"] for sample in rows if sample["node"] != "none"}),
         "recorded_from": min((sample["recorded_at"] for sample in rows if sample["recorded_at"]), default=""),
         "recorded_to": max(sample["recorded_at"] for sample in rows),
         **{metric: median(sample[metric] for sample in rows) for metric in METRICS}}
        for key, label in SCENARIOS.items()
        if (rows := samples[key])
    ]


def dashboard_data(offline: bool, benchmark_file: Path | None = None,
                   demo_status: Path | None = None) -> dict:
    cluster, audit = audit_data(offline)
    demo = None
    if demo_status and demo_status.is_file():
        with demo_status.open(encoding="utf-8") as file:
            demo = json.load(file)
    return {
        "cluster": cluster, "audit": audit, "demo": demo,
        "benchmarks": benchmark_data(benchmark_file or ROOT / "results/runs.csv"),
    }
