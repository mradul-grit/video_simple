"""Compares the device's measurements of the synthetic references with their known values.

Task 14.4, Requirement 23. Input: the result files that integration_test/style_accuracy_test.dart
wrote on the phone (pulled by scripts\\run-style-accuracy.ps1) and the known.json files made by
make_style_fixtures.py. Output: report.md and report.json.

    backend\\.venv\\Scripts\\python.exe scripts\\compare_style_accuracy.py

Every field gets one status:
    pass      measured value is within the Requirement 23 tolerance of the known value
    fail      outside the tolerance, or not measured, or there is no result for the fixture
    n/a       the fixture did not draw it, or it depends on the stand-in face and none was found
    recorded  no tolerance applies yet (uncalibrated value); the measured value is only noted

The tolerances are the Requirement 23 ones. They are never loosened here. Where one looks wrong for
synthetic footage the report says so in its notes.
"""

from __future__ import annotations

import argparse
import json
import statistics
import sys
from datetime import datetime
from pathlib import Path
from typing import Any

PASS, FAIL, NA, REC = "pass", "fail", "n/a", "recorded"
STATUSES = (PASS, FAIL, NA, REC)

DIMENSIONS = (
    "pacing",
    "zoom_framing",
    "subtitle_look",
    "headline",
    "pictures",
    "music",
    "colour_look",
    "format",
    "transitions",
    "not_matched",
)

# Requirement 23 tolerances (23.4 to 23.17).
TOL = {
    "shot_length_rel": 0.20,  # 23.4
    "punch_in_rate": 0.15,  # 23.6
    "punch_in_strength": 0.05,  # 23.6
    "face_centre": 0.05,  # 23.7
    "subtitle_centre": 0.05,  # 23.9
    "subtitle_height_rel": 0.15,  # 23.9
    "subtitle_colour_channel": 30,  # 23.9, out of 255
    "headline_s": 0.5,  # 23.10
    "picture_rate": 1.0,  # 23.11
    "music_level_db": 4.0,  # 23.12
    "brightness": 0.05,  # 23.13
    "contrast_rel": 0.15,  # 23.13
    "saturation_rel": 0.15,  # 23.13
    "warmth": 0.03,  # 23.13
    "duration_s": 0.1,  # 23.14
    "transition_kind_share": 0.90,  # 23.15, at least
    "hard_cut_misread_share": 0.05,  # 23.15, at most
    "transition_rate": 0.15,  # 23.16
    "transition_duration_s": 0.1,  # 23.16
}

MIN_BOUNDARIES = 4  # 23.15 applies to references with at least this many Shot_Boundaries
# A measured Shot_Boundary is matched to a known one when their times are this close. The
# requirement does not fix a time window, so this is a choice made here (see NOTES).
BOUNDARY_MATCH_S = 0.5

# known.json names -> StyleProfile names
KNOWN_KIND = {
    "cross_dissolve": "cross_dissolve",
    "fade_black": "fade_colour",
    "fade_white": "fade_colour",
    "fade_colour": "fade_colour",
    "zoom": "zoom",
    "slide_push": "slide_push",
    "flash": "flash",
    "hard_cut": "hard_cut",
}
TRANSITION_KINDS = ("cross_dissolve", "fade_colour", "zoom", "slide_push", "flash")
KNOWN_SHAPE = {"landscape": "horizontal", "portrait": "portrait45"}
KNOWN_NOT_MATCHED = {"transition": "other_transitions"}
SUBTITLE_FEATURES = (
    "uppercase",
    "box",
    "has_outline",
    "highlight_mode",
    "effect",
    "has_gradient",
    "has_depth",
)

NOTES = [
    "Tolerances are the Requirement 23 values and are unchanged.",
    "Subtitle text height: known.json gives the drawn font size as a fraction of the frame height "
    "(font_size_frac). The analyzer measures the text height fraction. Glyph height is smaller "
    "than the font size, so a consistent shortfall on every subtitle fixture points to a "
    "difference in definition, not a measuring fault. The ±15% tolerance is applied as written.",
    "Subtitle colours: the three colour channels R, G and B are compared (±30 of 255). The "
    "alpha channel is not compared, because colours are read from video pixels, which have none. "
    "A semi-transparent box (alpha 0x66 or 0xBF) is blended with the picture behind it, so its "
    "measured RGB cannot equal the drawn RGB. Expect those box colour rows to fail.",
    "Shot_Boundary matching: a measured boundary counts for a known one when the times are "
    f"within {BOUNDARY_MATCH_S} s. Requirement 23.15 gives no time window.",
    "Colour look: known.json holds ffmpeg eq/colorbalance settings, not LookMeter's own measures, "
    "so these rows are 'recorded'. The detail column shows whether the measured value would be "
    "inside the Requirement 23.13 tolerance if the known value were a measure.",
    "Music level: known level_db is null until calibrated, so it is 'recorded' (the measured "
    "value is the calibration input). Ducking depth has no tolerance and is 'recorded'.",
    "Face stand-in: the speaker is a drawn face that ML Kit may not detect. When no face is "
    "found, punch-in, framing, face centre and picture rows of stand-in fixtures are 'n/a'.",
    "Subtitle fields listed in a fixture's not_rendered are 'n/a'. The chosen style counts as "
    "correct when it is the target style, has the same features as the target, or (when the target "
    "has features that were not drawn) has the same features as what was drawn.",
]


