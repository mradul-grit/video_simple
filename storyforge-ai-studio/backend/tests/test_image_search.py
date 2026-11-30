"""Free picture search: CC0/public-domain only, usable files only, cached per query."""

from __future__ import annotations

import httpx
import pytest

from app.services import image_search


def ov(i: int, **over) -> dict:
    item = {
        "id": f"id{i}",
        "title": f"Picture {i}",
        "url": f"https://live.staticflickr.com/{i}.jpg",
        "thumbnail": f"https://api.openverse.org/v1/images/id{i}/thumb/",
        "width": 1024,
        "height": 768,
        "license": "cc0",
        "creator": "someone",
        "source": "flickr",
        "foreign_landing_url": f"https://flickr.com/{i}",
        "mature": False,
        "unstable__sensitivity": [],
    }
    return {**item, **over}


@pytest.fixture()
def openverse(monkeypatch):
    image_search.reset_cache()
    calls: list[dict] = []
    state = {"results": [], "status": 200}

    def fake_get(url, params, headers, timeout):
        calls.append(params)
        return httpx.Response(state["status"], json={"results": state["results"]})

    monkeypatch.setattr(image_search.httpx, "get", fake_get)
    yield state, calls
    image_search.reset_cache()


def test_returns_three_usable_free_pictures(client, alice, openverse):
    state, calls = openverse
    state["results"] = [
        ov(1, license="by"),  # needs a credit line
        ov(2, url="https://example.org/2.svg"),  # not a photo Android can decode
        ov(3, width=300, height=200),  # too small
        ov(4, mature=True),
        ov(5, unstable__sensitivity=["violence"]),
        ov(6),
        ov(7, license="pdm"),
        ov(8, url="https://example.org/8.PNG?x=1"),
        ov(9),
    ]
    r = client.get("/api/v1/images/search", params={"q": "  Coffee   Beans "}, headers=alice)
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["query"] == "coffee beans"
    assert [i["id"] for i in body["items"]] == ["id6", "id7", "id8"]
    assert body["items"][0]["thumbnail_url"].endswith("/thumb/")
    assert calls[0]["license"] == "cc0,pdm" and calls[0]["mature"] == "false"


def test_same_query_is_served_from_the_cache(client, alice, openverse):
    state, calls = openverse
    state["results"] = [ov(1), ov(2)]
    for q in ("Chai", "chai", " CHAI "):
        assert (
            client.get("/api/v1/images/search", params={"q": q}, headers=alice).status_code == 200
        )
    assert len(calls) == 1


def test_a_too_specific_query_is_widened(client, alice, openverse, monkeypatch):
    _, calls = openverse
    found = {"railway station": [ov(1), ov(2)], "station": [ov(2), ov(3), ov(4)]}

    def fake_get(url, params, headers, timeout):
        calls.append(params)
        return httpx.Response(200, json={"results": found.get(params["q"], [])})

    monkeypatch.setattr(image_search.httpx, "get", fake_get)
    r = client.get("/api/v1/images/search", params={"q": "Patna railway station"}, headers=alice)
    assert [c["q"] for c in calls] == ["patna railway station", "railway station", "station"]
    assert [i["id"] for i in r.json()["items"]] == ["id1", "id2", "id3"]


def test_openverse_trouble_is_a_retryable_503(client, alice, openverse):
    state, _ = openverse
    state["status"] = 429
    r = client.get("/api/v1/images/search", params={"q": "tea"}, headers=alice)
    assert r.status_code == 503
    assert "busy" in r.json()["detail"]


def test_requires_sign_in(client, openverse):
    assert client.get("/api/v1/images/search", params={"q": "tea"}).status_code == 401
