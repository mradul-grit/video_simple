"""Tests for run-line-priorities-load-test.py (no server, no docker).

    backend\\.venv\\Scripts\\python.exe -m pytest scripts\\test_run_line_priorities_load_test.py -q

Run from storyforge-ai-studio.
"""

from __future__ import annotations

import importlib.util
import sys
from pathlib import Path

import pytest

_spec = importlib.util.spec_from_file_location(
    "lp_load", Path(__file__).parent / "run-line-priorities-load-test.py"
)
lp = importlib.util.module_from_spec(_spec)
sys.modules["lp_load"] = lp
_spec.loader.exec_module(lp)


def test_refuses_production_host_and_address() -> None:
    for url in ("https://13-235-199-65.sslip.io", "http://13.235.199.65:8000/api"):
        with pytest.raises(lp.Refused):
            lp.check_not_production(url, resolve=False)
    with pytest.raises(lp.Refused):
        lp.check_not_production("https://staging.example.com", "ssh u@13-235-199-65.sslip.io", resolve=False)
    lp.check_not_production("https://staging.example.com", "ssh u@staging.example.com", resolve=False)


def test_main_exits_2_for_production_and_0_for_dry_run() -> None:
    assert lp.main(["--base-url", "https://13-235-199-65.sslip.io", "--dry-run"]) == 2
    assert lp.main(["--base-url", "http://127.0.0.1:9", "--dry-run"]) == 0
    assert lp.main(["--base-url", "http://127.0.0.1:9", "--real", "10", "--dry-run"]) == 2


@pytest.mark.parametrize("seed", [1, 2, 3])
def test_plan_has_300_requests_100_users_and_a_burst_of_30_in_60s(seed: int) -> None:
    plan = lp.build_plan(seed=seed)
    assert len(plan) == 300
    per_user: dict[int, int] = {}
    for p in plan:
        per_user[p.user] = per_user.get(p.user, 0) + 1
    assert len(per_user) == 100 and set(per_user.values()) == {3}
    real = [p for p in plan if p.phase == "real"]
    assert len(real) == 30 and len({p.user for p in real}) == 30
    burst = [p for p in plan if p.burst]
    assert len(burst) == 30 and len({p.user for p in burst}) == 30
    assert max(p.at for p in burst) - min(p.at for p in burst) <= 60


def test_memory_parsing_sums_containers() -> None:
    out = "api|120.5MiB / 1.9GiB\nworker|1.2GiB / 1.9GiB\nredis|512KiB / 1.9GiB\n"
    assert lp.sum_memory_mib(out) == pytest.approx(120.5 + 1.2 * 1024 + 0.5)


def _o(i: int, kind: str = "completed", seconds: float = 5.0, retryable: bool = False, **kw):
    return lp.Outcome(i, "stand_in", 0, False, kind=kind, seconds=seconds, retryable=retryable, **kw)


def _eval(outcomes, memory=((0, 900.0),), health=((0, 0.05, True),), real=0):
    return lp.evaluate(list(outcomes), list(memory), list(health), expected=len(outcomes), real_expected=real)


def test_evaluate_passes_when_all_targets_met() -> None:
    ev = _eval([_o(i) for i in range(20)])
    assert ev["passed"] and ev["answered_within_60s_pct"] == 100.0


def test_evaluate_counts_busy_refusal_as_answered_and_slow_job_as_miss() -> None:
    busy = _o(0, "refused", 0.2, True, error_code="AI_BUSY")
    ev = _eval([busy] + [_o(i) for i in range(1, 20)])
    assert ev["passed"] and ev["busy_refusals"] == 1
    slow = [_o(i) for i in range(18)] + [_o(18, seconds=70.0), _o(19, seconds=80.0)]
    ev = _eval(slow)  # 90% within 60 s, but both are inside 120 s
    assert not ev["checks"]["answered_within_60s_at_least_95pct"]
    assert ev["checks"]["every_request_within_120s_or_retryable_flag"]


def test_evaluate_flags_lost_slow_memory_and_health() -> None:
    assert not _eval([_o(0, "lost", 150.0)] + [_o(i) for i in range(1, 20)])["checks"]["no_request_lost"]
    over = [_o(0, seconds=130.0)] + [_o(i) for i in range(1, 20)]
    assert not _eval(over)["checks"]["every_request_within_120s_or_retryable_flag"]
    assert not _eval([_o(0)], memory=[(0, 1700.0)])["checks"]["memory_at_most_1_6_gb"]
    assert not _eval([_o(0)], health=[(0, 1.5, True)])["checks"]["health_within_1s_throughout"]
    failed_retry = _o(0, "failed", 100.0, True, error_code="AI_TIMEOUT")
    assert _eval([failed_retry] + [_o(i) for i in range(1, 20)])["checks"][
        "every_request_within_120s_or_retryable_flag"
    ]


def test_markdown_block_mentions_date_size_and_targets() -> None:
    ev = _eval([_o(i) for i in range(20)])
    md = lp.markdown_block({
        "date": "2025-01-01", "server_size": "1 x 2 GB", "host": "staging", "server_version": "v",
        "users": 100, "real_requests": 30, "stand_in_latencies": [1.0], "burst": 30,
        "sim_seconds": 900.0, "evaluation": ev,
    })  # fmt: skip
    assert "2025-01-01" in md and "1 x 2 GB" in md and "Memory at most 1.6 GB" in md