# --------------------------------------------------------------------------- helpers


def fmt(v: Any) -> str:
    if v is None:
        return "-"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, float):
        return f"{v:.4g}"
    if isinstance(v, dict | list):
        return json.dumps(v, separators=(",", ":"))
    return str(v)


def row(
    dimension: str,
    field: str,
    status: str,
    expected: Any = None,
    measured: Any = None,
    tolerance: str = "",
    detail: str = "",
) -> dict[str, Any]:
    return {
        "dimension": dimension,
        "field": field,
        "status": status,
        "expected": expected,
        "measured": measured,
        "tolerance": tolerance,
        "detail": detail,
    }


def parse_argb(text: Any) -> int | None:
    if isinstance(text, int):
        return text & 0xFFFFFFFF
    if isinstance(text, str):
        try:
            return int(text, 16)
        except ValueError:
            return None
    return None


def argb_hex(v: int | None) -> str | None:
    return None if v is None else f"{v & 0xFFFFFFFF:08X}"


class Ctx:
    """One fixture: its known values and what the device measured."""

    def __init__(self, name: str, known: dict[str, Any], result: dict[str, Any] | None) -> None:
        self.name = name
        self.known = known
        self.result = result
        self.profile: dict[str, Any] | None = None
        self.meas: dict[str, Any] = {}
        self.why_missing = "no result file"
        if result is not None:
            outcome = result.get("outcome")
            if outcome == "ok" and isinstance(result.get("profile"), dict):
                self.profile = result["profile"]
            else:
                code = result.get("problem_code") or result.get("message") or outcome
                self.why_missing = f"analysis did not finish: {code}"
            self.meas = result.get("measurement") or {}

    @property
    def stand_in(self) -> bool:
        return bool(self.known.get("face_stand_in"))

    def dim(self, key: str) -> dict[str, Any] | None:
        if self.profile is None:
            return None
        d = self.profile.get(key)
        return d if isinstance(d, dict) else None

    def value(self, key: str, field: str) -> Any:
        """Measured value, or None when the dimension is not measured or has no value."""
        d = self.dim(key)
        if d is None or d.get("status") == "not_measured":
            return None
        return d.get(field)

    def why_none(self, key: str) -> str:
        if self.profile is None:
            return self.why_missing
        d = self.dim(key) or {}
        if d.get("status") == "not_measured":
            return f"not measured: {d.get('reason') or 'no reason given'}"
        return "no value measured"

    @property
    def face_missing(self) -> bool:
        """The stand-in face was not found (so face-dependent fields cannot be judged)."""
        if self.profile is None or not self.stand_in:
            return False
        d = self.dim("zoom_framing") or {}
        return d.get("status") == "not_measured" or bool(self.meas.get("no_face_found"))


def check_abs(
    ctx: Ctx, dim: str, key: str, field: str, expected: float, tol: float, unit: str = ""
) -> dict[str, Any]:
    got = ctx.value(key, field)
    t = f"±{tol:g}{unit}"
    if not isinstance(got, int | float) or isinstance(got, bool):
        return row(dim, field, FAIL, expected, got, t, ctx.why_none(key))
    diff = abs(got - expected)
    return row(
        dim, field, PASS if diff <= tol + 1e-9 else FAIL, expected, got, t, f"diff {diff:.4g}"
    )


def check_rel(
    ctx: Ctx, dim: str, key: str, field: str, expected: float, rel: float
) -> dict[str, Any]:
    got = ctx.value(key, field)
    t = f"±{rel * 100:g}%"
    if not isinstance(got, int | float) or isinstance(got, bool):
        return row(dim, field, FAIL, expected, got, t, ctx.why_none(key))
    limit = abs(expected) * rel
    diff = abs(got - expected)
    pct = f"{diff / abs(expected) * 100:.1f}%" if expected else "n/a"
    return row(
        dim, field, PASS if diff <= limit + 1e-9 else FAIL, expected, got, t, f"off by {pct}"
    )


def check_eq(ctx: Ctx, dim: str, key: str, field: str, expected: Any) -> dict[str, Any]:
    got = ctx.value(key, field)
    if got is None:
        return row(dim, field, FAIL, expected, got, "equal", ctx.why_none(key))
    return row(dim, field, PASS if got == expected else FAIL, expected, got, "equal")


