"""Run hey on the local web service and parse its summary."""

from __future__ import annotations

import argparse
import csv
import re
import subprocess
import sys
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path

WEB_URL = "http://localhost:8080/"
LABEL_PATTERN = re.compile(r"[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}")
NUMBER = r"(\d+(?:\.\d+)?)"


@dataclass(frozen=True)
class LoadMetrics:
    requests_per_sec: float
    p95_ms: float
    p99_ms: float
    error_pct: float

    def csv_values(self) -> tuple[str, ...]:
        return tuple(f"{value:.3f}" for value in (
            self.requests_per_sec, self.p95_ms, self.p99_ms, self.error_pct,
        ))


def parse_hey(output: str) -> LoadMetrics:
    sections: dict[str, list[str]] = {}
    section = ""
    for line in output.splitlines():
        if line and not line[0].isspace() and line.endswith(":"):
            section = line[:-1]
        else:
            sections.setdefault(section, []).append(line.strip())

    def get_number(pattern: str, lines: list[str], metric: str) -> float:
        match = re.search(pattern, "\n".join(lines), flags=re.MULTILINE)
        if not match:
            raise ValueError(f"hey output is missing {metric}")
        return float(match[1])

    rate = get_number(r"Requests/sec:\s*" + NUMBER, sections.get("Summary", []), "request rate")
    latencies = sections.get("Latency distribution", [])
    p95 = get_number(r"^95% in\s+" + NUMBER + r"\s+secs", latencies, "p95")
    p99 = get_number(r"^99% in\s+" + NUMBER + r"\s+secs", latencies, "p99")
    status_counts = [
        (int(code), int(count))
        for code, count in re.findall(
            r"^\[(\d+)\]\s+(\d+)\s+responses?$",
            "\n".join(sections.get("Status code distribution", [])), re.MULTILINE,
        )
    ]
    request_errors = sum(map(int, re.findall(
        r"^\[(\d+)\]\s+", "\n".join(sections.get("Error distribution", [])), re.MULTILINE,
    )))
    responses = sum(count for _, count in status_counts)
    if responses == 0:
        raise ValueError("hey output has no HTTP responses")
    errors = request_errors + sum(count for code, count in status_counts if code != 200)
    return LoadMetrics(rate, p95 * 1000, p99 * 1000, 100 * errors / (responses + request_errors))


def run_load(label: str, seconds: int, directory: Path = Path("results/raw")) -> LoadMetrics:
    if not LABEL_PATTERN.fullmatch(label):
        raise ValueError("label must use up to 64 letters, digits, underscores or hyphens")
    if seconds < 1:
        raise ValueError("duration must be at least one second")
    directory.mkdir(parents=True, exist_ok=True)
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S.%fZ")
    raw_output = directory / f"{label}-{stamp}.txt"
    with raw_output.open("w", encoding="utf-8") as stream:
        result = subprocess.run(
            ["hey", "-c", "50", "-z", f"{seconds}s", WEB_URL],
            stdout=stream, stderr=subprocess.STDOUT, check=False,
        )
    try:
        result.check_returncode()
        return parse_hey(raw_output.read_text(encoding="utf-8"))
    except (ValueError, subprocess.CalledProcessError) as exc:
        raise ValueError(f"{exc}. Raw output: {raw_output}") from exc


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("label")
    parser.add_argument("seconds", type=int, nargs="?", default=60)
    args = parser.parse_args()
    try:
        measurement = run_load(args.label, args.seconds)
    except (OSError, ValueError) as exc:
        parser.exit(1, f"{exc}\n")
    csv.writer(sys.stdout, lineterminator="\n").writerow((args.label, *measurement.csv_values()))


if __name__ == "__main__":
    main()
