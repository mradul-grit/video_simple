"""Second-language subtitle lines for the Bilingual style."""

from __future__ import annotations

from types import SimpleNamespace

from app.ai.base import ProviderError
from app.api.v1 import subtitles as api

URL = "/api/v1/subtitle-translations"


def body(**over):
    b = {
        "source": "en",
        "target": "hi",
        "lines": [
            {"i": 0, "text": "Hello  there", "seconds": 1.5},
            {"i": 1, "text": "Welcome back", "seconds": 2.0},
        ],
    }
    return {**b, **over}


def test_needs_sign_in(client):
    assert client.post(URL, json=body()).status_code == 401


def test_translates_every_line(client, alice):
    r = client.post(URL, json=body(), headers=alice)
    assert r.status_code == 200, r.text
    data = r.json()
    assert data["target"] == "hi"
    assert [ln["i"] for ln in data["lines"]] == [0, 1]
    assert data["lines"][0]["text"] == "[DEMO hi] Hello there"
    assert data["demo"] is True


def test_same_language_returns_the_lines(client, alice):
    r = client.post(URL, json=body(target="en"), headers=alice)
    assert r.status_code == 200
    assert r.json()["lines"][1]["text"] == "Welcome back"


def test_rejects_unknown_language_and_bad_lines(client, alice):
    assert client.post(URL, json=body(target="xx"), headers=alice).status_code == 422
    dup = body(lines=[{"i": 0, "text": "a", "seconds": 1}, {"i": 0, "text": "b", "seconds": 1}])
    assert client.post(URL, json=dup, headers=alice).status_code == 422
    long = body(lines=[{"i": 0, "text": "x" * 301, "seconds": 1}])
    assert client.post(URL, json=long, headers=alice).status_code == 422
    many = body(lines=[{"i": i, "text": "a", "seconds": 1} for i in range(api.MAX_LINES + 1)])
    assert client.post(URL, json=many, headers=alice).status_code == 422


def test_provider_errors_map_to_retryable_status(client, alice, monkeypatch):
    class Busy:
        info = api.get_translator(api.settings).info

        def translate(self, lines, source, target):
            raise ProviderError("gemini", "AI_UNAVAILABLE", "Translation is busy.")

    monkeypatch.setattr(api, "get_translator", lambda s: Busy())
    r = client.post(URL, json=body(), headers=alice)
    assert r.status_code == 503
    assert "busy" in r.text


def test_demo_translator_is_refused_outside_development(client, alice, monkeypatch):
    # Only this module sees production; sign-in keeps the development settings.
    prod = SimpleNamespace(
        app_env="production", dub_translator="", gemini_api_key="", gemini_model=""
    )
    monkeypatch.setattr(api, "settings", prod)
    assert client.post(URL, json=body(), headers=alice).status_code == 502