# --------------------------------------------------------------------------- dimensions


def compare_pacing(ctx: Ctx) -> list[dict[str, Any]]:
    k = ctx.known.get("pacing")
    if not isinstance(k, dict):
        return []
    rows = []
    if "avg_shot_length_s" in k:
        rows.append(
            check_rel(
                ctx,
                "pacing",
                "pacing",
                "avg_shot_length_s",
                k["avg_shot_length_s"],
                TOL["shot_length_rel"],
            )
        )
    if "pace" in k:
        rows.append(check_eq(ctx, "pacing", "pacing", "pace", k["pace"]))
    if "median_kept_pause_s" in k:
        got = ctx.value("pacing", "median_kept_pause_s")
        rows.append(
            row(
                "pacing",
                "median_kept_pause_s",
                REC,
                k["median_kept_pause_s"],
                got,
                "none",
                "Pace is judged from this value; no tolerance of its own",
            )
        )
    return rows


def compare_zoom(ctx: Ctx) -> list[dict[str, Any]]:
    k = ctx.known.get("zoom_framing")
    if not isinstance(k, dict):
        return []
    dim = "zoom_framing"
    specs = [
        ("punch_in_rate", "abs", TOL["punch_in_rate"]),
        ("punch_in_strength", "abs", TOL["punch_in_strength"]),
        ("framing_class", "eq", None),
        ("face_x", "abs", TOL["face_centre"]),
        ("face_y", "abs", TOL["face_centre"]),
    ]
    rows = []
    for field, kind, tol in specs:
        if field not in k:
            continue
        if ctx.face_missing:
            rows.append(
                row(dim, field, NA, k[field], None, "", "stand-in face not found by the detector")
            )
        elif kind == "eq":
            rows.append(check_eq(ctx, dim, dim, field, k[field]))
        else:
            rows.append(check_abs(ctx, dim, dim, field, k[field], tol))
    return rows


def not_rendered_fields(known_sub: dict[str, Any]) -> set[str]:
    """Fields that fixture did not draw: 'highlight_mode=spoken' -> highlight_mode."""
    out = set()
    for entry in known_sub.get("not_rendered") or []:
        text = str(entry)
        name, sep, rest = text.partition("=")
        if sep and "drawn as" in rest:
            continue  # drawn in a simpler form, which is what known.json holds
        out.add(name.strip() if sep else text.strip())
    return out


def _channels(v: int) -> tuple[int, int, int]:
    return (v >> 16) & 255, (v >> 8) & 255, v & 255


BACKDROP_RGB = (0x2A, 0x2D, 0x36)  # flat picture behind the subtitles in every subtitle fixture


def composite_over_backdrop(expected_hex: Any) -> Any:
    """The drawn colour as it shows on the picture: alpha-blended over the fixtures' backdrop."""
    v = parse_argb(expected_hex)
    if v is None or (v >> 24) & 255 == 255:
        return expected_hex
    a = ((v >> 24) & 255) / 255.0
    out = [round(a * c + (1 - a) * b) for c, b in zip(_channels(v), BACKDROP_RGB, strict=True)]
    return argb_hex((255 << 24) | (out[0] << 16) | (out[1] << 8) | out[2])


def check_colour(ctx: Ctx, field: str, expected_hex: Any, measured: Any) -> dict[str, Any]:
    dim = "subtitle_look"
    tol = TOL["subtitle_colour_channel"]
    exp = parse_argb(expected_hex)
    got = parse_argb(measured)
    t = f"each of R,G,B ±{tol}"
    if exp is None:
        return row(dim, field, NA, expected_hex, measured, "", "no known colour")
    if got is None:
        return row(dim, field, FAIL, argb_hex(exp), None, t, ctx.why_none("subtitle_look"))
    diffs = [abs(a - b) for a, b in zip(_channels(exp), _channels(got), strict=True)]
    ok = all(d <= tol for d in diffs)
    return row(
        dim,
        field,
        PASS if ok else FAIL,
        argb_hex(exp),
        argb_hex(got),
        t,
        f"dR={diffs[0]} dG={diffs[1]} dB={diffs[2]}",
    )


