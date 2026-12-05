"""Free pictures for the moments the editorial AI picked.

Only CC0 and public-domain images from Openverse: no credit line is needed in the video.
Results are cached for 24 hours per query (Openverse allows anonymous clients 100 requests a
minute and 1,000 a day), in Redis when available, otherwise in this process.
"""

from __future__ import annotations

import json
import logging
import threading
import time
from typing import Any

import httpx

from app.config import settings

logger = logging.getLogger(__name__)

OPENVERSE_URL = "https://api.openverse.org/v1/images/"
CACHE_SECONDS = 7 * 24 * 3600  # pictures for a phrase do not change from day to day
COOLDOWN_SECONDS = 600  # after Openverse says 429, leave it alone for a while
COOLDOWN_KEY = "img:ov:cooldown"
EMPTY_CACHE_SECONDS = 600  # "nothing found" may change when the search improves
MIN_SIDE = 480  # smaller pictures look soft at 1080 wide
_DECODABLE = (".jpg", ".jpeg", ".png", ".webp")  # what Android decodes as a still


class ImageSearchUnavailable(Exception):
    """Openverse did not answer usefully; the caller may try again later."""


class _MemoryCache:
    def __init__(self) -> None:
        self._items: dict[str, tuple[float, str]] = {}
        self._lock = threading.Lock()

    def get(self, key: str) -> str | None:
        with self._lock:
            hit = self._items.get(key)
            if hit is None or hit[0] < time.time():
                self._items.pop(key, None)
                return None
            return hit[1]

    def set(self, key: str, value: str, ttl: int) -> None:
        with self._lock:
            if len(self._items) > 2000:
                self._items.clear()
            self._items[key] = (time.time() + ttl, value)


class _RedisCache:
    def __init__(self, url: str) -> None:
        from redis import Redis

        self._redis = Redis.from_url(url, socket_connect_timeout=0.5, socket_timeout=0.5)

    def get(self, key: str) -> str | None:
        v = self._redis.get(key)
        return v.decode() if isinstance(v, bytes) else v

    def set(self, key: str, value: str, ttl: int) -> None:
        self._redis.setex(key, ttl, value)


_cache: _MemoryCache | _RedisCache | None = None
_fallback = _MemoryCache()


def _get_cache() -> _MemoryCache | _RedisCache:
    global _cache
    if _cache is None:
        _cache = (
            _MemoryCache()
            if settings.cache_backend == "memory"
            else _RedisCache(settings.redis_url)
        )
    return _cache


def reset_cache() -> None:
    """For tests."""
    global _cache, _fallback
    _cache = None
    _fallback = _MemoryCache()


def normalise_query(q: str) -> str:
    return " ".join(q.lower().split())[:100]


def _usable(item: dict[str, Any]) -> bool:
    if item.get("license") not in ("cc0", "pdm") or item.get("mature"):
        return False
    if item.get("unstable__sensitivity"):
        return False
    url = str(item.get("url") or "")
    path = url.split("?")[0].lower()
    if not url.startswith("https://") or not path.endswith(_DECODABLE):
        return False
    w, h = item.get("width") or 0, item.get("height") or 0
    return bool(w and h and min(w, h) >= MIN_SIDE)


def _shape(item: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": item["id"],
        "title": str(item.get("title") or "")[:200],
        "url": item["url"],
        "thumbnail_url": item.get("thumbnail") or item["url"],
        "width": item["width"],
        "height": item["height"],
        "license": item["license"],
        "creator": item.get("creator"),
        "source": item.get("source"),
        "landing_url": item.get("foreign_landing_url"),
    }


def _cool_down() -> None:
    """Remember (for every worker) that Openverse refused us, so users do not keep hitting it."""
    for cache in (_get_cache(), _fallback):
        try:
            cache.set(COOLDOWN_KEY, "1", COOLDOWN_SECONDS)
            return
        except Exception:
            continue


def _cooling_down() -> bool:
    for cache in (_get_cache(), _fallback):
        try:
            if cache.get(COOLDOWN_KEY) is not None:
                return True
        except Exception:
            continue
    return False


def _fetch(query: str) -> list[dict[str, Any]]:
    try:
        r = httpx.get(
            OPENVERSE_URL,
            params={"q": query, "license": "cc0,pdm", "mature": "false", "page_size": PAGE_SIZE},
            headers={"User-Agent": "StoryForge/0.1"},
            timeout=10,
        )
    except httpx.HTTPError as exc:
        logger.warning("openverse unreachable: %s", exc)
        raise ImageSearchUnavailable("Image search is not reachable right now.") from exc
    if r.status_code == 429:
        _cool_down()
        raise ImageSearchUnavailable("Image search is busy. Try again in a minute.")
    if r.status_code >= 400:
        logger.warning("openverse error %s: %s", r.status_code, r.text[:200])
        raise ImageSearchUnavailable("Image search failed. Try again later.")
    results = r.json().get("results") or []
    return [_shape(i) for i in results if isinstance(i, dict) and _usable(i)]


# Openverse allows at most 20 results per page without an API key.
PAGE_SIZE = 20


def search(query: str, limit: int = 3) -> list[dict[str, Any]]:
    """Up to [limit] free pictures for [query], best match first."""
    q = normalise_query(query)
    if not q:
        return []
    key = f"img:ov:{q}"
    cache = _get_cache()
    try:
        hit = cache.get(key)
    except Exception:  # cache outage: use the in-process copy
        cache, hit = _fallback, _fallback.get(key)
    if hit is not None:
        return json.loads(hit)[:limit]
    if _cooling_down():
        raise ImageSearchUnavailable("Image search is busy. Try again in a few minutes.")
    items = _fetch(q)
    # Very specific queries ("patna railway station") often find nothing: widen by dropping
    # leading words ("railway station", then "station") until there are enough pictures.
    words = q.split()
    for n in range(1, min(len(words), 3)):
        if len(items) >= limit:
            break
        seen = {i["id"] for i in items}
        try:
            wider = _fetch(" ".join(words[n:]))
        except ImageSearchUnavailable:
            if items:
                break  # keep what was found instead of losing it
            raise
        items += [i for i in wider if i["id"] not in seen]
    ttl = CACHE_SECONDS if items else EMPTY_CACHE_SECONDS
    try:
        cache.set(key, json.dumps(items), ttl)
    except Exception:
        _fallback.set(key, json.dumps(items), ttl)
    return items[:limit]
