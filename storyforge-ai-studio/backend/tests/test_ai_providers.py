"""Provider layer: explicit errors (never a demo fallback), validation, fillers, provenance."""

from __future__ import annotations

import json
import math
from pathlib import Path
from types import SimpleNamespace

import httpx
import pytest
from fastapi.testclient import TestClient

from app.ai import registry
from app.ai.base import ProviderError
from app.ai.fillers import filler_cut_proposals
from app.ai.story import OllamaStoryAnalyser, grounding, validate_story
from app.ai.transcription import _segment

# ------------------------------------------------------------------ registry


def _settings(**kw):
    base = dict(
        transcription_provider="mock", llm_provider="mock", whisper_model="small",
        whisper_model_dir="", whisper_device="cpu", whisper_compute_type="int8",
        whisper_cpu_threads=0, whisper_keep_fillers=True, ollama_base_url="http://x",
        ollama_model="m", ollama_timeout_seconds=5, ollama_num_ctx=2048, story_window_segments=50,
    )  # fmt: skip
    base.update(kw)
    return SimpleNamespace(**base)


def test_unknown_providers_are_configuration_errors_not_demo_data() -> None:
    for fn, key in ((registry.get_transcriber, "transcription_provider"),
                    (registry.get_story_analyser, "llm_provider")):  # fmt: skip
        with pytest.raises(ProviderError) as e:
            fn(_settings(**{key: "whisperx-typo"}))
        assert e.value.code == "AI_NOT_CONFIGURED" and not e.value.retryable


def test_demo_providers_declare_themselves() -> None:
    assert registry.get_transcriber(_settings()).info.is_demo
    assert registry.get_story_analyser(_settings()).info.is_demo
    real = registry.get_story_analyser(_settings(llm_provider="ollama")).info
    assert (real.name, real.runs, real.is_demo) == ("ollama", "local", False)


# ------------------------------------------------------------------ Ollama client


SEGS = [
    {"sequence": 0, "start_seconds": 0.0, "end_seconds": 3.0, "is_speech": True,
     "text": "Most people waste three hours a week fixing a dripping tap."},
    {"sequence": 1, "start_seconds": 3.0, "end_seconds": 7.5, "is_speech": True,
     "text": "The real cause is almost always a worn rubber washer inside the valve."},
    {"sequence": 2, "start_seconds": 7.5, "end_seconds": 9.0, "is_speech": True,
     "text": "By the way my cat knocked over a plant this morning."},
    {"sequence": 3, "start_seconds": 9.0, "end_seconds": 12.0, "is_speech": True,
     "text": "So replace the washer and the drip stops for good."},
]  # fmt: skip

GOOD = {
    "beats": [
        {"role": "hook", "first_segment": 0, "last_segment": 0, "topic": "Wasted time",
         "summary": "Taps waste time.", "visual_ideas": ["dripping tap"], "importance": 0.9},
        {"role": "key_point", "first_segment": 1, "last_segment": 1, "topic": "Cause",
         "summary": "A worn washer.", "visual_ideas": ["rubber washer"], "importance": 0.8},
        {"role": "tangent", "first_segment": 2, "last_segment": 2, "topic": "Cat",
         "summary": "Off topic.", "visual_ideas": [], "importance": 0.1},
        {"role": "conclusion", "first_segment": 3, "last_segment": 3, "topic": "Fix",
         "summary": "Replace it.", "visual_ideas": [], "importance": 0.8},
    ],
    "remove": [{"segment": 2, "reason": "Off-topic aside about a cat"},
               {"segment": 0, "reason": "model tries to cut the hook"}],
    "captions": [
        {"segment": 1, "text": "A worn rubber washer causes the drip"},
        {"segment": 0, "text": "People waste 10 hours a week"},  # invented number
        {"segment": 3, "text": "Quantum plumbing revolutionises everything"},  # ungrounded
        {"segment": 99, "text": "Unknown segment"},
    ],
}  # fmt: skip