def style_rows(ctx: Ctx, k: dict[str, Any], skipped: set[str]) -> list[dict[str, Any]]:
    dim = "subtitle_look"
    check = (ctx.result or {}).get("style_check") or {}
    chosen = check.get("chosen")
    target = check.get("target") or k.get("target_style")
    if ctx.profile is None:
        return [
            row(
                dim,
                "style_category",
                FAIL,
                target,
                None,
                "target or same features",
                ctx.why_missing,
            )
        ]
    if chosen is None:
        return [
            row(
                dim,
                "style_category",
                FAIL,
                target,
                None,
                "target or same features",
                "no style chosen",
            )
        ]
    if chosen == target:
        return [
            row(
                dim, "style_category", PASS, target, chosen, "target or same features", "same style"
            )
        ]
    cf = check.get("chosen_features") or {}
    tf = check.get("target_features") or {}
    if cf and cf == tf:
        return [
            row(
                dim,
                "style_category",
                PASS,
                target,
                chosen,
                "target or same features",
                "different style, same measurable features",
            )
        ]
    # Features of the target that were not drawn cannot be expected: compare what was drawn.
    drawn = {
        "box": k.get("box"),
        "has_outline": k.get("has_outline"),
        "highlight_mode": k.get("highlight_mode"),
        "effect": k.get("effect"),
        "uppercase": k.get("uppercase"),
        "has_gradient": k.get("has_gradient"),
        "has_depth": k.get("has_depth"),
    }
    names = {"has_outline": "outline", "has_gradient": "gradient", "has_depth": "depth"}
    compared = {
        f: v
        for f, v in drawn.items()
        if v is not None and f not in skipped and names.get(f, f) not in skipped
    }
    if skipped and cf and all(cf.get(f) == v for f, v in compared.items()):
        return [
            row(
                dim,
                "style_category",
                PASS,
                target,
                chosen,
                "target or same features",
                f"target has undrawn features ({', '.join(sorted(skipped))}); chosen style "
                "matches the drawn ones",
            )
        ]
    return [
        row(
            dim,
            "style_category",
            FAIL,
            target,
            chosen,
            "target or same features",
            "chosen style differs in measurable features",
        )
    ]


def compare_subtitles(ctx: Ctx) -> list[dict[str, Any]]:
    k = ctx.known.get("subtitle_look")
    if not isinstance(k, dict):
        return []
    dim = "subtitle_look"
    skipped = not_rendered_fields(k)
    rows = []
    if "has_subtitles" in k:
        rows.append(check_eq(ctx, dim, dim, "has_subtitles", k["has_subtitles"]))
    for field in SUBTITLE_FEATURES:
        if field not in k:
            continue
        if k[field] is None:
            rows.append(row(dim, field, NA, None, ctx.value(dim, field), "", "no known value"))
        elif field in skipped or field.replace("has_", "") in skipped:
            rows.append(
                row(
                    dim, field, NA, k[field], ctx.value(dim, field), "", "not drawn in this fixture"
                )
            )
        else:
            rows.append(check_eq(ctx, dim, dim, field, k[field]))
    if "words_per_chunk" in k:
        rows.append(check_eq(ctx, dim, dim, "words_per_chunk", k["words_per_chunk"]))
    if "script" in k:
        rows.append(check_eq(ctx, dim, dim, "script", k["script"]))
    for flag, field in (
        ("gradient", "has_gradient"),
        ("depth", "has_depth"),
        ("emoji", "has_emoji"),
        ("bilingual", "has_two_language_lines"),
    ):
        if flag in skipped and field not in k:
            rows.append(
                row(dim, field, NA, None, ctx.value(dim, field), "", "not drawn in this fixture")
            )
    if "target_style" in k:
        rows.extend(style_rows(ctx, k, skipped))
    for field in ("centre_x", "centre_y"):
        if field in k:
            rows.append(check_abs(ctx, dim, dim, field, k[field], TOL["subtitle_centre"]))
    if "font_size_frac" in k:
        # StyleProfile text_height_frac is the line box (font size x 1.15), as in style_applier.dart.
        r = check_rel(
            ctx,
            dim,
            dim,
            "text_height_frac",
            k["font_size_frac"] * 1.15,
            TOL["subtitle_height_rel"],
        )
        r["field"] = "text_height_frac (known: font_size_frac x 1.15 line height)"
        rows.append(r)
    if "text_color_argb" in k:
        rows.append(
            check_colour(ctx, "text_color", k["text_color_argb"], ctx.value(dim, "text_color"))
        )
    if k.get("box_color_argb") is not None and k.get("box") not in (None, "none"):
        rows.append(
            check_colour(ctx, "box_color", composite_over_backdrop(k["box_color_argb"]), ctx.value(dim, "box_color"))
        )
    if "font_class" in k:
        rows.append(
            row(
                dim,
                "font_class",
                REC,
                k["font_class"],
                ctx.value(dim, "font_class"),
                "none",
                "font family is not part of Requirement 23",
            )
        )
    return rows


def compare_headline(ctx: Ctx) -> list[dict[str, Any]]:
    k = ctx.known.get("headline")
    if not isinstance(k, dict):
        return []
    rows = []
    if "has_headline" in k:
        rows.append(check_eq(ctx, "headline", "headline", "has_headline", k["has_headline"]))
    if "duration_s" in k:
        rows.append(
            check_abs(
                ctx, "headline", "headline", "duration_s", k["duration_s"], TOL["headline_s"], " s"
            )
        )
    if "has_key_point_text" in k:
        rows.append(
            check_eq(ctx, "headline", "headline", "has_key_point_text", k["has_key_point_text"])
        )
    return rows


