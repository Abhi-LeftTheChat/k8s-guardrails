"""Write the final comparison table and grouped p95/p99 chart."""

from __future__ import annotations

import argparse
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
from matplotlib import pyplot as plt
import pandas as pd

RUNS = ("baseline", "A", "D")
METRICS = ["p95_ms", "p99_ms", "error_pct", "job_cpu_m"]


def summarise(path: Path) -> pd.DataFrame:
    runs = pd.read_csv(path, keep_default_na=False)
    selected = runs[runs["run"].isin(RUNS)].copy()
    missing = set(RUNS) - set(selected["run"])
    if missing:
        raise ValueError(f"Missing experiment runs: {', '.join(sorted(missing))}")
    for metric in METRICS:
        selected[metric] = pd.to_numeric(selected[metric].replace("none", None), errors="raise")
    groups = selected.groupby("run")
    summary = groups[METRICS].median().reindex(RUNS)
    summary["job_node"] = groups["job_node"].agg(lambda nodes: ", ".join(sorted(set(nodes))))
    baseline = summary.at["baseline", "p95_ms"]
    if baseline <= 0:
        raise ValueError("The baseline p95 must be positive to compute relative changes.")
    summary["change_pct"] = (summary["p95_ms"] / baseline - 1) * 100
    return summary


def markdown(summary: pd.DataFrame) -> str:
    lines = [
        "# Experiment summary", "",
        "| Run | Median p95 (ms) | Median p99 (ms) | Median error (%) | Median job CPU (m) | Job node | p95 vs baseline |",
        "| --- | ---: | ---: | ---: | ---: | --- | ---: |",
    ]
    for name, row in summary.iterrows():
        cpu = "none" if pd.isna(row.job_cpu_m) else f"{row.job_cpu_m:.1f}"
        lines.append(
            f"| {name} | {row.p95_ms:.2f} | {row.p99_ms:.2f} | {row.error_pct:.3f} | "
            f"{cpu} | {row.job_node} | {row.change_pct:+.1f}% |"
        )
    return "\n".join(lines) + "\n"


def write_chart(summary: pd.DataFrame, path: Path) -> None:
    figure, ax = plt.subplots(figsize=(7.2, 4.2), facecolor="white", layout="constrained")
    positions = list(range(len(summary)))
    for column, offset, color in [("p95_ms", -0.18, "#2563a6"), ("p99_ms", 0.18, "#af501f")]:
        bars = ax.bar([x + offset for x in positions], summary[column], 0.32,
                      label=column.split("_")[0], color=color)
        ax.bar_label(bars, fmt="%.2f", padding=4)
    ax.set_xticks(positions, summary.index)
    ax.set_ylabel("Median response latency (ms)")
    ax.margins(y=0.23)
    ax.legend(frameon=False)
    ax.set_axisbelow(True)
    ax.grid(axis="y", alpha=0.2)
    ax.spines[["top", "right"]].set_visible(False)
    figure.savefig(path, dpi=150, facecolor="white")
    plt.close(figure)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--results", type=Path, default=Path("results"))
    args = parser.parse_args()
    try:
        summary = summarise(args.results / "runs.csv")
        (args.results / "summary.md").write_text(markdown(summary), encoding="utf-8")
        write_chart(summary, args.results / "latency.png")
    except (OSError, ValueError) as exc:
        parser.exit(1, f"{exc}\n")


if __name__ == "__main__":
    main()