class FakeClient:
    def __init__(self, *responses):
        self.responses, self.calls = list(responses), []

    def post(self, url, json=None, timeout=None):  # noqa: A002 - mirrors httpx
        self.calls.append(json)
        r = self.responses.pop(0)
        if isinstance(r, Exception):
            raise r
        status, body = r
        return httpx.Response(status, json=body, request=httpx.Request("POST", url))


def _chat(content) -> tuple[int, dict]:
    text = content if isinstance(content, str) else json.dumps(content)
    return 200, {"message": {"content": text}, "total_duration": 1_000_000, "eval_count": 42}


def _ollama(client, window=50):
    return OllamaStoryAnalyser(
        "http://ollama", "llama3.2:3b", client=client, window_segments=window
    )


def test_ollama_output_is_validated_and_grounded() -> None:
    client = FakeClient(_chat(GOOD))
    out = _ollama(client).analyse(SEGS, language="en")
    assert [b["role"] for b in out["beats"]] == ["hook", "key_point", "tangent", "conclusion"]
    assert out["beats"][1]["start_seconds"] == 3.0 and out["beats"][1]["end_seconds"] == 7.5
    # Only the tangent can be removed; the hook is protected.
    assert [(c["segment_sequences"], c["cut_type"]) for c in out["cuts"]] == [([2], "removal")]
    assert [c["text"] for c in out["captions"]] == ["A worn rubber washer causes the drip"]
    sent = client.calls[0]
    assert sent["format"]["required"] == ["beats"] and sent["stream"] is False
    assert "[2] By the way" in sent["messages"][1]["content"]


def test_ollama_failures_are_explicit() -> None:
    req = httpx.Request("POST", "http://ollama/api/chat")
    cases = [
        (FakeClient(httpx.ConnectError("refused", request=req)), "AI_UNAVAILABLE", True),
        (FakeClient(httpx.ReadTimeout("slow", request=req)), "AI_TIMEOUT", True),
        (FakeClient((404, {"error": "model not found"})), "AI_MODEL_MISSING", False),
        (FakeClient((500, {"error": "boom"})), "AI_FAILED", True),
        (FakeClient(_chat("not json"), _chat("{still not")), "AI_INVALID_OUTPUT", True),
    ]
    for client, code, retryable in cases:
        with pytest.raises(ProviderError) as e:
            _ollama(client).analyse(SEGS, language="en")
        assert (e.value.code, e.value.retryable) == (code, retryable), code


def test_ollama_retries_malformed_json_once() -> None:
    client = FakeClient(_chat("oops"), _chat(GOOD))
    out = _ollama(client).analyse(SEGS, language="en")
    assert len(client.calls) == 2 and out["captions"]


def test_long_transcripts_are_analysed_in_windows() -> None:
    long = [{**SEGS[i % 4], "sequence": i, "start_seconds": i * 3.0, "end_seconds": i * 3.0 + 3}
            for i in range(10)]  # fmt: skip
    client = FakeClient(*[_chat({"beats": [], "remove": [], "captions": []})] * 3)
    _ollama(client, window=4).analyse(long, language="en")
    prompts = [c["messages"][1]["content"] for c in client.calls]
    assert len(prompts) == 3
    assert "part 1 of 3 of the video (the opening)" in prompts[0]
    assert "part 3 of 3 of the video (the ending)" in prompts[2]
    assert "[8]" in prompts[2] and "[8]" not in prompts[0]