def compare_pictures(ctx: Ctx) -> list[dict[str, Any]]:
    k = ctx.known.get("pictures")
    if not isinstance(k, dict):
        return []
    dim = "pictures"
    rows = []
    for field in ("rate_per_min", "layout", "median_on_screen_s"):
        if field not in k:
            continue
        if field == "median_on_screen_s":
            rows.append(
                row(
                    dim,
                    field,
                    REC,
                    k[field],
                    ctx.value(dim, field),
                    "none",
                    "no tolerance in Requirement 23",
                )
            )
        elif ctx.face_missing:
            rows.append(
                row(
                    dim,
                    field,
                    NA,
                    k[field],
                    None,
                    "",
                    "picture shots depend on the stand-in face, which was not found",
                )
            )
        elif field == "rate_per_min":
            rows.append(check_abs(ctx, dim, dim, field, k[field], TOL["picture_rate"], "/min"))
        else:
            rows.append(check_eq(ctx, dim, dim, field, k[field]))
    return rows


def compare_music(ctx: Ctx) -> list[dict[str, Any]]:
    k = ctx.known.get("music")
    if not isinstance(k, dict):
        return []
    dim = "music"
    rows = []
    if "has_music" in k:
        rows.append(check_eq(ctx, dim, dim, "has_music", k["has_music"]))
    if "duck_class" in k:
        rows.append(check_eq(ctx, dim, dim, "duck_class", k["duck_class"]))
    if "level_db" in k:
        if k["level_db"] is None:
            rows.append(
                row(
                    dim,
                    "level_db",
                    REC,
                    None,
                    ctx.value(dim, "level_db"),
                    "±4 dB once calibrated",
                    "known level is not calibrated: this value is the calibration input",
                )
            )
        else:
            rows.append(
                check_abs(ctx, dim, dim, "level_db", k["level_db"], TOL["music_level_db"], " dB")
            )
    if "duck_depth_db" in k:
        rows.append(
            row(
                dim,
                "duck_depth_db",
                REC,
                k["duck_depth_db"],
                ctx.value(dim, "duck_depth_db"),
                "none",
                "no tolerance in Requirement 23",
            )
        )
    return rows


def compare_colour(ctx: Ctx) -> list[dict[str, Any]]:
    k = ctx.known.get("colour_look")
    if not isinstance(k, dict):
        return []
    dim = "colour_look"
    rules = {
        "brightness": ("abs", TOL["brightness"]),
        "contrast": ("rel", TOL["contrast_rel"]),
        "saturation": ("rel", TOL["saturation_rel"]),
        "warmth": ("abs", TOL["warmth"]),
    }
    rows = []
    for field, (kind, tol) in rules.items():
        if field not in k:
            continue
        got = ctx.value(dim, field)
        exp = k[field]
        if isinstance(got, int | float):
            diff = abs(got - exp)
            inside = diff <= (tol if kind == "abs" else abs(exp) * tol) + 1e-9
            would = f"would be {'inside' if inside else 'outside'} tolerance, diff {diff:.4g}"
        else:
            would = ctx.why_none(dim)
        tol_text = f"±{tol:g}" if kind == "abs" else f"±{tol * 100:g}%"
        extra = "; measured without a face" if ctx.face_missing else ""
        rows.append(
            row(
                dim,
                field,
                REC,
                exp,
                got,
                tol_text,
                f"ffmpeg setting, not a measure: {would}{extra}",
            )
        )
    return rows


def compare_format(ctx: Ctx) -> list[dict[str, Any]]:
    fmt_known = ctx.known.get("format") if isinstance(ctx.known.get("format"), dict) else {}
    shape = fmt_known.get("shape_class", ctx.known.get("shape"))
    duration = fmt_known.get("duration_s", ctx.known.get("duration_s"))
    rows = []
    if shape is not None:
        rows.append(check_eq(ctx, "format", "format", "shape_class", KNOWN_SHAPE.get(shape, shape)))
    if duration is not None:
        rows.append(
            check_abs(ctx, "format", "format", "duration_s", duration, TOL["duration_s"], " s")
        )
    return rows


def _match_boundaries(known_times: list[float], measured: list[dict[str, Any]]) -> list[int | None]:
    """For each known boundary, the index of the nearest unused measured boundary, if close."""
    used: set[int] = set()
    out: list[int | None] = []
    for t in known_times:
        best, best_d = None, BOUNDARY_MATCH_S + 1e-9
        for i, m in enumerate(measured):
            d = abs(float(m.get("boundary_time_s", 1e9)) - t)
            if i not in used and d <= best_d:
                best, best_d = i, d
        if best is not None:
            used.add(best)
        out.append(best)
    return out


