"""Export current policy failures and recent admission blocks by team."""

from __future__ import annotations

import argparse
import csv
import json
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path
from typing import Iterable

FIELDS = (
    "team", "namespace", "policy", "rule", "result",
    "resource_kind", "resource_name", "message", "time",
)


def report_timestamp(value: object) -> str:
    if isinstance(value, str):
        return value
    if isinstance(value, dict) and "seconds" in value:
        try:
            seconds = int(value["seconds"])
            micros = int(value.get("nanos", 0)) // 1000
            return datetime.fromtimestamp(seconds, timezone.utc).replace(microsecond=micros).isoformat()
        except (OSError, OverflowError, TypeError, ValueError):
            return ""
    return ""


def build_rows(reports: Iterable[dict], namespace_teams: dict[str, str]) -> list[dict]:
    rows = []
    for report in reports:
        report_namespace = report["metadata"]["namespace"]
        for result in report.get("results") or []:
            if result.get("result") not in {"fail", "error"}:
                continue
            resources = result.get("resources") or [report.get("scope") or {}]
            for resource in resources:
                namespace = resource.get("namespace") or report_namespace
                rows.append({
                    "team": namespace_teams.get(namespace) or "unknown",
                    "namespace": namespace,
                    "policy": result.get("policy", ""),
                    "rule": result.get("rule", ""),
                    "result": result["result"],
                    "resource_kind": resource.get("kind", ""),
                    "resource_name": resource.get("name", ""),
                    "message": result.get("message", ""),
                    "time": report_timestamp(result.get("timestamp")),
                })
    return sorted(rows, key=lambda row: tuple(row[field] for field in FIELDS))


def build_denied(events: Iterable[dict], namespace_teams: dict[str, str]) -> list[dict]:
    denied = []
    for event in events:
        if (event.get("reportingController"), event.get("reason"), event.get("action")) != (
            "kyverno-admission", "PolicyViolation", "Resource Blocked"
        ):
            continue
        resource = event.get("related") or {}
        policy = event.get("regarding") or {}
        namespace = resource.get("namespace")
        if not namespace or not resource.get("name"):
            continue
        series = event.get("series") or {}
        denied.append({
            "event_id": event["metadata"].get("uid", ""),
            "team": namespace_teams.get(namespace) or "unknown",
            "namespace": namespace,
            "policy": policy.get("name", ""),
            "resource_kind": resource.get("kind", ""),
            "resource_name": resource["name"],
            "time": series.get("lastObservedTime") or event.get("eventTime")
            or event["metadata"].get("creationTimestamp", ""),
            "count": series.get("count") or event.get("deprecatedCount") or 1,
            "message": event.get("note", ""),
        })
    return sorted(denied, key=lambda event: (event["time"], event["namespace"], event["resource_name"]))


def paginated(list_page, **kwargs):
    token = None
    while True:
        page = list_page(limit=500, _continue=token, _request_timeout=30, **kwargs)
        yield from page.get("items") or []
        token = page.get("metadata", {}).get("continue")
        if not token:
            return


def read_cluster(context: str | None) -> tuple[list[dict], list[dict]]:
    from kubernetes import client, config
    from kubernetes.config.config_exception import ConfigException

    try:
        config.load_incluster_config()
    except ConfigException:
        config.load_kube_config(context=context)

    with client.ApiClient() as api:
        def json_page(method):
            def list_page(**kwargs):
                return api.sanitize_for_serialization(method(**kwargs))

            return list_page

        namespaces = paginated(json_page(client.CoreV1Api(api).list_namespace))
        teams = {
            ns["metadata"]["name"]: (ns["metadata"].get("labels") or {}).get("team", "unknown")
            for ns in namespaces
        }
        reports = paginated(
            client.CustomObjectsApi(api).list_cluster_custom_object,
            group="wgpolicyk8s.io", version="v1alpha2", plural="policyreports",
        )
        events = paginated(
            json_page(client.EventsV1Api(api).list_event_for_all_namespaces),
            field_selector="reportingController=kyverno-admission,reason=PolicyViolation",
        )
        return build_rows(reports, teams), build_denied(events, teams)


def write_report(out: Path, rows: list[dict], denied: list[dict]) -> str:
    out.parent.mkdir(parents=True, exist_ok=True)
    with Path(f"{out}.csv").open("w", encoding="utf-8", newline="") as file:
        writer = csv.DictWriter(file, fieldnames=FIELDS)
        writer.writeheader()
        writer.writerows(rows)
    denied_counts = Counter()
    for event in denied:
        denied_counts[event["team"]] += event["count"]
    payload = {
        "counts_by_team": dict(Counter(row["team"] for row in rows)),
        "denied_counts_by_team": dict(denied_counts),
        "violations": rows,
        "denied": denied,
    }
    rendered = json.dumps(payload, indent=2, sort_keys=True)
    Path(f"{out}.json").write_text(rendered + "\n", encoding="utf-8")
    return rendered


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    output = parser.add_mutually_exclusive_group(required=True)
    output.add_argument("--out", type=Path, help="output path without an extension")
    output.add_argument("--out-dir", type=Path, help="write a UTC-timestamped pair in this directory")
    parser.add_argument("--context", help="kubeconfig context used when running outside the cluster")
    parser.add_argument("--json", action="store_true", help="print the JSON report to stdout")
    args = parser.parse_args()
    out = args.out
    if args.out_dir:
        timestamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S.%fZ")
        out = args.out_dir / f"report-{timestamp}"
    rows, denied = read_cluster(args.context)
    rendered = write_report(out, rows, denied)
    if args.json:
        print(rendered)
    else:
        print(f"{len(rows)} violations and {len(denied)} denial events. Reports: {out}.csv and {out}.json")


if __name__ == "__main__":
    main()