def test_v2_beat_captions_and_tangent_removals() -> None:
    raw = {"beats": [
        {"role": "hook", "first_segment": 0, "last_segment": 0, "topic": "Wasted hours",
         "caption": "Dripping taps waste three hours weekly", "visual_ideas": ["dripping tap"]},
        {"role": "key_point", "first_segment": 1, "last_segment": 1, "topic": "Worn washer",
         # copies the sentence: not an editorial caption
         "caption": "Real cause almost always worn rubber washer inside valve",
         "visual_ideas": []},
        {"role": "tangent", "first_segment": 2, "last_segment": 2, "topic": "The cat",
         "caption": "", "visual_ideas": []},
        {"role": "conclusion", "first_segment": 3, "last_segment": 3, "topic": "Fix",
         "caption": "Replace the washer, stop the drip", "visual_ideas": []},
    ]}  # fmt: skip
    stats: dict = {}
    out = validate_story(raw, SEGS, stats)
    assert [c["text"] for c in out["captions"]] == [
        "Dripping taps waste three hours weekly",  # "three" is said in segment 0
        "Replace the washer, stop the drip",
    ]
    assert stats["captions_copied"] == 1
    assert [(c["segment_sequences"], c["reason"]) for c in out["cuts"]] == [
        ([2], "Off topic: The cat")
    ]
    assert out["captions"][1]["start_seconds"] == 9.0  # times come from the transcript


def test_spelled_numbers_are_not_invented_numbers() -> None:
    from app.ai.story import _numbers

    assert _numbers("over three hundred thousand pounds at seven percent") == {"300000", "7"}
    assert _numbers("one thousand and seventy, then 1,070") == {"1070"}


def test_validation_rejects_overlap_and_bad_indices() -> None:
    raw = {
        "beats": [
            {"role": "hook", "first_segment": 0, "last_segment": 2},
            {"role": "key_point", "first_segment": 1, "last_segment": 3},  # overlaps: trimmed
            {"role": "nonsense", "first_segment": 3, "last_segment": 3},
            {"role": "example", "first_segment": 50, "last_segment": 60},
        ],
        "remove": [], "captions": [],
    }  # fmt: skip
    stats: dict = {}
    out = validate_story(raw, SEGS, stats)
    assert [b["segment_sequences"] for b in out["beats"]] == [[0, 1, 2], [3]]
    assert stats["beats_invalid"] == 2
    assert grounding("A worn washer", "worn rubber washer") == 1.0
    assert grounding("Quantum plumbing", "a worn washer") == 0.0


# ------------------------------------------------------------------ fillers and confidence


def test_filler_cuts_come_from_word_timestamps() -> None:
    words = [("So", 0.0, 0.2), ("um,", 0.3, 0.6), ("uh", 0.7, 0.9), ("the", 1.0, 1.1),
             ("washer", 1.1, 1.6), ("like", 1.7, 1.9), ("hmm.", 2.5, 2.8)]  # fmt: skip
    seg = {"sequence": 4, "start_seconds": 0.0, "end_seconds": 3.0,
           "words": [{"word": w, "start": s, "end": e, "prob": 0.9}
                      for w, s, e in words]}  # fmt: skip
    cuts = filler_cut_proposals([seg])
    assert [(c["start_seconds"], c["end_seconds"], c["reason"]) for c in cuts] == [
        (0.26, 0.94, "Filler words \u201cum, uh\u201d"),  # merged, padded, not into "So"/"the"
        (2.46, 2.84, "Filler word \u201chmm\u201d"),
    ]
    assert all(c["cut_type"] == "filler" and c["segment_sequences"] == [4] for c in cuts)
    assert filler_cut_proposals([{**seg, "words": None}]) == []


def test_whisper_confidence_is_on_a_zero_to_one_scale() -> None:
    w = SimpleNamespace(word=" washer", start=1.0, end=1.5, probability=0.8)
    s = SimpleNamespace(start=0.0, end=2.0, text=" The washer ", avg_logprob=-0.3, words=[w, w])
    out = _segment(s, "en")
    assert out["confidence"] == 0.8 and out["text"] == "The washer"
    assert out["words"] == [{"word": "washer", "start": 1.0, "end": 1.5, "prob": 0.8}] * 2
    no_words = _segment(SimpleNamespace(**{**vars(s), "words": None}), "en")
    assert no_words["confidence"] == round(math.exp(-0.3), 3) and no_words["words"] is None


# ------------------------------------------------------------------ through the job


