"""Tests for compare_style_accuracy.py with made-up results (no phone needed).

    backend\\.venv\\Scripts\\python.exe -m pytest scripts\\test_compare_style_accuracy.py -q

Run from storyforge-ai-studio. The backend's pytest settings (testpaths = tests) do not include
this folder, so the CI backend run does not collect it.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))

import compare_style_accuracy as c  # noqa: E402


def ok_result(profile: dict, **extra) -> dict:
    return {"name": "x", "outcome": "ok", "analysis_ms": 1234, "profile": profile, **extra}


def by_field(fx: dict) -> dict[str, dict]:
    return {r["field"]: r for r in fx["rows"]}


def measured(**dims) -> dict:
    return {k: {"status": "matched", **v} for k, v in dims.items()}


def test_pass_and_fail_use_the_requirement_tolerances():
    known = {
        "pacing": {"avg_shot_length_s": 2.0, "pace": "tight"},
        "duration_s": 12.0,
        "shape": "vertical",
    }
    profile = measured(
        pacing={"avg_shot_length_s": 2.39, "pace": "natural"},  # 19.5% off: inside; pace differs
        format={"shape_class": "vertical", "duration_s": 12.2},  # 0.2 s off: outside ±0.1
    )
    rows = by_field(c.compare_fixture("f", known, ok_result(profile)))
    assert rows["avg_shot_length_s"]["status"] == c.PASS
    assert rows["pace"]["status"] == c.FAIL
    assert rows["shape_class"]["status"] == c.PASS
    assert rows["duration_s"]["status"] == c.FAIL

    profile["pacing"]["avg_shot_length_s"] = 2.41  # 20.5% off
    rows = by_field(c.compare_fixture("f", known, ok_result(profile)))
    assert rows["avg_shot_length_s"]["status"] == c.FAIL


def test_not_applicable_when_not_drawn_or_face_not_found():
    known = {
        "face_stand_in": True,
        "zoom_framing": {"punch_in_rate": 1.0, "framing_class": "fill"},
        "subtitle_look": {
            "has_subtitles": True,
            "highlight_mode": "none",
            "effect": "none",
            "uppercase": None,
            "not_rendered": ["highlight_mode=spoken", "gradient"],
        },
    }
    profile = {
        "zoom_framing": {"status": "not_measured", "reason": "no speaker's face was found"},
        "subtitle_look": {
            "status": "matched",
            "has_subtitles": True,
            "highlight_mode": "spoken",
            "effect": "none",
        },
    }
    fx = c.compare_fixture("f", known, ok_result(profile))
    rows = by_field(fx)
    assert rows["punch_in_rate"]["status"] == c.NA
    assert rows["framing_class"]["status"] == c.NA
    assert rows["highlight_mode"]["status"] == c.NA
    assert rows["uppercase"]["status"] == c.NA
    assert rows["has_gradient"]["status"] == c.NA
    assert rows["effect"]["status"] == c.PASS
    assert fx["face_found"] is False


def test_face_not_found_on_a_real_face_fixture_is_a_fail():
    known = {"zoom_framing": {"punch_in_rate": 1.0}}  # no face_stand_in flag
    profile = {"zoom_framing": {"status": "not_measured", "reason": "no face"}}
    rows = by_field(c.compare_fixture("f", known, ok_result(profile)))
    assert rows["punch_in_rate"]["status"] == c.FAIL


def test_uncalibrated_values_are_recorded_not_judged():
    known = {
        "music": {"has_music": True, "level_db": None, "duck_class": "ducked"},
        "colour_look": {"brightness": 0.62, "contrast": 1.15, "saturation": 1.2, "warmth": 0.18},
    }
    profile = measured(
        music={"has_music": True, "level_db": -9.5, "duck_class": "ducked"},
        colour_look={"brightness": 0.30, "contrast": 0.5, "saturation": 0.5, "warmth": 0.0},
    )
    rows = by_field(c.compare_fixture("f", known, ok_result(profile)))
    assert rows["level_db"]["status"] == c.REC
    assert rows["level_db"]["measured"] == -9.5
    assert rows["has_music"]["status"] == c.PASS
    assert rows["duck_class"]["status"] == c.PASS
    for f in ("brightness", "contrast", "saturation", "warmth"):
        assert rows[f]["status"] == c.REC
    assert "outside" in rows["brightness"]["detail"]


def test_calibrated_music_level_has_a_4_db_tolerance():
    known = {"music": {"level_db": -10.0}}
    inside = by_field(c.compare_fixture("f", known, ok_result(measured(music={"level_db": -6.0}))))
    outside = by_field(c.compare_fixture("f", known, ok_result(measured(music={"level_db": -5.9}))))
    assert inside["level_db"]["status"] == c.PASS
    assert outside["level_db"]["status"] == c.FAIL


def test_missing_result_fails_every_judged_field():
    known = {
        "pacing": {"avg_shot_length_s": 2.0},
        "headline": {"has_headline": True, "duration_s": 2.5},
        "not_matched": ["camera_move"],
        "duration_s": 6.0,
        "shape": "vertical",
    }
    fx = c.compare_fixture("f", known, None)
    assert fx["outcome"] == "missing"
    assert fx["analysis_ms"] is None
    assert fx["rows"]
    assert all(r["status"] == c.FAIL for r in fx["rows"])
    assert fx["counts"][c.FAIL] == len(fx["rows"])


def test_failed_analysis_is_reported_with_its_code():
    known = {"headline": {"has_headline": True}}
    result = {"outcome": "problem", "problem_code": "OUT_OF_MEMORY", "analysis_ms": 50}
    fx = c.compare_fixture("f", known, result)
    row = fx["rows"][0]
    assert fx["outcome"] == "problem"
    assert row["status"] == c.FAIL
    assert "OUT_OF_MEMORY" in row["detail"]


def test_subtitle_style_same_features_counts_as_correct():
    known = {"subtitle_look": {"target_style": "boldWhite", "box": "none", "not_rendered": []}}
    features = {"box": "none", "has_outline": False}
    check = {
        "chosen": "minimal",
        "target": "boldWhite",
        "chosen_features": features,
        "target_features": features,
    }
    profile = measured(subtitle_look={"has_subtitles": True, "box": "none"})
    rows = by_field(c.compare_fixture("f", known, ok_result(profile, style_check=check)))
    assert rows["style_category"]["status"] == c.PASS
    check["target_features"] = {"box": "block", "has_outline": False}
    rows = by_field(c.compare_fixture("f", known, ok_result(profile, style_check=check)))
    assert rows["style_category"]["status"] == c.FAIL


def test_depth_hidden_under_outline_is_not_applicable_and_does_not_decide_the_style():
    drawn = {"box": "none", "has_outline": True, "highlight_mode": "spoken", "effect": "pop",
             "uppercase": True, "has_gradient": False}
    known = {"subtitle_look": {
        "target_style": "mrBeast", **drawn, "has_depth": True,
        "not_rendered": ["depth=hidden under the outline, as in the app"]}}
    check = {"chosen": "hormozi", "target": "mrBeast",
             "chosen_features": {**drawn, "has_depth": False},
             "target_features": {**drawn, "has_depth": True}}
    profile = measured(subtitle_look={"has_depth": False})
    rows = by_field(c.compare_fixture("f", known, ok_result(profile, style_check=check)))
    assert rows["has_depth"]["status"] == c.NA
    assert rows["style_category"]["status"] == c.PASS


def test_subtitle_colour_channels_within_30():
    known = {"subtitle_look": {"text_color_argb": "FFFFFFFF"}}
    near = measured(subtitle_look={"text_color": 0xFFE2E2E2})  # 29 off in each channel
    far = measured(subtitle_look={"text_color": 0xFFE0FFFF})  # 31 off in red
    assert (
        by_field(c.compare_fixture("f", known, ok_result(near)))["text_color"]["status"] == c.PASS
    )
    assert by_field(c.compare_fixture("f", known, ok_result(far)))["text_color"]["status"] == c.FAIL


def transition_known(kinds: list[str]) -> dict:
    return {
        "shot_boundaries_s": [2.0 * (i + 1) for i in range(len(kinds))],
        "boundary_kinds": kinds,
        "transitions": {
            "rates": {
                "cross_dissolve": 1.0,
                "fade_colour": 0.0,
                "zoom": 0.0,
                "slide_push": 0.0,
                "flash": 0.0,
            },
            "hard_cut_rate": 0.0,
            "median_duration_s": {"cross_dissolve": 0.5},
        },
    }


def transition_result(kinds: list[str], rate: float = 1.0, dur: float = 0.5) -> dict:
    rates = {
        "cross_dissolve": rate,
        "fade_colour": 0.0,
        "zoom": 0.0,
        "slide_push": 0.0,
        "flash": 0.0,
    }
    profile = measured(
        transitions={
            "rates": {**rates, "hard_cut": 0.0},
            "median_duration_s": {"cross_dissolve": dur},
        }
    )
    meas = {
        "transitions": [
            {"boundary_time_s": 2.0 * (i + 1) + 0.1, "kind": k, "duration_s": 0.5}
            for i, k in enumerate(kinds)
        ]
    }
    return ok_result(profile, measurement=meas)


def test_transition_kind_share_needs_90_percent():
    known = transition_known(["cross_dissolve"] * 10)
    nine = transition_result(["cross_dissolve"] * 9 + ["zoom"])
    eight = transition_result(["cross_dissolve"] * 8 + ["zoom", "zoom"])
    assert by_field(c.compare_fixture("t", known, nine))["kind_share"]["status"] == c.PASS
    assert by_field(c.compare_fixture("t", known, eight))["kind_share"]["status"] == c.FAIL


def test_transition_rate_and_duration_tolerances():
    kinds = ["cross_dissolve"] * 4
    known = transition_known(kinds)
    rows = by_field(c.compare_fixture("t", known, transition_result(kinds, rate=0.86, dur=0.59)))
    assert rows["rate.cross_dissolve"]["status"] == c.PASS
    assert rows["median_duration_s.cross_dissolve"]["status"] == c.PASS
    rows = by_field(c.compare_fixture("t", known, transition_result(kinds, rate=0.84, dur=0.61)))
    assert rows["rate.cross_dissolve"]["status"] == c.FAIL
    assert rows["median_duration_s.cross_dissolve"]["status"] == c.FAIL


def test_transitions_not_judged_below_four_boundaries():
    known = transition_known(["cross_dissolve"] * 3)
    fx = c.compare_fixture("t", known, transition_result(["cross_dissolve"] * 3))
    assert [r["status"] for r in fx["rows"]] == [c.NA]


def test_hard_cuts_read_as_transitions_are_limited_to_5_percent():
    known = {
        "transitions": {"rates": {}, "hard_cut_rate": 1.0, "median_duration_s": {}},
    }
    cuts = ["hard_cut"] * 19 + ["zoom"]  # 5%: allowed
    profile = measured(transitions={"rates": {"hard_cut": 0.95}, "median_duration_s": {}})
    meas = {"transitions": [{"boundary_time_s": float(i), "kind": k} for i, k in enumerate(cuts)]}
    rows = by_field(c.compare_fixture("h", known, ok_result(profile, measurement=meas)))
    assert rows["hard_cut_misread_share"]["status"] == c.PASS
    meas["transitions"][0]["kind"] = "flash"  # 10%
    rows = by_field(c.compare_fixture("h", known, ok_result(profile, measurement=meas)))
    assert rows["hard_cut_misread_share"]["status"] == c.FAIL


def test_not_matched_items_and_extras():
    known = {"not_matched": ["transition", "camera_move"]}
    profile = {
        "not_matched": [
            {"kind": "other_transitions"},
            {"kind": "sound_effect"},
        ]
    }
    rows = by_field(c.compare_fixture("n", known, ok_result(profile)))
    assert rows["other_transitions"]["status"] == c.PASS
    assert rows["camera_move"]["status"] == c.FAIL
    assert rows["extra_items"]["status"] == c.REC
    assert rows["extra_items"]["measured"] == ["sound_effect"]


def test_report_files_summary_and_timing(tmp_path: Path):
    fixtures, results, out = tmp_path / "fx", tmp_path / "res", tmp_path / "out"
    for name, ms in (("a", 3000), ("b", 9000), ("c", None)):
        (fixtures / name).mkdir(parents=True)
        (fixtures / name / "known.json").write_text(
            json.dumps({"duration_s": 6.0, "shape": "vertical", "music": {"level_db": None}}),
            encoding="utf-8",
        )
        if ms is not None:
            results.mkdir(exist_ok=True)
            profile = measured(
                format={"shape_class": "vertical", "duration_s": 6.0}, music={"level_db": -3.0}
            )
            (results / f"{name}.json").write_text(
                json.dumps({"outcome": "ok", "analysis_ms": ms, "profile": profile}),
                encoding="utf-8",
            )
    assert c.main(["--fixtures", str(fixtures), "--results", str(results), "--out", str(out)]) == 0
    report = json.loads((out / "report.json").read_text(encoding="utf-8"))
    summary = report["summary"]
    assert summary["fixtures"] == 3 and summary["results_found"] == 2
    assert summary["missing"] == ["c"]
    assert summary["by_dimension"]["format"][c.PASS] == 4
    assert summary["by_dimension"]["format"][c.FAIL] == 2
    assert summary["by_dimension"]["music"][c.REC] == 3
    assert summary["by_dimension"]["transitions"]["pass_rate"] is None
    assert summary["timing"]["slowest"][0] == {"name": "b", "ms": 9000}
    text = (out / "report.md").read_text(encoding="utf-8")
    assert "## Per dimension" in text and "| transitions |" in text
    assert "Missing results:** c" in text


def test_semi_transparent_box_is_compared_as_composited_over_the_backdrop():
    # 40% black over the 2A2D36 backdrop shows as 60% of the backdrop.
    assert c.composite_over_backdrop("66000000") == "FF191B20"
    assert c.composite_over_backdrop("FFFFFFFF") == "FFFFFFFF"
    assert c.composite_over_backdrop(None) is None