def compare_transitions(ctx: Ctx) -> list[dict[str, Any]]:
    k = ctx.known.get("transitions")
    kinds_raw = ctx.known.get("boundary_kinds")
    times = ctx.known.get("shot_boundaries_s")
    if not isinstance(k, dict) and not kinds_raw:
        return []
    dim = "transitions"
    measured = [t for t in ctx.meas.get("transitions", []) if isinstance(t, dict)]
    have_boundaries = (
        isinstance(times, list) and isinstance(kinds_raw, list) and len(times) == len(kinds_raw)
    )
    # Without a boundary list the fixture is the hard-cuts-only one, built with at least 4 cuts.
    count = len(times) if have_boundaries else max(len(measured), MIN_BOUNDARIES)
    rows = []
    if count < MIN_BOUNDARIES and ctx.profile is not None:
        why = f"{count} Shot_Boundaries; Requirement 23.15 applies from {MIN_BOUNDARIES}"
        return [row(dim, "transitions", NA, None, None, "", why)]

    if have_boundaries:
        kinds = [KNOWN_KIND.get(str(x), str(x)) for x in kinds_raw]
        matches = _match_boundaries([float(x) for x in times], measured)
        right = sum(
            1
            for kind, mi in zip(kinds, matches, strict=True)
            if mi is not None and measured[mi].get("kind") == kind
        )
        share = right / len(kinds)
        if ctx.profile is None:
            rows.append(row(dim, "kind_share", FAIL, ">=0.9", None, "≥90%", ctx.why_missing))
        else:
            rows.append(
                row(
                    dim,
                    "kind_share",
                    PASS if share >= TOL["transition_kind_share"] else FAIL,
                    "≥0.9",
                    round(share, 3),
                    "≥90% of boundaries",
                    f"{right} of {len(kinds)} boundaries have the known kind",
                )
            )
        hard_idx = [i for i, kd in enumerate(kinds) if kd == "hard_cut"]
        if hard_idx and ctx.profile is not None:
            wrong = sum(
                1
                for i in hard_idx
                if matches[i] is not None and measured[matches[i]].get("kind") != "hard_cut"
            )
            rows.append(hard_cut_row(wrong, len(hard_idx)))
    elif isinstance(k, dict) and k.get("hard_cut_rate") == 1.0:
        if ctx.profile is None:
            rows.append(
                row(
                    dim,
                    "hard_cut_misread_share",
                    FAIL,
                    "≤0.05",
                    None,
                    "≤5% of hard cuts",
                    ctx.why_missing,
                )
            )
        else:
            wrong = sum(1 for m in measured if m.get("kind") != "hard_cut")
            rows.append(hard_cut_row(wrong, len(measured)))

    if isinstance(k, dict):
        rates = k.get("rates") or {}
        for kind in TRANSITION_KINDS:
            if kind in rates:
                rows.append(rate_row(ctx, f"rate.{kind}", kind, rates[kind]))
        if "hard_cut_rate" in k:
            rows.append(rate_row(ctx, "rate.hard_cut", "hard_cut", k["hard_cut_rate"]))
        for kind, exp in (k.get("median_duration_s") or {}).items():
            got = (ctx.value(dim, "median_duration_s") or {}).get(kind)
            field = f"median_duration_s.{kind}"
            if got is None:
                rows.append(
                    row(
                        dim,
                        field,
                        FAIL,
                        exp,
                        None,
                        f"±{TOL['transition_duration_s']} s",
                        ctx.why_none(dim)
                        if ctx.profile is None or ctx.value(dim, "rates") is None
                        else "no duration measured for this kind",
                    )
                )
            else:
                diff = abs(got - exp)
                ok = diff <= TOL["transition_duration_s"] + 1e-9
                rows.append(
                    row(
                        dim,
                        field,
                        PASS if ok else FAIL,
                        exp,
                        got,
                        f"±{TOL['transition_duration_s']} s",
                        f"diff {diff:.4g}",
                    )
                )
    return rows


def hard_cut_row(wrong: int, total: int) -> dict[str, Any]:
    share = wrong / total if total else 1.0
    ok = total > 0 and share <= TOL["hard_cut_misread_share"] + 1e-9
    return row(
        "transitions",
        "hard_cut_misread_share",
        PASS if ok else FAIL,
        "≤0.05",
        round(share, 3),
        "≤5% of hard cuts",
        f"{wrong} of {total} hard cuts read as a transition",
    )


def rate_row(ctx: Ctx, field: str, kind: str, expected: float) -> dict[str, Any]:
    rates = ctx.value("transitions", "rates")
    got = rates.get(kind) if isinstance(rates, dict) else None
    tol = TOL["transition_rate"]
    if got is None:
        return row(
            "transitions", field, FAIL, expected, None, f"±{tol}", ctx.why_none("transitions")
        )
    diff = abs(got - expected)
    return row(
        "transitions",
        field,
        PASS if diff <= tol + 1e-9 else FAIL,
        expected,
        got,
        f"±{tol}",
        f"diff {diff:.4g}",
    )


