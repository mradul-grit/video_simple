"""Audit patch 5: image search cooldown, partial results, longer cache."""

from pathlib import Path

p = Path(__file__).resolve().parent.parent / "backend/app/services/image_search.py"
s = p.read_text(encoding="utf-8").replace("\r\n", "\n")


def sub(old, new):
    global s
    if new in s:
        return
    if s.count(old) != 1:
        raise SystemExit(f"{s.count(old)} matches for {old[:70]!r}")
    s = s.replace(old, new)


sub("CACHE_SECONDS = 24 * 3600\n", "CACHE_SECONDS = 7 * 24 * 3600  # pictures for a phrase do not change from day to day\nCOOLDOWN_SECONDS = 600  # after Openverse says 429, leave it alone for a while\nCOOLDOWN_KEY = \"img:ov:cooldown\"\n")
sub(
    '''    if r.status_code == 429:
        raise ImageSearchUnavailable("Image search is busy. Try again in a minute.")''',
    '''    if r.status_code == 429:
        _cool_down()
        raise ImageSearchUnavailable("Image search is busy. Try again in a minute.")''',
)
sub(
    "def _fetch(query: str)",
    '''def _cool_down() -> None:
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


def _fetch(query: str)''',
)
sub(
    "    items = _fetch(q)\n",
    '''    if _cooling_down():
        raise ImageSearchUnavailable("Image search is busy. Try again in a few minutes.")
    items = _fetch(q)
''',
)
sub(
    '''        items += [i for i in _fetch(" ".join(words[n:])) if i["id"] not in seen]''',
    '''        try:
            wider = _fetch(" ".join(words[n:]))
        except ImageSearchUnavailable:
            if items:
                break  # keep what was found instead of losing it
            raise
        items += [i for i in wider if i["id"] not in seen]''',
)
p.write_text(s, encoding="utf-8", newline="\n")
print("ok")
