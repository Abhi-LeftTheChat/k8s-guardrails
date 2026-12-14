"""Measure one experiment condition on the local shared cluster."""

from __future__ import annotations

import argparse
import csv
import fcntl
import json
import os
import re
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path
from statistics import median

from experiments.load import LABEL_PATTERN, run_load

HEADER = (
    "run", "rep", "timestamp", "requests_per_sec", "p95_ms", "p99_ms",
    "error_pct", "job_node", "job_cpu_m",
)
KUBECTL = ("kubectl", "--context", "kind-kind")
CPU_QUANTITY = re.compile(r"([0-9]+(?:\.[0-9]+)?)(m?)")


def kubectl(*args: str, input_text: str | None = None, check: bool = True):
    return subprocess.run(
        [*KUBECTL, *args], input=input_text, check=check, capture_output=True, text=True,
    )


class ExperimentJob:
    def __init__(self, manifest: Path):
        rendered = kubectl("create", "--dry-run=client", "-f", str(manifest), "-o", "json")
        job = json.loads(rendered.stdout)
        if job.get("kind") != "Job" or job["metadata"].get("namespace") != "analytics":
            raise ValueError("experiment requires one Job manifest in analytics")
        self.name = job["metadata"]["name"]
        self.manifest = manifest
        self.created = False
        self.namespace = ("-n", "analytics")

    def start(self) -> None:
        kubectl(*self.namespace, "delete", "job", self.name, "--ignore-not-found", "--timeout=60s")
        result = kubectl(*self.namespace, "create", "-f", str(self.manifest), check=False)
        if result.returncode:
            if "denied the request" in result.stderr:
                print(result.stderr.strip(), file=sys.stderr)
                return
            result.check_returncode()
        self.created = True
        deadline = time.monotonic() + 60
        while time.monotonic() < deadline:
            if self.running_pod():
                return
            time.sleep(2)
        print(f"{self.name} has no running Pod after 60 seconds", file=sys.stderr)

    def running_pod(self) -> dict | None:
        if not self.created:
            return None
        result = kubectl(*self.namespace, "get", "pods", "-l", f"job-name={self.name}", "-o", "json")
        pods = json.loads(result.stdout)["items"]
        for pod in pods:
            phase = pod.get("status", {}).get("phase")
            if phase == "Running":
                return pod
            if phase == "Failed":
                logs = kubectl(*self.namespace, "logs", pod["metadata"]["name"], check=False)
                raise ValueError(f"{self.name} failed: {(logs.stdout or logs.stderr).strip()}")
        return None

    def sample(self) -> tuple[str, int | str]:
        pod = self.running_pod()
        if pod is None:
            return "none", "none"
        pod_name = pod["metadata"]["name"]
        node = pod["spec"]["nodeName"]
        result = kubectl(*self.namespace, "top", "pod", pod_name, "--no-headers", check=False)
        if result.returncode:
            # A short demo can finish before metrics-server reports a new Pod.
            if "(NotFound)" not in result.stderr:
                print(result.stderr.strip(), file=sys.stderr)
            return node, "none"
        _, cpu, _ = result.stdout.split()
        match = CPU_QUANTITY.fullmatch(cpu)
        if not match:
            raise ValueError(f"unrecognised kubectl CPU quantity: {cpu}")
        return node, round(float(match[1]) * (1 if match[2] else 1000))

    def cleanup(self) -> None:
        if self.created:
            kubectl(*self.namespace, "delete", "job", self.name, "--ignore-not-found", "--timeout=60s")


def measure(label: str, manifest: Path | None, seconds: int, output_dir: Path = Path("results"),
            warmup: int = 15) -> None:
    if not LABEL_PATTERN.fullmatch(label) or not 1 <= seconds <= 160:
        raise ValueError("provide a valid run name and a duration between 1 and 160 seconds")
    if not 0 <= warmup <= 60:
        raise ValueError("warmup must be between 0 and 60 seconds")
    raw = output_dir / "raw"
    raw.mkdir(parents=True, exist_ok=True)
    locks = Path("results/raw")
    locks.mkdir(parents=True, exist_ok=True)
    with (locks / "experiment.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise ValueError("an experiment is already running") from exc
        job = ExperimentJob(manifest) if manifest else None
        rows = []
        try:
            if job:
                job.start()
            time.sleep(warmup)
            for rep in range(1, 4):
                timestamp = datetime.now(timezone.utc).isoformat(timespec="seconds")
                metrics = run_load(label, seconds, raw)
                node, cpu = job.sample() if job else ("none", "none")
                rows.append((label, rep, timestamp, *metrics.csv_values(), node, cpu))
                print(f"{label} repetition {rep}: p95 {metrics.p95_ms:.3f} ms, "
                      f"p99 {metrics.p99_ms:.3f} ms, node {node}", flush=True)
        finally:
            if job:
                job.cleanup()
        path = output_dir / "runs.csv"
        with path.open("a+", newline="", encoding="utf-8") as file:
            file.seek(0)
            existing = next(csv.reader(file), None)
            if existing and tuple(existing) != HEADER:
                raise ValueError(f"unexpected CSV header in {path}")
            writer = csv.writer(file, lineterminator="\n")
            if not existing:
                writer.writerow(HEADER)
            writer.writerows(rows)
        print(f"{label}: median p95 {median(float(row[4]) for row in rows):.3f} ms, "
              f"median p99 {median(float(row[5]) for row in rows):.3f} ms")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run")
    parser.add_argument("job", nargs="?")
    parser.add_argument("--seconds", type=int, default=os.environ.get("LOAD_SECONDS") or "60")
    parser.add_argument("--output-dir", type=Path, default=Path("results"))
    parser.add_argument("--warmup", type=int, default=15)
    args = parser.parse_args()
    try:
        measure(args.run, Path(args.job) if args.job else None, args.seconds, args.output_dir, args.warmup)
    except subprocess.CalledProcessError as exc:
        parser.exit(1, (exc.stderr or str(exc)).rstrip() + "\n")
    except (OSError, ValueError) as exc:
        parser.exit(1, f"{exc}\n")


if __name__ == "__main__":
    main()