def compare_not_matched(ctx: Ctx) -> list[dict[str, Any]]:
    expected = ctx.known.get("not_matched")
    if not isinstance(expected, list):
        return []
    dim = "not_matched"
    if ctx.profile is None:
        return [row(dim, str(e), FAIL, e, None, "item listed", ctx.why_missing) for e in expected]
    got = {str(n.get("kind")) for n in ctx.profile.get("not_matched") or [] if isinstance(n, dict)}
    rows = []
    wanted = set()
    for e in expected:
        kind = KNOWN_NOT_MATCHED.get(e, e)
        wanted.add(kind)
        rows.append(row(dim, kind, PASS if kind in got else FAIL, kind, sorted(got), "item listed"))
    extra = sorted(got - wanted)
    rows.append(
        row(
            dim,
            "extra_items",
            REC,
            None,
            extra,
            "none",
            "items listed that this fixture was not built to contain",
        )
    )
    return rows


COMPARERS = (
    compare_pacing,
    compare_zoom,
    compare_subtitles,
    compare_headline,
    compare_pictures,
    compare_music,
    compare_colour,
    compare_format,
    compare_transitions,
    compare_not_matched,
)


def compare_fixture(
    name: str, known: dict[str, Any], result: dict[str, Any] | None
) -> dict[str, Any]:
    ctx = Ctx(name, known, result)
    rows: list[dict[str, Any]] = []
    for fn in COMPARERS:
        rows.extend(fn(ctx))
    outcome = "missing" if result is None else str(result.get("outcome", "invalid"))
    return {
        "name": name,
        "outcome": outcome,
        "analysis_ms": None if result is None else result.get("analysis_ms"),
        "requirements": known.get("requirements", []),
        "face_stand_in": ctx.stand_in,
        "face_found": None if ctx.profile is None else not ctx.face_missing,
        "rows": rows,
        "counts": {s: sum(1 for r in rows if r["status"] == s) for s in STATUSES},
    }


# --------------------------------------------------------------------------- report


def summarize(fixtures: list[dict[str, Any]]) -> dict[str, Any]:
    by_dim: dict[str, dict[str, Any]] = {
        d: {**{s: 0 for s in STATUSES}, "fixtures": set()} for d in DIMENSIONS
    }
    total = {s: 0 for s in STATUSES}
    for fx in fixtures:
        for r in fx["rows"]:
            by_dim[r["dimension"]][r["status"]] += 1
            by_dim[r["dimension"]]["fixtures"].add(fx["name"])
            total[r["status"]] += 1
    for d in by_dim.values():
        judged = d[PASS] + d[FAIL]
        d["pass_rate"] = round(d[PASS] / judged, 4) if judged else None
        d["fixtures"] = len(d["fixtures"])
    judged = total[PASS] + total[FAIL]
    times = [
        (fx["name"], fx["analysis_ms"])
        for fx in fixtures
        if isinstance(fx["analysis_ms"], int | float)
    ]
    timing: dict[str, Any] = {"count": len(times)}
    if times:
        ms = [t for _, t in times]
        slowest = sorted(times, key=lambda x: -x[1])[:5]
        timing.update(
            {
                "mean_ms": round(statistics.mean(ms)),
                "median_ms": round(statistics.median(ms)),
                "max_ms": max(ms),
                "slowest": [{"name": n, "ms": t} for n, t in slowest],
            }
        )
    return {
        "fixtures": len(fixtures),
        "results_found": sum(1 for fx in fixtures if fx["outcome"] != "missing"),
        "analysed_ok": sum(1 for fx in fixtures if fx["outcome"] == "ok"),
        "missing": [fx["name"] for fx in fixtures if fx["outcome"] == "missing"],
        "analysis_failed": [
            fx["name"] for fx in fixtures if fx["outcome"] not in ("ok", "missing")
        ],
        "totals": total,
        "pass_rate": round(total[PASS] / judged, 4) if judged else None,
        "by_dimension": by_dim,
        "timing": timing,
    }


def cell(v: Any) -> str:
    return fmt(v).replace("|", "\\|").replace("\n", " ")