def test_demo_analysis_is_labelled_in_the_api(
    client: TestClient, alice, make_project, upload_video, sample_video: Path
) -> None:
    pid = make_project(alice)
    upload_video(alice, pid, sample_video)
    client.post(f"/api/v1/projects/{pid}/analysis", json={"idempotency_key": "a"}, headers=alice)
    body = client.get(f"/api/v1/projects/{pid}/analysis", headers=alice).json()
    p = body["provenance"]
    assert p["is_demo"] is True and p["transcription"]["runs"] == "demo"
    assert p["story"]["name"] == "mock"
    assert {b["role"] for b in body["story_beats"]} <= {"hook", "key_point"}


def test_story_failure_keeps_the_transcript_and_is_retryable_on_its_own(
    client: TestClient, alice, make_project, upload_video, paused_video: Path, monkeypatch
) -> None:
    from app.workers import tasks

    pid = make_project(alice)
    upload_video(alice, pid, paused_video)
    ok = client.post(
        f"/api/v1/projects/{pid}/analysis", json={"idempotency_key": "ok"}, headers=alice
    )
    assert ok.status_code == 202
    before = client.get(f"/api/v1/projects/{pid}/analysis", headers=alice).json()
    assert before["story"]["status"] == "completed" and before["editorial_captions"]

    def down(segments, settings):
        raise ProviderError(
            "ollama", "AI_UNAVAILABLE", "The story-analysis model is not reachable."
        )

    monkeypatch.setattr(tasks, "_analyse_story", down)
    job = client.post(
        f"/api/v1/projects/{pid}/analysis", json={"idempotency_key": "down"}, headers=alice
    ).json()
    assert client.get(f"/api/v1/jobs/{job['id']}", headers=alice).json()["status"] == "completed"
    after = client.get(f"/api/v1/projects/{pid}/analysis", headers=alice).json()
    # Transcript, word data and measured pauses all survive; the story error is explicit.
    assert [s["id"] for s in after["transcript_segments"]] == [
        s["id"] for s in before["transcript_segments"]
    ]
    assert any(c["cut_type"] == "pause" for c in after["cut_proposals"])
    assert after["story"] == {
        "job_id": after["story"]["job_id"], "status": "failed", "stage": "analysing",
        "message": "The story-analysis model is not reachable.", "error_code": "AI_UNAVAILABLE",
        "retryable": True,
    }  # fmt: skip
    assert after["editorial_captions"] == before["editorial_captions"]  # nothing replaced with demo

    def missing(segments, settings):
        raise ProviderError("ollama", "AI_MODEL_MISSING", "The model 'x' is not installed.")

    monkeypatch.setattr(tasks, "_analyse_story", missing)
    client.post(f"/api/v1/projects/{pid}/analysis", json={"idempotency_key": "miss"}, headers=alice)
    story = client.get(f"/api/v1/projects/{pid}/analysis", headers=alice).json()["story"]
    assert story["status"] == "failed" and story["retryable"] is False


def test_a_failing_transcriber_fails_the_analysis_job_explicitly(
    client: TestClient, alice, make_project, upload_video, sample_video: Path, monkeypatch
) -> None:
    from app.workers import tasks

    pid = make_project(alice)
    upload_video(alice, pid, sample_video)

    def broken(media_path, settings, duration, language):
        raise ProviderError(
            "faster_whisper", "AI_MODEL_MISSING", "The speech model 'small' could not be loaded."
        )

    monkeypatch.setattr(tasks, "_transcribe", broken)
    job = client.post(
        f"/api/v1/projects/{pid}/analysis", json={"idempotency_key": "t"}, headers=alice
    ).json()
    status = client.get(f"/api/v1/jobs/{job['id']}", headers=alice).json()
    assert status["status"] == "failed" and status["retryable"] is False
    assert status["message"] == "The speech model 'small' could not be loaded."
    body = client.get(f"/api/v1/projects/{pid}/analysis", headers=alice).json()
    assert body["transcript_segments"] == [] and body["story"] is None  # no demo transcript
