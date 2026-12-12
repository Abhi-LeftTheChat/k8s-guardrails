import pytest

from experiments.load import parse_hey
from experiments.summarise import markdown, summarise, write_chart

HEY = """Summary:
  Requests/sec:  42.0000

Latency distribution:
  95% in 0.0100 secs
  99% in 0.0150 secs

Status code distribution:
  [200] 16 responses
  [503] 2 responses

Error distribution:
  [2] Get \"http://localhost:8080/\": EOF
"""


def test_hey_conversion_and_error_denominator():
    result = parse_hey(HEY)
    assert result.csv_values() == ("42.000", "10.000", "15.000", "20.000")


def test_hey_requires_percentiles():
    with pytest.raises(ValueError, match="p99"):
        parse_hey(HEY.replace("99% in", "98% in"))


def test_summary_ignores_preliminary_runs_and_renders_png(tmp_path):
    path = tmp_path / "runs.csv"
    path.write_text(
        "run,rep,timestamp,requests_per_sec,p95_ms,p99_ms,error_pct,job_node,job_cpu_m\n"
        "baseline-pre,1,,1,40,50,0,none,none\n"
        "baseline,1,,1,2,3,0,none,none\n"
        "baseline,2,,1,4,5,0,none,none\n"
        "A,1,,1,6,9,1,kind-worker,2000\n"
        "D,1,,1,3,4,0,kind-worker2,1000\n"
    )
    summary = summarise(path)
    assert list(summary.index) == ["baseline", "A", "D"]
    assert summary.at["baseline", "p95_ms"] == 3
    assert summary.at["A", "change_pct"] == 100
    assert "| D | 3.00 | 4.00 |" in markdown(summary)
    plot = tmp_path / "latency.png"
    write_chart(summary, plot)
    assert plot.read_bytes()[:8] == b"\x89PNG\r\n\x1a\n"