def markdown(report: dict[str, Any]) -> str:
    s = report["summary"]
    out = ["# Style accuracy report", ""]
    out.append(
        f"Generated {report['generated_at']}. Device results: {s['results_found']} of "
        f"{s['fixtures']} fixtures; analysed without error: {s['analysed_ok']}."
    )
    t = s["totals"]
    rate = "-" if s["pass_rate"] is None else f"{s['pass_rate'] * 100:.1f}%"
    out += [
        "",
        f"Fields: {t[PASS]} pass, {t[FAIL]} fail, {t[NA]} n/a, {t[REC]} recorded. "
        f"Pass rate over judged fields: {rate}.",
        "",
    ]
    if s["missing"]:
        out += [f"**Missing results:** {', '.join(s['missing'])}", ""]
    if s["analysis_failed"]:
        out += [f"**Analysis did not finish:** {', '.join(s['analysis_failed'])}", ""]
    out += [
        "## Per dimension",
        "",
        "| Dimension | pass | fail | n/a | recorded | pass rate | fixtures |",
        "|---|---|---|---|---|---|---|",
    ]
    for dim in DIMENSIONS:
        d = s["by_dimension"][dim]
        pr = "-" if d["pass_rate"] is None else f"{d['pass_rate'] * 100:.1f}%"
        out.append(
            f"| {dim} | {d[PASS]} | {d[FAIL]} | {d[NA]} | {d[REC]} | {pr} | {d['fixtures']} |"
        )
    tm = s["timing"]
    out += ["", "## Analysis time", ""]
    if tm.get("count"):
        out.append(
            f"{tm['count']} analyses: mean {tm['mean_ms']} ms, median {tm['median_ms']} ms, "
            f"slowest {tm['max_ms']} ms."
        )
        out += ["", "| Slowest | ms |", "|---|---|"]
        out += [f"| {x['name']} | {x['ms']} |" for x in tm["slowest"]]
    else:
        out.append("No analysis times recorded.")
    out += ["", "## Failing fields", ""]
    failing = [
        (fx["name"], r) for fx in report["fixtures"] for r in fx["rows"] if r["status"] == FAIL
    ]
    if failing:
        out += [
            "| Fixture | Field | Expected | Measured | Tolerance | Detail |",
            "|---|---|---|---|---|---|",
        ]
        out += [
            f"| {n} | {cell(r['field'])} | {cell(r['expected'])} | {cell(r['measured'])} | "
            f"{cell(r['tolerance'])} | {cell(r['detail'])} |"
            for n, r in failing
        ]
    else:
        out.append("None.")
    out += ["", "## Notes on tolerances and limits", ""] + [f"- {n}" for n in report["notes"]]
    out += ["", "## Per fixture", ""]
    for fx in report["fixtures"]:
        c = fx["counts"]
        ms = "" if fx["analysis_ms"] is None else f", {fx['analysis_ms']} ms"
        out += [
            f"### {fx['name']}",
            "",
            f"Result: {fx['outcome']}{ms}. {c[PASS]} pass, {c[FAIL]} fail, {c[NA]} n/a, "
            f"{c[REC]} recorded.",
            "",
        ]
        if fx["rows"]:
            out += [
                "| Dimension | Field | Status | Expected | Measured | Tolerance | Detail |",
                "|---|---|---|---|---|---|---|",
            ]
            out += [
                f"| {r['dimension']} | {cell(r['field'])} | {r['status']} | {cell(r['expected'])} | "
                f"{cell(r['measured'])} | {cell(r['tolerance'])} | {cell(r['detail'])} |"
                for r in fx["rows"]
            ]
            out.append("")
    return "\n".join(out) + "\n"


def load_json(path: Path) -> dict[str, Any] | None:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    return data if isinstance(data, dict) else None


def build_report(fixtures_dir: Path, results_dir: Path) -> dict[str, Any]:
    fixtures = []
    for kpath in sorted(fixtures_dir.glob("*/known.json")):
        name = kpath.parent.name
        known = load_json(kpath)
        if known is None:
            continue
        result = load_json(results_dir / f"{name}.json")
        if result is None and (results_dir / f"{name}.json").exists():
            result = {"outcome": "invalid"}
        fixtures.append(compare_fixture(name, known, result))
    return {
        "generated_at": datetime.now().astimezone().isoformat(timespec="seconds"),
        "tolerances": TOL,
        "notes": NOTES,
        "summary": summarize(fixtures),
        "fixtures": fixtures,
    }


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("--fixtures", type=Path, default=Path(r"D:\storyforge\style_fixtures"))
    p.add_argument("--results", type=Path, default=Path(r"D:\storyforge\style_accuracy\results"))
    p.add_argument("--out", type=Path, default=Path(r"D:\storyforge\style_accuracy"))
    args = p.parse_args(argv)
    if not any(args.fixtures.glob("*/known.json")):
        print(f"no known.json files under {args.fixtures}", file=sys.stderr)
        return 2
    report = build_report(args.fixtures, args.results)
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / "report.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
    (args.out / "report.md").write_text(markdown(report), encoding="utf-8")
    s = report["summary"]
    t = s["totals"]
    print(
        f"{s['results_found']}/{s['fixtures']} results; {t[PASS]} pass, {t[FAIL]} fail, "
        f"{t[NA]} n/a, {t[REC]} recorded"
    )
    print(f"report: {args.out / 'report.md'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
