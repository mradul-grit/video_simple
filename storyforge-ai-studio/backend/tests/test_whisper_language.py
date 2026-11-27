"""Project language settings reach Whisper as codes it accepts.

Regression: on 2026-11-26 a project with language "en-IN" (offered by the app as English
(India)) failed transcription three times with faster-whisper's
"ValueError: 'en-IN' is not a valid language code". Whisper takes the language only.
"""

from __future__ import annotations

from pathlib import Path
from types import SimpleNamespace

import pytest
from fastapi.testclient import TestClient

from app.ai import transcription
from app.ai.base import ProviderError
from app.ai.transcription import WHISPER_LANGUAGES, FasterWhisperTranscriber, whisper_language


@pytest.mark.parametrize(
    ("preference", "expected"),
    [
        ("en-IN", "en"),
        ("hi-IN", "hi"),
        ("en", "en"),
        ("hi", "hi"),
        ("EN-us", "en"),  # case-insensitive
        ("hi_IN", "hi"),  # POSIX-style separator
        ("zh-Hant-TW", "zh"),  # script and region subtags
        ("yue-HK", "yue"),  # three-letter language
        ("haw", "haw"),
        ("iw-IL", "he"),  # deprecated code for Hebrew
        ("nb-NO", "no"),  # Norwegian Bokmal
    ],
)
def test_locale_identifiers_keep_only_the_language(preference: str, expected: str) -> None:
    assert whisper_language(preference) == expected


@pytest.mark.parametrize("preference", [None, "", "  ", "auto", "AUTO", " Auto "])
def test_no_language_means_automatic_detection(preference: str | None) -> None:
    assert whisper_language(preference) is None


def test_hinglish_is_left_to_detection_not_forced_to_one_language() -> None:
    # The app offers "hi-en" (Hindi + English). Whisper has no mixed code; forcing either
    # language would mistranscribe the other, so Whisper detects it.
    assert whisper_language("hi-en") is None


@pytest.mark.parametrize(
    "preference",
    [
        "xx-YY",  # well formed, but not a language Whisper knows
        "tlh",  # Klingon: valid ISO 639, not supported by Whisper
        "english",  # a name, not a code
        "e",
        "123",
        "en IN",
        "-IN",
        "en--IN",
        "en-IN!",
    ],
)
def test_unsupported_or_malformed_settings_fail_instead_of_guessing(preference: str) -> None:
    with pytest.raises(ProviderError) as e:
        whisper_language(preference)
    assert e.value.code == "AI_UNSUPPORTED_LANGUAGE"
    assert not e.value.retryable  # retrying with the same setting cannot help
    assert "Detect automatically" in e.value.message


class _FakeWhisperModel:
    def __init__(self) -> None:
        self.languages: list[str | None] = []

    def transcribe(self, audio, **kwargs):
        self.languages.append(kwargs["language"])
        return iter([]), SimpleNamespace(
            language=kwargs["language"] or "en", language_probability=1.0
        )


@pytest.fixture()
def whisper(monkeypatch) -> tuple[FasterWhisperTranscriber, _FakeWhisperModel]:
    model = _FakeWhisperModel()
    t = FasterWhisperTranscriber("small")
    monkeypatch.setattr(t, "_model", lambda: model)
    monkeypatch.setattr(transcription, "decode_pcm", lambda path: b"\0\0")
    return t, model


@pytest.mark.parametrize(
    ("preference", "expected"), [("en-IN", "en"), ("hi-IN", "hi"), (None, None)]
)
def test_the_transcriber_passes_whisper_the_normalised_code(whisper, preference, expected) -> None:
    t, model = whisper
    t.transcribe(Path("clip.mp4"), duration=5.0, language=preference)
    assert model.languages == [expected]


def test_an_unsupported_language_fails_before_loading_the_model(monkeypatch) -> None:
    t = FasterWhisperTranscriber("small")

    def load():
        raise AssertionError("the model must not be loaded for an unusable language setting")

    monkeypatch.setattr(t, "_model", load)
    with pytest.raises(ProviderError) as e:
        t.transcribe(Path("clip.mp4"), duration=5.0, language="xx-YY")
    assert e.value.code == "AI_UNSUPPORTED_LANGUAGE"


def test_the_job_fails_permanently_with_the_reason(
    client: TestClient, alice, make_project, upload_video, sample_video: Path, monkeypatch
) -> None:
    from app.workers import tasks

    pid = make_project(alice)
    assert client.patch(
        f"/api/v1/projects/{pid}", json={"language_preference": "xx-YY"}, headers=alice
    ).is_success
    upload_video(alice, pid, sample_video)

    def via_whisper_rules(media_path, settings, duration, language):
        whisper_language(language)  # what the real transcriber does first
        raise AssertionError("unreachable")

    monkeypatch.setattr(tasks, "_transcribe", via_whisper_rules)
    job = client.post(
        f"/api/v1/projects/{pid}/analysis", json={"idempotency_key": "lang"}, headers=alice
    ).json()
    status = client.get(f"/api/v1/jobs/{job['id']}", headers=alice).json()
    assert status["status"] == "failed"
    # Not retryable: AI_UNSUPPORTED_LANGUAGE is permanent (AI_FAILED would offer a retry).
    assert status["retryable"] is False
    assert "xx-YY" in status["message"] and "Detect automatically" in status["message"]


def test_the_language_list_matches_faster_whisper() -> None:
    tokenizer = pytest.importorskip("faster_whisper.tokenizer")  # installed in the worker image
    assert set(tokenizer._LANGUAGE_CODES) == set(WHISPER_LANGUAGES)
