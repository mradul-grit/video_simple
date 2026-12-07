"""validate_priorities, the demo ranks and the stand-in brain (no network)."""

from __future__ import annotations

import random
from types import SimpleNamespace

import pytest

from app.ai.base import ProviderError
from app.ai.edit_brain import (
    DemoEditBrain,
    Line,
    StandInEditBrain,
    get_edit_brain,
    validate_priorities,
)


def _lines(n: int) -> list[Line]:
    return [Line(i, "c1", float(i), i + 1.0, f"line {i}") for i in range(1, n + 1)]


def test_valid_output_is_kept() -> None:
    raw = {"priorities": [{"line": 1, "priority": 0.9}, {"line": 2, "priority": 0}]}
    out = validate_priorities(raw, _lines(2))
    assert out["priorities"] == {1: 0.9, 2: 0.0}
    assert out["defaulted"] == 0 and out["dropped"] == 0


def test_repairs_missing_duplicate_unknown_and_out_of_range() -> None:
    raw = {
        "priorities": [
            {"line": 1, "priority": 0.2},
            {"line": 1, "priority": 0.8},  # repeat: first wins
            {"line": 9, "priority": 0.5},  # no such line
            {"line": 2, "priority": 1.5},  # out of range
            {"line": 3, "priority": "high"},
            "junk",
        ]
    }
    out = validate_priorities(raw, _lines(4))
    assert out["priorities"] == {1: 0.2, 2: 0.5, 3: 0.5, 4: 0.5}
    assert out["dropped"] == 5 and out["defaulted"] == 3


@pytest.mark.parametrize("raw", [{}, {"priorities": "x"}, {"priorities": []}, {"priorities": [{}]}])
def test_unusable_output_raises(raw: dict) -> None:
    with pytest.raises(ProviderError) as e:
        validate_priorities(raw, _lines(3))
    assert e.value.code == "AI_INVALID_OUTPUT" and e.value.retryable


def test_every_line_gets_exactly_one_rank_in_range() -> None:
    rng = random.Random(7)
    for _ in range(300):
        lines = _lines(rng.randint(0, 12))
        items = [
            {
                "line": rng.randint(-2, 15),
                "priority": rng.choice([rng.uniform(-1, 2), float("nan")]),
            }
            for _ in range(rng.randint(0, 30))
        ]
        try:
            out = validate_priorities({"priorities": items}, lines)
        except ProviderError:
            continue
        assert list(out["priorities"]) == [ln.index for ln in lines]
        assert all(0.0 <= p <= 1.0 for p in out["priorities"].values())


def test_demo_ranks_validate() -> None:
    lines = _lines(15)
    out = validate_priorities(DemoEditBrain().rank_lines(lines), lines)
    assert out["defaulted"] == 0 and out["dropped"] == 0


def test_stand_in_sleeps_a_listed_latency_and_returns_valid_ranks() -> None:
    slept: list[float] = []
    brain = StandInEditBrain([1.5, 4.0], sleep=slept.append)
    lines = _lines(3)
    out = validate_priorities(brain.rank_lines(lines), lines)
    assert out["defaulted"] == 0
    assert slept and slept[0] in (1.5, 4.0)


def test_stand_in_is_selected_by_name_and_needs_latencies() -> None:
    cfg = SimpleNamespace(edit_llm_provider="stand_in", llm_provider="mock")
    cfg.stand_in_latencies_seconds = "2.5, x, -1, 3"
    assert isinstance(get_edit_brain(cfg), StandInEditBrain)
    cfg.stand_in_latencies_seconds = ""
    with pytest.raises(ProviderError) as e:
        get_edit_brain(cfg)
    assert e.value.code == "AI_NOT_CONFIGURED"
