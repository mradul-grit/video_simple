"""Deleting your own account removes your data, your files and your sign-in account."""

from __future__ import annotations

import time
import uuid
from datetime import UTC, datetime, timedelta

import httpx
import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import ec

from app.api import deps
from app.api.v1 import account
from app.config import settings
from app.db.models import ClipJob, Project, User

URL = "https://testproject.supabase.co"
KEY = ec.generate_private_key(ec.SECP256R1())


def supabase_headers(sub: str, email: str) -> dict[str, str]:
    claims = {"sub": sub, "email": email, "aud": "authenticated", "iss": f"{URL}/auth/v1",
              "exp": int(time.time()) + 3600}  # fmt: skip
    tok = jwt.encode(claims, KEY, algorithm="ES256", headers={"kid": "test"})
    return {"Authorization": f"Bearer {tok}"}


@pytest.fixture()
def supabase(monkeypatch):
    monkeypatch.setattr(settings, "supabase_url", URL)
    monkeypatch.setattr(settings, "supabase_secret_key", "sb_secret_test")
    monkeypatch.setattr(deps._Jwks, "key_for", classmethod(lambda cls, t: KEY.public_key()))
    calls: list[tuple[str, dict]] = []

    def fake_delete(url, headers, timeout):
        calls.append((url, headers))
        return httpx.Response(200)

    monkeypatch.setattr(account.httpx, "delete", fake_delete)
    return calls


def test_deletes_data_files_and_sign_in_account(client, session_factory, storage_root, supabase,
                                                make_project, bob):  # fmt: skip
    sub = str(uuid.uuid4())
    me = supabase_headers(sub, "me@example.com")
    pid = make_project(me)
    keep = make_project(bob, "Bob's")
    (storage_root / "projects" / pid).mkdir(parents=True)
    (storage_root / "projects" / pid / "original.mp4").write_bytes(b"x")
    (storage_root / "clips" / sub / "job1").mkdir(parents=True)
    (storage_root / "clips" / sub / "job1" / "audio.m4a").write_bytes(b"x")
    with session_factory() as db:
        db.add(ClipJob(owner_id=sub, client_project_id="p1", client_clip_id="c1",
                       declared_duration_seconds=10.0,
                       expires_at=datetime.now(UTC) + timedelta(days=7)))  # fmt: skip
        db.commit()

    r = client.delete("/api/v1/account", headers=me)

    assert r.status_code == 204, r.text
    assert not (storage_root / "projects" / pid).exists()
    assert not (storage_root / "clips" / sub).exists()
    with session_factory() as db:
        assert db.get(User, sub) is None
        assert db.query(Project).filter(Project.id == pid).count() == 0
        assert db.query(ClipJob).filter(ClipJob.owner_id == sub).count() == 0
        assert db.get(Project, keep) is not None, "other users are untouched"
    assert supabase == [
        (f"{URL}/auth/v1/admin/users/{sub}",
         {"apikey": "sb_secret_test", "Authorization": "Bearer sb_secret_test"}),
    ]  # fmt: skip


def test_without_the_secret_key_nothing_is_deleted(client, session_factory, supabase,
                                                   monkeypatch, make_project):  # fmt: skip
    monkeypatch.setattr(settings, "supabase_secret_key", "")
    sub = str(uuid.uuid4())
    me = supabase_headers(sub, "me@example.com")
    pid = make_project(me)
    r = client.delete("/api/v1/account", headers=me)
    assert r.status_code == 503
    assert "Nothing was deleted" in r.json()["detail"]
    with session_factory() as db:
        assert db.get(Project, pid) is not None
    assert supabase == []


def test_sign_in_removal_failure_is_reported_after_data_is_gone(client, session_factory,
                                                                supabase, monkeypatch):  # fmt: skip
    monkeypatch.setattr(account.httpx, "delete", lambda url, headers, timeout: httpx.Response(500))
    sub = str(uuid.uuid4())
    r = client.delete("/api/v1/account", headers=supabase_headers(sub, "me@example.com"))
    assert r.status_code == 502
    assert "could not be removed" in r.json()["detail"]
    with session_factory() as db:
        assert db.get(User, sub) is None


def test_development_account_is_deleted_without_supabase(client, session_factory, alice,
                                                         make_project):  # fmt: skip
    make_project(alice)
    assert client.delete("/api/v1/account", headers=alice).status_code == 204
    with session_factory() as db:
        assert db.query(User).filter(User.email == "alice@example.com").count() == 0
    assert client.get("/api/v1/projects", headers=alice).status_code == 401
