import csv
import json

from audit.report import build_denied, build_rows, write_report


def report(result, namespace="analytics"):
    return {
        "metadata": {"namespace": namespace},
        "scope": {"kind": "Pod", "name": "demo"},
        "results": [{"policy": "require-guardrails", "rule": "R1", "result": result}],
    }


def test_keeps_failure_and_uses_report_scope():
    [row] = build_rows([report("fail")], {"analytics": "data"})
    assert (row["result"], row["resource_kind"]) == ("fail", "Pod")
    assert (row["team"], row["resource_name"]) == ("data", "demo")


def test_drops_passing_results():
    assert build_rows([report("pass"), report("skip")], {}) == []


def test_missing_team_is_unknown():
    [row] = build_rows([report("error", "sandbox")], {})
    assert row["team"] == "unknown"
    assert row["result"] == "error"


def test_records_blocked_admission_under_related_namespace():
    event = {
        "metadata": {"namespace": "default"},
        "reportingController": "kyverno-admission", "reason": "PolicyViolation",
        "action": "Resource Blocked", "eventTime": "2026-12-12T00:00:00Z",
        "regarding": {"kind": "ValidatingPolicy", "name": "require-guardrails"},
        "related": {"kind": "Deployment", "namespace": "shop", "name": "no-cpu"},
        "note": "R1: CPU limit required",
    }
    [denial] = build_denied([event, dict(event, action="Resource Passed")], {"shop": "web"})
    assert (denial["team"], denial["policy"], denial["resource_name"], denial["time"]) == (
        "web", "require-guardrails", "no-cpu", "2026-12-12T00:00:00Z",
    )


def test_output_contains_table_and_team_counts(tmp_path):
    rows = build_rows([report("fail")], {"analytics": "data"})
    denied = [{"team": "data", "count": 2}]
    out = tmp_path / "report"
    write_report(out, rows, denied)

    with out.with_suffix(".csv").open(newline="") as file:
        assert list(csv.DictReader(file)) == rows
    payload = json.loads(out.with_suffix(".json").read_text())
    assert payload["counts_by_team"] == {"data": 1}
    assert payload["denied_counts_by_team"] == {"data": 2}
    assert payload["denied"] == denied
