"""Problem reports: stored scrubbed, rate limited, purged, deleted with the account."""

from __future__ import annotations

from datetime import UTC, datetime, timedelta

from app.api.v1.feedback import MAX_LOG_CHARS, scrub
from app.db.models import Feedback, User
from app.workers import maintenance


def test_stores_a_report_with_a_scrubbed_log(client, alice, session_factory):
    log = (
        "2026-12-01 [zone] DioException: GET https://x/api?token=abc123&expires=99 failed\n"
        "Authorization: Bearer eyJhbGciOi.secret.part\n"
        "at /data/user/0/dev.storyforge/files/projects/p1/a.jpg for me@example.com"
    )
    r = client.post(
        "/api/v1/feedback",
        json={"category": "bug", "message": "Export froze at 40%", "app_version": "1.0.0+1",
              "device": "Samsung SM-F721B, Android 14", "log": log},
        headers=alice,
    )  # fmt: skip
    assert r.status_code == 201, r.text
    with session_factory() as db:
        row = db.get(Feedback, r.json()["id"])
        assert row is not None
        assert row.message == "Export froze at 40%"
        assert row.category == "bug"
        assert row.device.startswith("Samsung")
        for secret in ("abc123", "eyJhbGciOi.secret", "/data/user/0", "me@example.com"):
            assert secret not in row.log
        assert "token=…" in row.log and "<path>" in row.log and "<email>" in row.log


def test_long_logs_keep_the_most_recent_part(client, alice, session_factory):
    log = "old\n" * 20_000 + "THE LAST LINE"
    r = client.post("/api/v1/feedback", json={"message": "crash", "log": log}, headers=alice)
    assert r.status_code == 201, r.text
    with session_factory() as db:
        row = db.get(Feedback, r.json()["id"])
        assert len(row.log) <= MAX_LOG_CHARS
        assert row.log.endswith("THE LAST LINE")


def test_rejects_bad_input_and_needs_sign_in(client, alice):
    assert client.post("/api/v1/feedback", json={"message": "hi there"}).status_code == 401
    bad = [{"message": ""}, {"message": "x" * 4001}, {"message": "ok ok", "category": "spam"}]
    for body in bad:
        assert client.post("/api/v1/feedback", json=body, headers=alice).status_code == 422


def test_rate_limited(client, alice):
    codes = [
        client.post("/api/v1/feedback", json={"message": f"report {i}"}, headers=alice).status_code
        for i in range(6)
    ]
    assert codes[:5] == [201] * 5
    assert codes[5] == 429


def test_purge_removes_reports_older_than_180_days(client, alice, session_factory, monkeypatch):
    monkeypatch.setattr("app.db.base.SessionLocal", session_factory)
    r = client.post("/api/v1/feedback", json={"message": "keep me"}, headers=alice)
    keep_id = r.json()["id"]
    with session_factory() as db:
        owner = db.get(Feedback, keep_id).owner_id
        old = Feedback(owner_id=owner, category="bug", message="old one",
                       created_at=datetime.now(UTC) - timedelta(days=181))  # fmt: skip
        db.add(old)
        db.commit()
        old_id = old.id
    out = maintenance.purge_expired()
    assert out["feedback"] == 1
    with session_factory() as db:
        assert db.get(Feedback, old_id) is None
        assert db.get(Feedback, keep_id) is not None


def test_account_deletion_removes_reports(client, alice, session_factory):
    r = client.post("/api/v1/feedback", json={"message": "bye"}, headers=alice)
    fid = r.json()["id"]
    assert client.delete("/api/v1/account", headers=alice).status_code == 204
    with session_factory() as db:
        assert db.get(Feedback, fid) is None
        assert db.query(User).count() == 0


def test_scrub_is_idempotent():
    once = scrub("Bearer abc.def key=1 content://media/x")
    assert scrub(once) == once
